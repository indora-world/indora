// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Wahoo KICKR HEADWIND Bluetooth LE fan protocol.
//!
//! Service `a026ee0c-0a7d-4ab3-97fa-f1500f9feb8b`, control/status characteristic
//! `a026e038-0a7d-4ab3-97fa-f1500f9feb8b`.
//!
//! Commands written to `CH_CONTROL`:
//! - `[0x04, mode]`: set operating mode (`0x01` off/standby, `0x02` HR, `0x03` speed, `0x04` manual)
//! - `[0x02, pct]`: set manual fan speed percentage (`0..=100`)
//!
//! Indora drives the Headwind in manual mode (`0x04`) so virtual speed,
//! heart rate (from any sensor/trainer), and direct power controls all use the
//! same deterministic pipeline.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::sync::Arc;
use std::time::Duration;

use btleplug::api::{CharPropFlags, Characteristic, Peripheral as _, WriteType};
use btleplug::platform::Peripheral;
use futures::StreamExt;
use uuid::Uuid;

use crate::ble::{Event, connect_peripheral_with_retry};

pub const SVC_HEADWIND: Uuid = Uuid::from_u128(0xa026ee0c_0a7d_4ab3_97fa_f1500f9feb8b);
pub const CH_CONTROL: Uuid = Uuid::from_u128(0xa026e038_0a7d_4ab3_97fa_f1500f9feb8b);

pub const MODE_OFF: u8 = 0x01;
pub const MODE_HR: u8 = 0x02;
pub const MODE_SPEED: u8 = 0x03;
pub const MODE_MANUAL: u8 = 0x04;

/// Parsed status notification from `CH_CONTROL`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HeadwindStatus {
    pub speed_pct: u8,
    pub mode: u8,
}

pub struct HeadwindLink {
    pub peripheral: Peripheral,
    control_char: Characteristic,
    manual_active: Arc<AtomicBool>,
    pub notify_task: tokio::task::JoinHandle<()>,
}

impl HeadwindLink {
    pub async fn close(mut self, send_standby: bool) {
        if send_standby {
            let _ = set_standby(&mut self).await;
        }
        self.notify_task.abort();
        let _ = self.peripheral.disconnect().await;
    }
}

/// Encodes a mode change payload (`[0x04, mode]`).
pub fn encode_mode(mode: u8) -> [u8; 2] {
    [0x04, mode]
}

/// Encodes a manual fan speed payload (`[0x02, 0..=100]`).
pub fn encode_speed(percent: u8) -> [u8; 2] {
    [0x02, percent.min(100)]
}

/// Parses a status notification from the Headwind control characteristic.
///
/// Known firmware format: `[0xFD, 0x01, speed_pct, mode]`.
pub fn parse_status(data: &[u8]) -> Option<HeadwindStatus> {
    if data.len() >= 4 && data[0] == 0xFD && data[1] == 0x01 {
        let speed_pct = data[2];
        let mode = data[3];
        if speed_pct <= 100 && matches!(mode, MODE_OFF | MODE_HR | MODE_SPEED | MODE_MANUAL) {
            return Some(HeadwindStatus { speed_pct, mode });
        }
    }
    None
}

async fn write_char(p: &Peripheral, c: &Characteristic, data: &[u8]) -> Result<(), String> {
    let wt = if c.properties.contains(CharPropFlags::WRITE) {
        WriteType::WithResponse
    } else {
        WriteType::WithoutResponse
    };
    p.write(c, data, wt).await.map_err(|e| format!("headwind write: {e}"))
}

/// Connects to a Wahoo KICKR HEADWIND and subscribes to status notifications.
pub async fn connect(p: Peripheral, address: &str, tx: &Sender<Event>) -> Result<HeadwindLink, String> {
    connect_peripheral_with_retry(&p, Duration::from_secs(8), 3, "fan connect").await?;
    p.discover_services().await.map_err(|e| format!("fan discover: {e}"))?;
    let chars = p.characteristics();
    let Some(control_char) = chars.iter().find(|c| c.uuid == CH_CONTROL).cloned() else {
        let _ = p.disconnect().await;
        return Err("device lacks Wahoo Headwind control characteristic".into());
    };

    let debug_ble = std::env::var_os("INDORA_BLE_DEBUG").is_some();
    if debug_ble {
        let _ = tx.send(Event::Log(format!("headwind ctrl props={:?}", control_char.properties)));
    }

    let mut stream = p.notifications().await.map_err(|e| format!("fan notifications: {e}"))?;
    if control_char.properties.intersects(CharPropFlags::NOTIFY | CharPropFlags::INDICATE) {
        if let Err(e) = p.subscribe(&control_char).await {
            let _ = tx.send(Event::Log(format!("headwind subscribe: {e}")));
        }
    }

    let name = p
        .properties()
        .await
        .ok()
        .flatten()
        .and_then(|pr| pr.local_name)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "HEADWIND".to_string());

    let _ = tx.send(Event::FanConnected {
        address: address.to_string(),
        name: name.clone(),
    });

    let manual_active = Arc::new(AtomicBool::new(false));
    if control_char.properties.contains(CharPropFlags::READ)
        && let Ok(bytes) = p.read(&control_char).await
    {
        if debug_ble {
            let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect::<Vec<_>>().join(" ");
            let _ = tx.send(Event::Log(format!("headwind initial read: {hex}")));
        }
        if let Some(st) = parse_status(&bytes) {
            manual_active.store(st.mode == MODE_MANUAL, Ordering::Relaxed);
            let _ = tx.send(Event::FanState { speed_pct: st.speed_pct, mode: st.mode });
        }
    }

    let tx2 = tx.clone();
    let watched = p.clone();
    let addr = address.to_string();
    let manual_task = Arc::clone(&manual_active);
    let notify_task = tokio::spawn(async move {
        let mut alive = tokio::time::interval(Duration::from_secs(2));
        alive.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! {
                ev = stream.next() => {
                    let Some(n) = ev else { break };
                    if n.uuid != CH_CONTROL {
                        continue;
                    }
                    if debug_ble {
                        let hex: String = n.value.iter().map(|b| format!("{b:02x}")).collect::<Vec<_>>().join(" ");
                        let _ = tx2.send(Event::Log(format!("headwind notify: {hex}")));
                    }
                    if let Some(st) = parse_status(&n.value) {
                        manual_task.store(st.mode == MODE_MANUAL, Ordering::Relaxed);
                        let _ = tx2.send(Event::FanState { speed_pct: st.speed_pct, mode: st.mode });
                    }
                }
                _ = alive.tick() => {
                    if !watched.is_connected().await.unwrap_or(false) {
                        break;
                    }
                }
            }
        }
        let _ = tx2.send(Event::FanDisconnected { address: addr });
    });

    Ok(HeadwindLink {
        peripheral: p,
        control_char,
        manual_active,
        notify_task,
    })
}

/// Switches the Headwind into manual mode if needed, then writes the fan speed percentage (`0..=100`).
pub async fn set_speed(link: &mut HeadwindLink, percent: u8) -> Result<(), String> {
    let pct = percent.min(100);
    if !link.manual_active.load(Ordering::Relaxed) {
        let mode_pkt = encode_mode(MODE_MANUAL);
        if std::env::var_os("INDORA_BLE_DEBUG").is_some() {
            eprintln!("[ble-tx] headwind mode=manual: {:02x} {:02x}", mode_pkt[0], mode_pkt[1]);
        }
        write_char(&link.peripheral, &link.control_char, &mode_pkt).await?;
        link.manual_active.store(true, Ordering::Relaxed);
    }
    let pkt = encode_speed(pct);
    if std::env::var_os("INDORA_BLE_DEBUG").is_some() {
        eprintln!("[ble-tx] headwind speed={pct}%: {:02x} {:02x}", pkt[0], pkt[1]);
    }
    write_char(&link.peripheral, &link.control_char, &pkt).await
}

/// Sends standby/off mode (`[0x04, 0x01]`).
pub async fn set_standby(link: &mut HeadwindLink) -> Result<(), String> {
    link.manual_active.store(false, Ordering::Relaxed);
    let pkt = encode_mode(MODE_OFF);
    if std::env::var_os("INDORA_BLE_DEBUG").is_some() {
        eprintln!("[ble-tx] headwind standby: {:02x} {:02x}", pkt[0], pkt[1]);
    }
    write_char(&link.peripheral, &link.control_char, &pkt).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_mode_and_speed_with_clamping() {
        assert_eq!(encode_mode(MODE_OFF), [0x04, 0x01]);
        assert_eq!(encode_mode(MODE_HR), [0x04, 0x02]);
        assert_eq!(encode_mode(MODE_SPEED), [0x04, 0x03]);
        assert_eq!(encode_mode(MODE_MANUAL), [0x04, 0x04]);

        assert_eq!(encode_speed(0), [0x02, 0x00]);
        assert_eq!(encode_speed(45), [0x02, 45]);
        assert_eq!(encode_speed(100), [0x02, 100]);
        assert_eq!(encode_speed(150), [0x02, 100]);
    }

    #[test]
    fn parses_valid_and_invalid_status_frames() {
        assert_eq!(
            parse_status(&[0xFD, 0x01, 60, MODE_MANUAL]),
            Some(HeadwindStatus { speed_pct: 60, mode: MODE_MANUAL })
        );
        assert_eq!(
            parse_status(&[0xFD, 0x01, 0, MODE_OFF, 0x00]),
            Some(HeadwindStatus { speed_pct: 0, mode: MODE_OFF })
        );
        assert_eq!(parse_status(&[0xFD, 0x01, 101, MODE_MANUAL]), None);
        assert_eq!(parse_status(&[0xFD, 0x01, 50, 0x09]), None);
        assert_eq!(parse_status(&[0x00, 0x01, 50, MODE_MANUAL]), None);
        assert_eq!(parse_status(&[0xFD, 0x01, 50]), None);
    }
}
