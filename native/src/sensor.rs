// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Sensors next to the trainer: heart-rate straps (Heart Rate Service) and
//! crank cadence sensors (Cycling Speed and Cadence Service). Any number can be
//! connected; each reports its values and says when it goes away.

use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};

use btleplug::api::{Characteristic, Peripheral as _};
use btleplug::platform::Peripheral;
use futures::StreamExt;
use uuid::Uuid;

use crate::ble::{CadenceCalc, Event, connect_peripheral_with_retry, parse_heart_rate};

const fn sig(short: u16) -> Uuid {
    Uuid::from_u128(((short as u128) << 96) | 0x0000_0000_0000_1000_8000_0080_5f9b_34fb)
}

const CH_HR_MEASUREMENT: Uuid = sig(0x2A37);
const CH_CSC_MEASUREMENT: Uuid = sig(0x2A5B);
const CH_BATTERY_LEVEL: Uuid = sig(0x2A19);

pub const KIND_HEART_RATE: &str = "heart_rate";
pub const KIND_CADENCE: &str = "cadence";

/// Crank revolutions and event time (1/1024 s) from a CSC measurement, if the
/// sensor sends them (a speed-only sensor does not).
pub fn parse_csc_crank(d: &[u8]) -> Option<(u16, u16)> {
    let flags = *d.first()?;
    if flags & 0x02 == 0 {
        return None;
    }
    let at = if flags & 0x01 != 0 { 7 } else { 1 }; // wheel data: u32 revolutions, u16 time
    let word = |i: usize| Some(u16::from_le_bytes([*d.get(i)?, *d.get(i + 1)?]));
    Some((word(at)?, word(at + 2)?))
}

/// Connects a sensor of `kind` and reports its values until it disconnects.
pub async fn connect(p: Peripheral, address: &str, kind: &str, tx: &Sender<Event>) -> Result<Peripheral, String> {
    let wanted = match kind {
        KIND_HEART_RATE => CH_HR_MEASUREMENT,
        KIND_CADENCE => CH_CSC_MEASUREMENT,
        _ => return Err(format!("unknown sensor kind {kind}")),
    };
    connect_peripheral_with_retry(&p, Duration::from_secs(8), 2, "connect").await?;
    // On Linux/BlueZ, `connect()` can return before GATT ServicesResolved completes;
    // poll `discover_services()` briefly while connected before rejecting the device.
    let mut chars = p.characteristics();
    let mut measurement = None;
    for attempt in 0..10 {
        p.discover_services().await.map_err(|e| format!("discover: {e}"))?;
        chars = p.characteristics();
        if let Some(c) = chars.iter().find(|c| c.uuid == wanted).cloned() {
            measurement = Some(c);
            break;
        }
        if !p.is_connected().await.unwrap_or(false) {
            break;
        }
        if attempt < 9 {
            tokio::time::sleep(Duration::from_millis(250)).await;
        }
    }
    let find = |u: Uuid| -> Option<Characteristic> { chars.iter().find(|c| c.uuid == u).cloned() };
    let Some(measurement) = measurement else {
        let _ = p.disconnect().await;
        return Err(format!("not a {kind} sensor"));
    };
    let mut stream = p.notifications().await.map_err(|e| e.to_string())?;
    p.subscribe(&measurement).await.map_err(|e| format!("subscribe: {e}"))?;
    let mut battery = -1;
    if let Some(c) = find(CH_BATTERY_LEVEL)
        && let Ok(v) = p.read(&c).await
        && let Some(level) = v.first()
    {
        battery = i32::from(*level).min(100);
    }
    let name = p.properties().await.ok().flatten().and_then(|pr| pr.local_name).unwrap_or_default();
    let _ = tx.send(Event::SensorConnected { address: address.to_string(), name, kind: kind.to_string(), battery });

    let tx2 = tx.clone();
    let watched = p.clone();
    let address = address.to_string();
    tokio::spawn(async move {
        let mut cadence = CadenceCalc::default();
        let mut alive = tokio::time::interval(Duration::from_secs(2));
        loop {
            tokio::select! {
                n = stream.next() => {
                    let Some(n) = n else { break };
                    if n.uuid == CH_HR_MEASUREMENT {
                        if let Some(bpm) = parse_heart_rate(&n.value) {
                            let _ = tx2.send(Event::SensorHeartRate { bpm });
                        }
                    } else if n.uuid == CH_CSC_MEASUREMENT
                        && let Some((revs, time)) = parse_csc_crank(&n.value)
                    {
                        let _ = tx2.send(Event::SensorCadence { rpm: cadence.update(revs, time, Instant::now()) });
                    }
                }
                // Not every system ends the notifications when a device goes away.
                _ = alive.tick() => {
                    if !watched.is_connected().await.unwrap_or(false) {
                        break;
                    }
                }
            }
        }
        let _ = tx2.send(Event::SensorDisconnected { address });
    });
    Ok(p)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crank_data_with_and_without_wheel() {
        assert_eq!(parse_csc_crank(&[0x02, 0x10, 0x00, 0x00, 0x04]), Some((16, 1024)));
        assert_eq!(parse_csc_crank(&[0x03, 1, 0, 0, 0, 2, 0, 0x10, 0x00, 0x00, 0x04]), Some((16, 1024)));
        assert_eq!(parse_csc_crank(&[0x01, 1, 0, 0, 0, 2, 0]), None);
        assert_eq!(parse_csc_crank(&[0x02, 0x10]), None);
    }
}
