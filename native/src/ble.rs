// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Bluetooth LE worker: scanning, connecting and controlling smart trainers
//! (FTMS, Wahoo) and OpenBikeControl controllers or bridges (for example
//! BikeControl).
//!
//! Runs on its own thread with a tokio runtime. Godot talks to it through
//! `Command`s and receives `Event`s; nothing here touches Godot types.

use std::collections::{HashMap, VecDeque};
use std::pin::{Pin, pin};
use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};

use btleplug::api::{Central, CentralEvent, CharPropFlags, Characteristic, Manager as _, Peripheral as _, ScanFilter, WriteType};
use btleplug::platform::{Adapter, Manager, Peripheral};
use futures::{Stream, StreamExt};
use tokio::sync::mpsc::UnboundedReceiver;
use uuid::Uuid;

use crate::headwind::{self, HeadwindLink};
use crate::openbikecontrol;
use crate::sensor;

const fn sig(short: u16) -> Uuid {
    Uuid::from_u128(((short as u128) << 96) | 0x0000_0000_0000_1000_8000_0080_5f9b_34fb)
}

pub const SVC_FTMS: Uuid = sig(0x1826);
pub const SVC_CPS: Uuid = sig(0x1818);
pub const SVC_CSC: Uuid = sig(0x1816);
pub const SVC_HRS: Uuid = sig(0x180D);
const CH_CP_MEASUREMENT: Uuid = sig(0x2A63);
const CH_HR_MEASUREMENT: Uuid = sig(0x2A37);
const CH_FTMS_CONTROL: Uuid = sig(0x2AD9);
const CH_FTMS_STATUS: Uuid = sig(0x2ADA);
const CH_ROWER_DATA: Uuid = sig(0x2AD1);
const CH_WAHOO_CONTROL: Uuid = Uuid::from_u128(0xa026e005_0a7d_4ab3_97fa_f1500f9feb8b);

#[derive(Debug)]
pub enum Command {
    Scan { seconds: f32 },
    Connect { address: String },
    Disconnect,
    ConnectShifter { address: String },
    DisconnectShifters,
    /// A heart-rate or cadence sensor (`sensor::KIND_*`), beside the trainer.
    ConnectSensor { address: String, kind: String },
    DisconnectSensor { address: String },
    /// Wahoo KICKR HEADWIND smart fan.
    ConnectFan { address: String },
    DisconnectFan,
    SetFanSpeed { percent: u8 },
    SetFanStandby,
    /// Grade in percent, wind in m/s, rolling resistance, wind resistance coefficient (kg/m).
    SetSim { grade: f32, wind: f32, crr: f32, cw: f32 },
    SetErg { watts: i32 },
    Shutdown,
}

#[derive(Debug, Clone)]
pub enum Event {
    Found { address: String, name: String, services: Vec<String>, rssi: i32 },
    ScanFinished,
    Connected { address: String, name: String, control: String },
    ConnectFailed { address: String, error: String },
    Disconnected,
    ShifterConnected { address: String, name: String },
    ShifterDisconnected { address: String },
    ShifterButton { action: String },
    Power { watts: i32, cadence: f32 },
    HeartRate { bpm: i32 },
    /// From a rowing machine; -1 for what this notification does not carry.
    Rowing { stroke_rate: f32, strokes: i32, pace_s: i32, watts: i32, resistance: i32 },
    SensorConnected { address: String, name: String, kind: String, battery: i32 },
    SensorDisconnected { address: String },
    SensorHeartRate { bpm: i32 },
    SensorCadence { rpm: f32 },
    FanConnected { address: String, name: String },
    FanDisconnected { address: String },
    FanState { speed_pct: u8, mode: u8 },
    NoAdapter(String),
    Log(String),
    Error(String),
}

#[derive(Clone, Copy, PartialEq)]
enum Control {
    None,
    Ftms,
    Wahoo,
}

impl Control {
    fn label(self) -> &'static str {
        match self {
            Control::None => "none",
            Control::Ftms => "ftms",
            Control::Wahoo => "wahoo",
        }
    }
}

struct Link {
    peripheral: Peripheral,
    control: Control,
    control_char: Option<Characteristic>,
    /// Rolling and wind resistance as an older Wahoo trainer was told last.
    road: Option<(u16, u16)>,
    notify_task: tokio::task::JoinHandle<()>,
}

impl Link {
    async fn close(self) {
        self.notify_task.abort();
        let _ = self.peripheral.disconnect().await;
    }
}

struct ShifterLink {
    peripheral: Peripheral,
    notify_task: tokio::task::JoinHandle<()>,
}

impl ShifterLink {
    async fn close(self) {
        self.notify_task.abort();
        let _ = self.peripheral.disconnect().await;
    }
}

fn is_scan_in_progress_error(msg: &str) -> bool {
    let lower = msg.to_lowercase();
    lower.contains("already in progress") || lower.contains("inprogress")
}

fn is_not_connected_error(msg: &str) -> bool {
    msg.to_lowercase().contains("not connected")
}

async fn pause_scan(adapter: &Adapter, is_scanning: bool) {
    if is_scanning {
        let _ = adapter.stop_scan().await;
        // Let the Bluetooth controller finish stopping LE discovery before opening a GATT connection.
        tokio::time::sleep(Duration::from_millis(150)).await;
    }
}

async fn resume_scan(adapter: &Adapter, is_scanning: bool, scan_deadline: tokio::time::Instant) {
    if is_scanning && tokio::time::Instant::now() < scan_deadline {
        let _ = adapter.start_scan(ScanFilter::default()).await;
    }
}

pub fn run(mut rx: UnboundedReceiver<Command>, tx: Sender<Event>) {
    let rt = match tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build() {
        Ok(rt) => rt,
        Err(e) => {
            let _ = tx.send(Event::Error(format!("tokio runtime: {e}")));
            return;
        }
    };
    rt.block_on(async move {
        // Without a Bluetooth adapter, look again whenever a scan is asked for.
        let adapter = loop {
            match first_adapter().await {
                Ok(a) => break a,
                Err(e) => {
                    let _ = tx.send(Event::NoAdapter(format!("no Bluetooth adapter: {e}")));
                    loop {
                        match rx.recv().await {
                            None | Some(Command::Shutdown) => return,
                            Some(Command::Scan { .. }) => break,
                            Some(_) => {}
                        }
                    }
                }
            }
        };
        let mut adapter_events: Option<Pin<Box<dyn Stream<Item = CentralEvent> + Send>>> = match adapter.events().await {
            Ok(ev) => Some(ev),
            Err(e) => {
                let _ = tx.send(Event::Error(format!("adapter events: {e}")));
                None
            }
        };
        let mut sensors: HashMap<String, Peripheral> = HashMap::new();
        let mut known: HashMap<String, Peripheral> = HashMap::new();
        let mut link: Option<Link> = None;
        let mut fan: Option<HeadwindLink> = None;
        let mut shifters: HashMap<String, ShifterLink> = HashMap::new();
        let mut is_scanning = false;
        let mut scan_deadline = tokio::time::Instant::now();
        let mut reported: HashMap<String, Vec<String>> = HashMap::new();
        // What came in while a device was connecting.
        let mut later: VecDeque<Command> = VecDeque::new();

        loop {
            tokio::select! {
                cmd = next_command(&mut rx, &mut later) => {
                    let Some(cmd) = cmd else { break };
                    let result = match cmd {
                        Command::Scan { seconds } => {
                            reported.clear();
                            if adapter_events.is_none() {
                                if let Ok(ev) = adapter.events().await {
                                    adapter_events = Some(ev);
                                }
                            }
                            if is_scanning {
                                let _ = adapter.stop_scan().await;
                                is_scanning = false;
                            }
                            if let Ok(existing) = adapter.peripherals().await {
                                for p in existing {
                                    if p.is_connected().await.unwrap_or(false) {
                                        report_peripheral(p, &mut known, &mut reported, &tx).await;
                                    }
                                }
                            }
                            match adapter.start_scan(ScanFilter::default()).await {
                                Ok(()) => {
                                    is_scanning = true;
                                    scan_deadline = tokio::time::Instant::now() + Duration::from_secs_f32(seconds.max(1.0));
                                }
                                Err(e) if is_scan_in_progress_error(&e.to_string()) => {
                                    // Another client (e.g. OS Bluetooth settings) is already scanning;
                                    // adapter_events still receives advertisements and we can inspect live devices.
                                    is_scanning = true;
                                    scan_deadline = tokio::time::Instant::now() + Duration::from_secs_f32(seconds.max(1.0));
                                    if let Ok(existing) = adapter.peripherals().await {
                                        for p in existing {
                                            if let Ok(Some(props)) = p.properties().await
                                                && props.rssi.is_some()
                                            {
                                                report_peripheral(p, &mut known, &mut reported, &tx).await;
                                            }
                                        }
                                    }
                                }
                                // Bluetooth switched off: the search cannot start.
                                Err(e) => {
                                    let _ = tx.send(Event::NoAdapter(format!("Bluetooth search failed: {e}")));
                                }
                            }
                            Ok(())
                        }
                        Command::Connect { address } => match known.get(&address).cloned() {
                            Some(p) => {
                                if let Some(old) = link.take() {
                                    old.close().await;
                                }
                                // Pause discovery while establishing the GATT connection (avoids
                                // BlueZ le-connection-abort-by-local contention).
                                pause_scan(&adapter, is_scanning).await;
                                let conn_res = meanwhile_steering(connect(p, &address, &tx), &mut rx, &mut later, &mut link, &tx).await;
                                resume_scan(&adapter, is_scanning, scan_deadline).await;
                                let Some(conn_res) = conn_res else { continue };
                                match conn_res {
                                    Ok(l) => {
                                        link = Some(l);
                                        Ok(())
                                    }
                                    Err(e) => {
                                        let _ = tx.send(Event::ConnectFailed { address, error: e.clone() });
                                        Err(e)
                                    }
                                }
                            }
                            None => {
                                let msg = format!("unknown device {address}, scan first");
                                let _ = tx.send(Event::ConnectFailed { address, error: msg.clone() });
                                Err(msg)
                            }
                        },
                        Command::Disconnect => {
                            if let Some(l) = link.take() {
                                l.close().await;
                            }
                            let _ = tx.send(Event::Disconnected);
                            Ok(())
                        }
                        Command::ConnectShifter { address } => {
                            let already = match shifters.get(&address) {
                                Some(s) => s.peripheral.is_connected().await.unwrap_or(false),
                                None => false,
                            };
                            if already {
                                Ok(())
                            } else {
                                if let Some(old) = shifters.remove(&address) {
                                    old.close().await;
                                }
                                match known.get(&address).cloned() {
                                    Some(p) => {
                                        pause_scan(&adapter, is_scanning).await;
                                        let res = meanwhile_steering(connect_shifter(p, &address, &tx), &mut rx, &mut later, &mut link, &tx).await;
                                        resume_scan(&adapter, is_scanning, scan_deadline).await;
                                        let Some(res) = res else { continue };
                                        match res {
                                            Ok(connected) => {
                                                shifters.insert(address, connected);
                                                Ok(())
                                            }
                                            Err(e) => {
                                                let _ = tx.send(Event::ShifterDisconnected { address: address.clone() });
                                                let _ = tx.send(Event::ConnectFailed { address, error: e.clone() });
                                                Err(e)
                                            }
                                        }
                                    }
                                    None => {
                                        let msg = format!("unknown shifter {address}, scan first");
                                        let _ = tx.send(Event::ShifterDisconnected { address: address.clone() });
                                        let _ = tx.send(Event::ConnectFailed { address, error: msg.clone() });
                                        Err(msg)
                                    }
                                }
                            }
                        }
                        Command::DisconnectShifters => {
                            for (address, s) in shifters.drain() {
                                s.close().await;
                                let _ = tx.send(Event::ShifterDisconnected { address });
                            }
                            Ok(())
                        }
                        Command::ConnectSensor { address, kind } => {
                            let already = match sensors.get(&address) {
                                Some(p) => p.is_connected().await.unwrap_or(false),
                                None => false,
                            };
                            if already {
                                Ok(())
                            } else {
                                let found = known.get(&address).cloned();
                                let result = match found {
                                    Some(p) => {
                                        pause_scan(&adapter, is_scanning).await;
                                        let res = meanwhile_steering(sensor::connect(p, &address, &kind, &tx), &mut rx, &mut later, &mut link, &tx).await;
                                        resume_scan(&adapter, is_scanning, scan_deadline).await;
                                        let Some(res) = res else { continue };
                                        res
                                    }
                                    None => Err(format!("unknown sensor {address}, scan first")),
                                };
                                match result {
                                    Ok(p) => {
                                        sensors.insert(address, p);
                                        Ok(())
                                    }
                                    Err(e) => {
                                        let _ = tx.send(Event::ConnectFailed { address, error: e.clone() });
                                        Err(e)
                                    }
                                }
                            }
                        }
                        Command::DisconnectSensor { address } => {
                            if let Some(p) = sensors.remove(&address) {
                                let _ = p.disconnect().await;
                            }
                            let _ = tx.send(Event::SensorDisconnected { address });
                            Ok(())
                        }
                        Command::ConnectFan { address } => match known.get(&address).cloned() {
                            Some(p) => {
                                if let Some(old) = fan.take() {
                                    old.close(false).await;
                                }
                                pause_scan(&adapter, is_scanning).await;
                                let conn_res = meanwhile_steering(headwind::connect(p, &address, &tx), &mut rx, &mut later, &mut link, &tx).await;
                                resume_scan(&adapter, is_scanning, scan_deadline).await;
                                let Some(conn_res) = conn_res else { continue };
                                match conn_res {
                                    Ok(f) => {
                                        fan = Some(f);
                                        Ok(())
                                    }
                                    Err(e) => {
                                        let _ = tx.send(Event::ConnectFailed { address, error: e.clone() });
                                        Err(e)
                                    }
                                }
                            }
                            None => {
                                let msg = format!("unknown fan {address}, scan first");
                                let _ = tx.send(Event::ConnectFailed { address, error: msg.clone() });
                                Err(msg)
                            }
                        },
                        Command::DisconnectFan => {
                            if let Some(f) = fan.take() {
                                let addr = device_key(&f.peripheral);
                                f.close(true).await;
                                let _ = tx.send(Event::FanDisconnected { address: addr });
                            }
                            Ok(())
                        }
                        Command::SetFanSpeed { percent } => {
                            let res = match fan.as_mut() {
                                Some(f) => headwind::set_speed(f, percent).await,
                                None => Ok(()),
                            };
                            handle_fan_write_result(res, &mut fan, &tx).await
                        }
                        Command::SetFanStandby => {
                            let res = match fan.as_mut() {
                                Some(f) => headwind::set_standby(f).await,
                                None => Ok(()),
                            };
                            handle_fan_write_result(res, &mut fan, &tx).await
                        }
                        Command::SetSim { .. } | Command::SetErg { .. } => steer(cmd, &mut link, &tx).await,
                        Command::Shutdown => {
                            if is_scanning {
                                let _ = adapter.stop_scan().await;
                            }
                            if let Some(l) = link.take() {
                                l.close().await;
                            }
                            if let Some(f) = fan.take() {
                                f.close(true).await;
                            }
                            for (_, s) in shifters.drain() {
                                s.close().await;
                            }
                            for (_, p) in sensors.drain() {
                                let _ = p.disconnect().await;
                            }
                            break;
                        }
                    };
                    if let Err(e) = result {
                        let _ = tx.send(Event::Error(e));
                    }
                }
                ev = async {
                    match adapter_events.as_mut() {
                        Some(s) => s.next().await,
                        None => std::future::pending().await,
                    }
                } => {
                    let Some(ev) = ev else {
                        adapter_events = None;
                        continue;
                    };
                    match ev {
                        CentralEvent::DeviceDisconnected(id) => {
                            if link.as_ref().is_some_and(|l| l.peripheral.id() == id) {
                                if let Some(l) = link.take() {
                                    l.notify_task.abort();
                                }
                                let _ = tx.send(Event::Log("trainer disconnected (adapter event)".into()));
                                let _ = tx.send(Event::Disconnected);
                            }
                            if fan.as_ref().is_some_and(|f| f.peripheral.id() == id) {
                                if let Some(f) = fan.take() {
                                    let addr = device_key(&f.peripheral);
                                    reported.remove(&addr);
                                    f.notify_task.abort();
                                    let _ = tx.send(Event::Log("fan disconnected (adapter event)".into()));
                                    let _ = tx.send(Event::FanDisconnected { address: addr });
                                }
                            }
                            let dropped: Vec<String> = shifters
                                .iter()
                                .filter(|(_, s)| s.peripheral.id() == id)
                                .map(|(addr, _)| addr.clone())
                                .collect();
                            for addr in dropped {
                                reported.remove(&addr);
                                if let Some(s) = shifters.remove(&addr) {
                                    s.notify_task.abort();
                                }
                                if std::env::var_os("INDORA_BLE_DEBUG").is_some() {
                                    let _ = tx.send(Event::Log(format!("shifter {addr} disconnected (adapter event)")));
                                }
                                let _ = tx.send(Event::ShifterDisconnected { address: addr });
                            }
                        }
                        CentralEvent::DeviceDiscovered(id)
                        | CentralEvent::DeviceUpdated(id)
                        | CentralEvent::RssiUpdate { id, .. }
                        | CentralEvent::ServicesAdvertisement { id, .. }
                        | CentralEvent::ServiceDataAdvertisement { id, .. }
                        | CentralEvent::ManufacturerDataAdvertisement { id, .. } => {
                            if is_scanning
                                && let Ok(p) = adapter.peripheral(&id).await
                            {
                                report_peripheral(p, &mut known, &mut reported, &tx).await;
                            }
                        }
                        _ => {}
                    }
                }
                _ = async {
                    if is_scanning {
                        tokio::time::sleep_until(scan_deadline).await;
                    } else {
                        std::future::pending::<()>().await;
                    }
                } => {
                    is_scanning = false;
                    let _ = adapter.stop_scan().await;
                    let _ = tx.send(Event::ScanFinished);
                }
            }
        }
    });
}

async fn next_command(rx: &mut UnboundedReceiver<Command>, later: &mut VecDeque<Command>) -> Option<Command> {
    match later.pop_front() {
        Some(cmd) => Some(cmd),
        None => rx.recv().await,
    }
}

/// Waits for `work`, a device that connects: that can take half a minute if it is asleep.
/// If there is a trainer to `steer`, it gets the next slope or target power all the same.
/// Everything else keeps its order and waits in `later`. None: the game is closing.
async fn meanwhile<T>(
    work: impl Future<Output = T>,
    rx: &mut UnboundedReceiver<Command>,
    later: &mut VecDeque<Command>,
    riding: bool,
    mut steer: impl AsyncFnMut(Command),
) -> Option<T> {
    let mut work = pin!(work);
    loop {
        let cmd = tokio::select! {
            done = &mut work => return Some(done),
            cmd = rx.recv() => cmd.unwrap_or(Command::Shutdown),
        };
        match cmd {
            Command::Shutdown => {
                later.clear();
                later.push_back(cmd);
                return None;
            }
            // What follows a change of the trainer is meant for the next one.
            Command::SetSim { .. } | Command::SetErg { .. }
                if riding && !later.iter().any(|c| matches!(c, Command::Connect { .. } | Command::Disconnect)) =>
            {
                steer(cmd).await;
            }
            _ => later.push_back(cmd),
        }
    }
}

async fn meanwhile_steering<T>(
    work: impl Future<Output = T>,
    rx: &mut UnboundedReceiver<Command>,
    later: &mut VecDeque<Command>,
    link: &mut Option<Link>,
    tx: &Sender<Event>,
) -> Option<T> {
    let riding = link.is_some();
    meanwhile(work, rx, later, riding, async |cmd| {
        if let Err(e) = steer(cmd, link, tx).await {
            let _ = tx.send(Event::Error(e));
        }
    })
    .await
}

/// The next slope or target power for the trainer, if there is one.
async fn steer(cmd: Command, link: &mut Option<Link>, tx: &Sender<Event>) -> Result<(), String> {
    let Some(l) = link.as_mut() else { return Ok(()) };
    let res = match cmd {
        Command::SetSim { grade, wind, crr, cw } => set_sim(l, grade, wind, crr, cw).await,
        Command::SetErg { watts } => set_erg(l, watts).await,
        _ => Ok(()),
    };
    handle_write_result(res, link, tx).await
}

async fn handle_write_result(res: Result<(), String>, link: &mut Option<Link>, tx: &Sender<Event>) -> Result<(), String> {
    let Err(e) = res else { return Ok(()) };
    let disconnected = is_not_connected_error(&e)
        || match link.as_ref() {
            Some(l) => !l.peripheral.is_connected().await.unwrap_or(false),
            None => false,
        };
    if disconnected {
        if let Some(l) = link.take() {
            l.notify_task.abort();
        }
        let _ = tx.send(Event::Log(format!("trainer link lost during write: {e}")));
        let _ = tx.send(Event::Disconnected);
        return Ok(());
    }
    Err(e)
}

async fn handle_fan_write_result(res: Result<(), String>, fan: &mut Option<HeadwindLink>, tx: &Sender<Event>) -> Result<(), String> {
    let Err(e) = res else { return Ok(()) };
    let disconnected = is_not_connected_error(&e)
        || match fan.as_ref() {
            Some(f) => !f.peripheral.is_connected().await.unwrap_or(false),
            None => false,
        };
    if disconnected {
        if let Some(f) = fan.take() {
            let addr = device_key(&f.peripheral);
            f.notify_task.abort();
            let _ = tx.send(Event::Log(format!("fan link lost during write: {e}")));
            let _ = tx.send(Event::FanDisconnected { address: addr });
        }
        return Ok(());
    }
    Err(e)
}

async fn first_adapter() -> Result<Adapter, String> {
    // Without it btleplug panics when asked for the adapter.
    #[cfg(target_os = "android")]
    if !crate::android::ready() {
        return Err("not available".to_string());
    }
    let manager = Manager::new().await.map_err(|e| e.to_string())?;
    manager
        .adapters()
        .await
        .map_err(|e| e.to_string())?
        .into_iter()
        .next()
        .ok_or_else(|| "none found".to_string())
}

/// The key a device is known by in the game and in the saved device list. CoreBluetooth
/// hides the Bluetooth address (btleplug reports 00:00:00:00:00:00 for every device on
/// macOS and iOS), so there the per-host peripheral UUID stands in for it.
pub(crate) fn device_key(p: &Peripheral) -> String {
    if cfg!(any(target_os = "macos", target_os = "ios")) {
        p.id().to_string()
    } else {
        p.address().to_string()
    }
}

/// Classifies a discovered BLE peripheral into service tags and whether it is relevant.
pub fn classify_services(name: &str, uuids: &[Uuid]) -> (Vec<String>, bool) {
    let mut services: Vec<String> = uuids
        .iter()
        .filter_map(|u| match *u {
            x if x == SVC_FTMS => Some("ftms".to_string()),
            x if x == SVC_CPS => Some("power".to_string()),
            x if x == SVC_CSC => Some("cadence".to_string()),
            x if x == SVC_HRS => Some("heart_rate".to_string()),
            _ => None,
        })
        .collect();
    let has_obc_svc = uuids.iter().any(|u| *u == openbikecontrol::SVC);
    let lname = name.to_lowercase();
    let is_headwind = uuids.iter().any(|u| *u == headwind::SVC_HEADWIND) || lname.contains("headwind");
    if is_headwind {
        services.push("fan".to_string());
        return (services, true);
    }
    let is_trainer_name = lname.contains("kickr")
        || lname.contains("wahoo")
        || lname.contains("zwift hub")
        || lname.contains("victory");
    if has_obc_svc {
        services.push("shifter".to_string());
    }
    let interesting = !services.is_empty() || is_trainer_name;
    (services, interesting)
}

async fn report_peripheral(
    p: Peripheral,
    known: &mut HashMap<String, Peripheral>,
    reported: &mut HashMap<String, Vec<String>>,
    tx: &Sender<Event>,
) {
    let Ok(Some(props)) = p.properties().await else { return };
    // BlueZ emits cached offline devices on adapter.events() startup with rssi == None;
    // skip them unless already connected so we don't stall trying to connect to sleeping sensors.
    if cfg!(target_os = "linux") && props.rssi.is_none() && !p.is_connected().await.unwrap_or(false) {
        return;
    }
    let name = props.local_name.clone().unwrap_or_default();
    let (services, interesting) = classify_services(&name, &props.services);
    if !interesting {
        return;
    }
    let address = device_key(&p);
    known.insert(address.clone(), p);
    if reported.get(&address) == Some(&services) && !name.is_empty() {
        return;
    }
    reported.insert(address.clone(), services.clone());
    let _ = tx.send(Event::Found { address, name, services, rssi: props.rssi.unwrap_or(0) as i32 });
}

pub(crate) async fn connect_peripheral_with_retry(p: &Peripheral, timeout: Duration, attempts: u32, label: &str) -> Result<(), String> {
    let mut last_err = String::new();
    for attempt in 1..=attempts {
        if p.is_connected().await.unwrap_or(false) {
            return Ok(());
        }
        match tokio::time::timeout(timeout, p.connect()).await {
            Ok(Ok(())) => return Ok(()),
            Ok(Err(e)) => last_err = format!("{label}: {e}"),
            Err(_) => last_err = format!("{label}: timed out"),
        }
        if attempt < attempts {
            tokio::time::sleep(Duration::from_millis(500)).await;
        }
    }
    Err(last_err)
}

async fn connect(p: Peripheral, address: &str, tx: &Sender<Event>) -> Result<Link, String> {
    connect_peripheral_with_retry(&p, Duration::from_secs(10), 3, "connect").await?;
    p.discover_services().await.map_err(|e| format!("discover: {e}"))?;
    let chars = p.characteristics();
    let find = |u: Uuid| chars.iter().find(|c| c.uuid == u).cloned();

    let mut stream = p.notifications().await.map_err(|e| e.to_string())?;
    for u in [CH_CP_MEASUREMENT, CH_HR_MEASUREMENT, CH_FTMS_STATUS, CH_ROWER_DATA] {
        if let Some(c) = find(u) {
            if let Err(e) = p.subscribe(&c).await {
                let _ = tx.send(Event::Log(format!("subscribe {u}: {e}")));
            }
        }
    }

    let mut control = Control::None;
    let mut control_char = None;
    if let Some(c) = find(CH_FTMS_CONTROL) {
        // FTMS requires indications on the control point before it accepts writes.
        p.subscribe(&c).await.map_err(|e| format!("ftms indicate: {e}"))?;
        p.write(&c, &[0x00], WriteType::WithResponse).await.map_err(|e| format!("ftms request control: {e}"))?;
        p.write(&c, &[0x07], WriteType::WithResponse).await.map_err(|e| format!("ftms start: {e}"))?;
        control = Control::Ftms;
        control_char = Some(c);
    } else if let Some(c) = find(CH_WAHOO_CONTROL) {
        p.subscribe(&c).await.map_err(|e| format!("wahoo indicate: {e}"))?;
        p.write(&c, &[0x20, 0xEE, 0xFC], WriteType::WithResponse).await.map_err(|e| format!("wahoo unlock: {e}"))?;
        control = Control::Wahoo;
        control_char = Some(c);
    }

    let name = p.properties().await.ok().flatten().and_then(|pr| pr.local_name).unwrap_or_default();
    let _ = tx.send(Event::Connected {
        address: address.to_string(),
        name,
        control: control.label().into(),
    });

    let tx2 = tx.clone();
    let notify_task = tokio::spawn(async move {
        let mut cadence = CadenceCalc::default();
        while let Some(n) = stream.next().await {
            if n.uuid == CH_CP_MEASUREMENT {
                if let Some((watts, crank)) = parse_cycling_power(&n.value) {
                    let rpm = crank.map(|(r, t)| cadence.update(r, t, Instant::now())).unwrap_or(cadence.last);
                    let _ = tx2.send(Event::Power { watts, cadence: rpm });
                }
            } else if n.uuid == CH_HR_MEASUREMENT {
                if let Some(bpm) = parse_heart_rate(&n.value) {
                    let _ = tx2.send(Event::HeartRate { bpm });
                }
            } else if n.uuid == CH_ROWER_DATA {
                if let Some(r) = parse_rower_data(&n.value) {
                    let _ = tx2.send(Event::Rowing {
                        stroke_rate: r.stroke_rate.unwrap_or(-1.0),
                        strokes: r.stroke_count.map_or(-1, i32::from),
                        pace_s: r.pace.map_or(-1, i32::from),
                        watts: r.power.map_or(-1, |w| i32::from(w.max(0))),
                        resistance: r.resistance.map_or(-1, |v| i32::from(v.max(0))),
                    });
                    if let Some(bpm) = r.heart_rate.filter(|&b| b > 0) {
                        let _ = tx2.send(Event::HeartRate { bpm: i32::from(bpm) });
                    }
                }
            } else if n.uuid == CH_FTMS_CONTROL || n.uuid == CH_WAHOO_CONTROL {
                if n.value.len() >= 3 && n.value[2] != 0x01 && n.value[0] == 0x80 {
                    let _ = tx2.send(Event::Log(format!("control point rejected op {:#04x}: result {:#04x}", n.value[1], n.value[2])));
                }
            }
        }
        let _ = tx2.send(Event::Disconnected);
    });
    Ok(Link {
        peripheral: p,
        control,
        control_char,
        road: None,
        notify_task,
    })
}

async fn write_openbikecontrol_app_info(p: &Peripheral, c: &Characteristic, data: &[u8]) -> Result<(), String> {
    let no_response = c.properties.contains(CharPropFlags::WRITE_WITHOUT_RESPONSE);
    let with_response = c.properties.contains(CharPropFlags::WRITE);
    if !no_response && !with_response {
        return Err("OpenBikeControl app information characteristic is not writable".into());
    }
    // OpenBikeControl app info can exceed the default 20-byte BLE payload.
    for chunk in data.chunks(20) {
        let wt = if no_response { WriteType::WithoutResponse } else { WriteType::WithResponse };
        if let Err(e) = p.write(c, chunk, wt).await {
            if wt == WriteType::WithoutResponse && with_response {
                p.write(c, chunk, WriteType::WithResponse)
                    .await
                    .map_err(|e| format!("OpenBikeControl app info write: {e}"))?;
            } else {
                return Err(format!("OpenBikeControl app info write: {e}"));
            }
        }
    }
    Ok(())
}

async fn connect_shifter(p: Peripheral, address: &str, tx: &Sender<Event>) -> Result<ShifterLink, String> {
    connect_peripheral_with_retry(&p, Duration::from_secs(8), 3, "OpenBikeControl connect").await?;
    p.discover_services().await.map_err(|e| format!("OpenBikeControl discover: {e}"))?;
    let chars = p.characteristics();
    let find = |u: Uuid| chars.iter().find(|c| c.uuid == u).cloned();

    let button_state = find(openbikecontrol::CH_BUTTON_STATE)
        .ok_or("OpenBikeControl bridge lacks button state characteristic")?;
    let app_info = find(openbikecontrol::CH_APP_INFO)
        .ok_or("OpenBikeControl bridge lacks app information characteristic")?;

    let mut stream = p.notifications().await.map_err(|e| e.to_string())?;
    p.subscribe(&button_state)
        .await
        .map_err(|e| format!("OpenBikeControl subscribe button state: {e}"))?;

    let info = openbikecontrol::encode_app_info(
        openbikecontrol::APP_ID,
        env!("CARGO_PKG_VERSION"),
        &openbikecontrol::SUPPORTED_BUTTONS,
    );
    write_openbikecontrol_app_info(&p, &app_info, &info).await?;

    let props = p.properties().await.ok().flatten();
    let name = props
        .and_then(|pr| pr.local_name)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| address.to_string());
    let _ = tx.send(Event::ShifterConnected { address: address.to_string(), name: name.clone() });

    let debug_ble = std::env::var_os("INDORA_BLE_DEBUG").is_some();
    let tx2 = tx.clone();
    let addr = address.to_string();
    let p_task = p.clone();
    let notify_task = tokio::spawn(async move {
        let mut state = openbikecontrol::ControllerState::default();
        let mut alive = tokio::time::interval(Duration::from_secs(2));
        alive.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            let n = tokio::select! {
                ev = stream.next() => match ev {
                    Some(n) => n,
                    None => break,
                },
                // Not every Bluetooth stack ends the notification stream when the bridge drops.
                _ = alive.tick() => {
                    if !p_task.is_connected().await.unwrap_or(false) {
                        break;
                    }
                    continue;
                }
            };
            if n.uuid != openbikecontrol::CH_BUTTON_STATE {
                continue;
            }
            if debug_ble {
                let hex: String = n.value.iter().map(|b| format!("{b:02x}")).collect::<Vec<_>>().join(" ");
                let _ = tx2.send(Event::Log(format!("OpenBikeControl {name} button state: {hex}")));
            }
            for action in state.process(&n.value) {
                let _ = tx2.send(Event::ShifterButton { action: action.action_string() });
            }
        }
        let _ = p_task.disconnect().await;
        let _ = tx2.send(Event::ShifterDisconnected { address: addr });
    });
    Ok(ShifterLink { peripheral: p, notify_task })
}

async fn write_control(l: &Link, data: &[u8]) -> Result<(), String> {
    let c = l.control_char.as_ref().ok_or("trainer has no control point")?;
    l.peripheral.write(c, data, WriteType::WithResponse).await.map_err(|e| format!("control write: {e}"))
}

/// Whether an older Wahoo trainer has to hear of the road again: another surface, or a
/// slipstream that makes more than 5 W at 36 km/h.
fn feels_different(told: Option<(u16, u16)>, road: (u16, u16)) -> bool {
    told.is_none_or(|(rolling, wind)| rolling != road.0 || wind.abs_diff(road.1) > 5)
}

async fn set_sim(l: &mut Link, grade: f32, wind: f32, crr: f32, cw: f32) -> Result<(), String> {
    match l.control {
        Control::Ftms => {
            let mut d = vec![0x11];
            d.extend_from_slice(&((wind * 1000.0).round() as i16).to_le_bytes());
            d.extend_from_slice(&((grade * 100.0).round().clamp(-32768.0, 32767.0) as i16).to_le_bytes());
            d.push((crr * 10000.0).round().clamp(0.0, 255.0) as u8);
            d.push((cw * 100.0).round().clamp(0.0, 255.0) as u8);
            write_control(l, &d).await
        }
        Control::Wahoo => {
            // op 0x43: rider weight (kg*100), rolling resistance (*10000), wind resistance (*1000)
            let road = ((crr * 10000.0).round() as u16, (cw * 1000.0).round() as u16);
            if feels_different(l.road, road) {
                let mut d = vec![0x43];
                d.extend_from_slice(&(8500u16).to_le_bytes());
                d.extend_from_slice(&road.0.to_le_bytes());
                d.extend_from_slice(&road.1.to_le_bytes());
                write_control(l, &d).await?;
                l.road = Some(road);
            }
            let g = (grade / 100.0).clamp(-1.0, 1.0);
            let v = ((g + 1.0) * 32768.0).round().clamp(0.0, 65535.0) as u16;
            let mut d = vec![0x46];
            d.extend_from_slice(&v.to_le_bytes());
            write_control(l, &d).await
        }
        Control::None => Ok(()),
    }
}

async fn set_erg(l: &mut Link, watts: i32) -> Result<(), String> {
    let w = watts.clamp(0, 2000);
    match l.control {
        Control::Ftms => {
            let mut d = vec![0x05];
            d.extend_from_slice(&(w as i16).to_le_bytes());
            write_control(l, &d).await
        }
        Control::Wahoo => {
            l.road = None;
            let mut d = vec![0x42];
            d.extend_from_slice(&(w as u16).to_le_bytes());
            write_control(l, &d).await
        }
        Control::None => Ok(()),
    }
}

/// Returns (instantaneous power, optional (cumulative crank revs, last crank event time in 1/1024 s)).
pub fn parse_cycling_power(d: &[u8]) -> Option<(i32, Option<(u16, u16)>)> {
    if d.len() < 4 {
        return None;
    }
    let flags = u16::from_le_bytes([d[0], d[1]]);
    let watts = i16::from_le_bytes([d[2], d[3]]) as i32;
    let mut off = 4;
    if flags & 0x01 != 0 {
        off += 1;
    }
    if flags & 0x04 != 0 {
        off += 2;
    }
    if flags & 0x10 != 0 {
        off += 6;
    }
    let crank = if flags & 0x20 != 0 && d.len() >= off + 4 {
        Some((u16::from_le_bytes([d[off], d[off + 1]]), u16::from_le_bytes([d[off + 2], d[off + 3]])))
    } else {
        None
    };
    Some((watts, crank))
}

pub fn parse_heart_rate(d: &[u8]) -> Option<i32> {
    let flags = *d.first()?;
    if flags & 0x01 != 0 {
        Some(u16::from_le_bytes([*d.get(1)?, *d.get(2)?]) as i32)
    } else {
        Some(*d.get(1)? as i32)
    }
}

/// Cadence from the number of crank turns and the time of the last one (1/1024 s).
#[derive(Default)]
pub(crate) struct CadenceCalc {
    turn: Option<(u16, u16, Instant)>, // the last new turn, and when it was reported
    last: f32,
}

impl CadenceCalc {
    pub(crate) fn update(&mut self, revs: u16, time: u16, now: Instant) -> f32 {
        let Some((old_revs, old_time, reported)) = self.turn else {
            self.turn = Some((revs, time, now));
            return self.last;
        };
        let waited = now.duration_since(reported).as_secs_f32();
        let turns = revs.wrapping_sub(old_revs);
        let took = time.wrapping_sub(old_time);
        if turns > 0 && took > 0 {
            // The sensor's clock starts over every 64 s: after a long stop only the next
            // turn tells the cadence.
            self.last = if waited < 60.0 { f32::from(turns) * 60.0 * 1024.0 / f32::from(took) } else { 0.0 };
            self.turn = Some((revs, time, now));
        } else if waited > 4.0 {
            self.last = 0.0;
        } else {
            // Slow pedalling has messages without a new turn. Only when the turn is well
            // overdue the legs must be slower, or stopping.
            self.last = self.last.min(90.0 / waited);
        }
        self.last
    }
}

/// FTMS Rower Data (0x2AD1). A rower may split one reading over several
/// notifications, so every field is optional.
#[derive(Debug, Default, PartialEq)]
pub struct RowerData {
    pub stroke_rate: Option<f32>, // strokes a minute
    pub stroke_count: Option<u16>,
    pub distance_m: Option<u32>,
    pub pace: Option<u16>, // seconds per 500 m
    pub power: Option<i16>, // watts
    pub resistance: Option<i16>,
    pub heart_rate: Option<u8>,
}

pub fn parse_rower_data(d: &[u8]) -> Option<RowerData> {
    let mut at = 2usize;
    let mut take = |n: usize| -> Option<u32> {
        let bytes = d.get(at..at + n)?;
        at += n;
        Some(bytes.iter().rev().fold(0u32, |v, &b| (v << 8) | u32::from(b)))
    };
    let flags = u16::from_le_bytes([*d.first()?, *d.get(1)?]);
    let has = |bit: u16| flags & (1 << bit) != 0;
    let mut r = RowerData::default();
    // Bit 0 is "more data": the stroke fields come with the last part only.
    if !has(0) {
        r.stroke_rate = Some(take(1)? as f32 * 0.5);
        r.stroke_count = Some(take(2)? as u16);
    }
    if has(1) {
        take(1)?; // average stroke rate
    }
    if has(2) {
        r.distance_m = Some(take(3)?);
    }
    if has(3) {
        r.pace = Some(take(2)? as u16);
    }
    if has(4) {
        take(2)?; // average pace
    }
    if has(5) {
        r.power = Some(take(2)? as u16 as i16);
    }
    if has(6) {
        take(2)?; // average power
    }
    if has(7) {
        r.resistance = Some(take(2)? as u16 as i16);
    }
    if has(8) {
        take(5)?; // energy: total, per hour, per minute
    }
    if has(9) {
        r.heart_rate = Some(take(1)? as u8);
    }
    // Metabolic equivalent, elapsed and remaining time follow: not needed.
    Some(r)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rower_data_with_all_we_use() {
        // distance, pace, power, resistance, heart rate
        let flags: u16 = (1 << 2) | (1 << 3) | (1 << 5) | (1 << 7) | (1 << 9);
        let mut d = flags.to_le_bytes().to_vec();
        d.extend_from_slice(&[56, 0x2A, 0x01]); // 28 spm, 298 strokes
        d.extend_from_slice(&[0xE8, 0x03, 0x00]); // 1000 m
        d.extend_from_slice(&125u16.to_le_bytes()); // 2:05 / 500 m
        d.extend_from_slice(&180i16.to_le_bytes());
        d.extend_from_slice(&6i16.to_le_bytes());
        d.push(142);
        assert_eq!(
            parse_rower_data(&d),
            Some(RowerData {
                stroke_rate: Some(28.0),
                stroke_count: Some(298),
                distance_m: Some(1000),
                pace: Some(125),
                power: Some(180),
                resistance: Some(6),
                heart_rate: Some(142),
            })
        );
    }

    #[test]
    fn rower_data_in_parts_and_cut_short() {
        // "More data": power alone, without the stroke fields.
        let flags: u16 = 1 | (1 << 5);
        let mut d = flags.to_le_bytes().to_vec();
        d.extend_from_slice(&210i16.to_le_bytes());
        let r = parse_rower_data(&d).unwrap();
        assert_eq!((r.stroke_rate, r.power), (None, Some(210)));
        assert_eq!(parse_rower_data(&d[..3]), None);
        assert_eq!(parse_rower_data(&[0x00]), None);
    }

    #[test]
    fn power_with_crank_data() {
        // flags 0x0020, 250 W, crank revs 10, time 1024
        let d = [0x20, 0x00, 0xFA, 0x00, 0x0A, 0x00, 0x00, 0x04];
        assert_eq!(parse_cycling_power(&d), Some((250, Some((10, 1024)))));
    }

    #[test]
    fn cadence_from_crank_events() {
        let mut c = CadenceCalc::default();
        let start = Instant::now();
        c.update(10, 0, start);
        // 1.5 revs/s ... one rev in 683/1024 s ≈ 90 rpm
        let rpm = c.update(11, 683, start + Duration::from_millis(667));
        assert!((rpm - 89.96).abs() < 0.1, "{rpm}");
    }

    #[test]
    fn cadence_between_two_turns() {
        // 50 rpm and four messages a second: most of them come without a new turn.
        let start = Instant::now();
        let mut c = CadenceCalc::default();
        let mut message = |seconds: f32, turns: u16| {
            let turned_at = (f64::from(turns) * 1.2 * 1024.0) as u32 as u16;
            c.update(turns, turned_at, start + Duration::from_secs_f32(seconds))
        };
        for i in 0..80 {
            let t = i as f32 * 0.25;
            let rpm = message(t, (t / 1.2) as u16);
            assert!(t < 2.5 || (rpm - 50.0).abs() < 0.1, "{rpm} after {t} s");
        }
        // The last turn was at 19.2 s. The rider stops, and starts again a good minute later.
        let slower = message(22.2, 16);
        assert!((1.0..40.0).contains(&slower), "{slower}");
        assert_eq!(message(24.0, 16), 0.0);
        assert_eq!(message(19.2 + 64.8, 17 + 53), 0.0);
        assert!((message(19.2 + 66.0, 18 + 53) - 50.0).abs() < 0.1);
    }

    /// A strap that takes 100 ms to connect while `sent` comes in: what the trainer was
    /// told, what is left for later, and whether the strap was waited for.
    fn while_connecting(sent: Vec<Command>, riding: bool) -> (Vec<Command>, Vec<Command>, bool) {
        let rt = tokio::runtime::Builder::new_current_thread().enable_time().build().unwrap();
        rt.block_on(async {
            let (commands, mut rx) = tokio::sync::mpsc::unbounded_channel();
            let mut later = VecDeque::new();
            let mut told = Vec::new();
            for cmd in sent {
                commands.send(cmd).unwrap();
            }
            let strap = tokio::time::sleep(Duration::from_millis(100));
            let done = meanwhile(strap, &mut rx, &mut later, riding, async |cmd| told.push(cmd)).await;
            (told, later.into(), done.is_some())
        })
    }

    #[test]
    fn trainer_is_steered_while_a_strap_connects() {
        let slope = |grade: f32| Command::SetSim { grade, wind: 0.0, crr: 0.004, cw: 0.2 };
        let (told, later, done) = while_connecting(
            vec![slope(3.0), Command::Scan { seconds: 8.0 }, Command::SetErg { watts: 200 }, Command::SetFanSpeed { percent: 40 }],
            true,
        );
        assert!(done);
        assert!(matches!(told[..], [Command::SetSim { .. }, Command::SetErg { watts: 200 }]), "{told:?}");
        assert!(matches!(later[..], [Command::Scan { .. }, Command::SetFanSpeed { .. }]), "{later:?}");

        // Without a trainer everything waits, and so does what follows a change of the trainer.
        let (told, later, _) = while_connecting(vec![slope(3.0), Command::Disconnect], false);
        assert!(told.is_empty() && later.len() == 2, "{told:?} {later:?}");
        let (told, later, _) = while_connecting(vec![slope(3.0), Command::Disconnect, slope(4.0)], true);
        assert_eq!(told.len(), 1);
        assert!(matches!(later[..], [Command::Disconnect, Command::SetSim { .. }]), "{later:?}");
    }

    #[test]
    fn closing_the_game_does_not_wait_for_a_strap() {
        let (_, later, done) = while_connecting(vec![Command::Scan { seconds: 8.0 }, Command::Shutdown], true);
        assert!(!done);
        assert!(matches!(later[..], [Command::Shutdown]), "{later:?}");
    }

    #[test]
    fn older_wahoo_trainers_hear_of_trail_and_slipstream() {
        let road = Some((40, 190));
        assert!(feels_different(None, (40, 190)));
        assert!(!feels_different(road, (40, 187)));
        assert!(feels_different(road, (120, 190)));      // on a trail
        assert!(feels_different(road, (40, 133)));       // behind somebody
    }

    #[test]
    fn heart_rate_formats() {
        assert_eq!(parse_heart_rate(&[0x00, 142]), Some(142));
        assert_eq!(parse_heart_rate(&[0x01, 0x2C, 0x01]), Some(300));
    }

    #[test]
    fn classify_trainer_and_shifters() {
        let (svcs, ok) = classify_services("KICKR CORE 1234", &[SVC_FTMS, SVC_CPS]);
        assert!(ok);
        assert!(svcs.contains(&"ftms".to_string()));
        assert!(!svcs.contains(&"shifter".to_string()));

        let (svcs, ok) = classify_services("BikeControl", &[openbikecontrol::SVC]);
        assert!(ok);
        assert_eq!(svcs, vec!["shifter".to_string()]);

        // Wahoo Headwind: must classify as "fan" and never as trainer even with "KICKR" / "Wahoo" in name.
        for hw_name in ["HEADWIND 1234", "KICKR HEADWIND 5678", "Wahoo HEADWIND"] {
            let (svcs, ok) = classify_services(hw_name, &[]);
            assert!(ok, "{hw_name}");
            assert_eq!(svcs, vec!["fan".to_string()], "{hw_name}");
        }
        let (svcs, ok) = classify_services("", &[headwind::SVC_HEADWIND]);
        assert!(ok);
        assert_eq!(svcs, vec!["fan".to_string()]);
    }
}
