// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Indora native extension: trainer / sensor connectivity for Godot.

#[cfg(target_os = "android")]
mod android;
mod ble;
mod capture;
mod cliffs;
mod fit;
mod headwind;
mod openbikecontrol;
mod roadpath;
mod sensor;
mod terrain;

use std::sync::mpsc::{self, Receiver};
use std::thread::JoinHandle;

use godot::classes::image::Format as ImageFormat;
use godot::classes::Image;
use godot::prelude::*;
use tokio::sync::mpsc::{unbounded_channel, UnboundedSender};

use ble::{Command, Event};

struct IndoraExtension;

#[gdextension]
unsafe impl ExtensionLibrary for IndoraExtension {}

/// Node that owns the Bluetooth worker thread and turns its events into signals.
#[derive(GodotClass)]
#[class(base = Node)]
pub struct TrainerLink {
    base: Base<Node>,
    tx: Option<UnboundedSender<Command>>,
    rx: Option<Receiver<Event>>,
    worker: Option<JoinHandle<()>>,
    /// Control protocol of the connected trainer: "", "ftms", "wahoo" or "none".
    #[var]
    control: GString,
    #[var]
    connected: bool,
}

#[godot_api]
impl INode for TrainerLink {
    fn init(base: Base<Node>) -> Self {
        Self {
            base,
            tx: None,
            rx: None,
            worker: None,
            control: GString::new(),
            connected: false,
        }
    }

    fn ready(&mut self) {
        let (cmd_tx, cmd_rx) = unbounded_channel();
        let (ev_tx, ev_rx) = mpsc::channel();
        match std::thread::Builder::new().name("indora-ble".into()).spawn(move || ble::run(cmd_rx, ev_tx)) {
            Ok(h) => {
                self.worker = Some(h);
                self.tx = Some(cmd_tx);
                self.rx = Some(ev_rx);
            }
            Err(e) => godot_error!("TrainerLink: cannot start BLE thread: {e}"),
        }
    }

    fn process(&mut self, _delta: f64) {
        let events: Vec<Event> = match &self.rx {
            Some(rx) => rx.try_iter().collect(),
            None => return,
        };
        for ev in events {
            self.dispatch(ev);
        }
    }

    fn exit_tree(&mut self) {
        self.send(Command::Shutdown);
        self.tx = None;
        if let Some(h) = self.worker.take() {
            let _ = h.join();
        }
    }
}

#[godot_api]
impl TrainerLink {
    #[signal]
    fn device_found(address: GString, name: GString, services: PackedStringArray, rssi: i32);
    #[signal]
    fn scan_finished();
    #[signal]
    fn trainer_connected(address: GString, name: GString, control: GString);
    #[signal]
    fn trainer_disconnected();
    #[signal]
    fn shifter_connected(address: GString, name: GString);
    #[signal]
    fn shifter_disconnected(address: GString);
    #[signal]
    fn shifter_button(action: GString);
    #[signal]
    fn power_updated(watts: i32, cadence: f32);
    #[signal]
    fn heart_rate_updated(bpm: i32);

    #[signal]
    fn rowing_updated(stroke_rate: f32, strokes: i32, pace_s: i32, watts: i32, resistance: i32);
    #[signal]
    fn sensor_connected(address: GString, name: GString, kind: GString, battery: i32);
    #[signal]
    fn sensor_disconnected(address: GString);
    #[signal]
    fn sensor_heart_rate(bpm: i32);
    #[signal]
    fn sensor_cadence(rpm: f32);
    #[signal]
    fn fan_connected(address: GString, name: GString);
    #[signal]
    fn fan_disconnected(address: GString);
    #[signal]
    fn fan_state_updated(percent: i32, mode: i32);
    #[signal]
    fn connect_failed(address: GString, message: GString);
    #[signal]
    fn adapter_missing(message: GString);
    #[signal]
    fn error(message: GString);

    /// Scan for trainers and sensors for the given number of seconds.
    #[func]
    fn scan(&mut self, seconds: f32) {
        self.send(Command::Scan { seconds });
    }

    /// Connect a sensor beside the trainer: "heart_rate" or "cadence".
    #[func]
    fn connect_sensor(&mut self, address: GString, kind: GString) {
        self.send(Command::ConnectSensor { address: address.to_string(), kind: kind.to_string() });
    }

    #[func]
    fn disconnect_sensor(&mut self, address: GString) {
        self.send(Command::DisconnectSensor { address: address.to_string() });
    }

    #[func]
    fn connect_device(&mut self, address: GString) {
        self.send(Command::Connect { address: address.to_string() });
    }

    #[func]
    fn disconnect_device(&mut self) {
        self.send(Command::Disconnect);
    }

    /// Connect to an OpenBikeControl controller or bridge (for example BikeControl).
    #[func]
    fn connect_shifter(&mut self, address: GString) {
        self.send(Command::ConnectShifter { address: address.to_string() });
    }

    #[func]
    fn disconnect_shifters(&mut self) {
        self.send(Command::DisconnectShifters);
    }

    /// Connect to a Wahoo KICKR HEADWIND smart fan.
    #[func]
    fn connect_fan(&mut self, address: GString) {
        self.send(Command::ConnectFan { address: address.to_string() });
    }

    #[func]
    fn disconnect_fan(&mut self) {
        self.send(Command::DisconnectFan);
    }

    /// Sets Wahoo Headwind manual fan speed percentage (0..100).
    #[func]
    fn set_fan_speed(&mut self, percent: i32) {
        self.send(Command::SetFanSpeed { percent: percent.clamp(0, 100) as u8 });
    }

    /// Puts the Wahoo Headwind into standby/off mode.
    #[func]
    fn set_fan_standby(&mut self) {
        self.send(Command::SetFanStandby);
    }

    /// Simulation mode: grade in %, wind in m/s, rolling resistance coefficient, wind resistance (kg/m).
    #[func]
    fn set_simulation(&mut self, grade_percent: f32, wind_mps: f32, crr: f32, cw: f32) {
        self.send(Command::SetSim { grade: grade_percent, wind: wind_mps, crr, cw });
    }

    /// ERG mode: hold the given power regardless of cadence.
    #[func]
    fn set_target_power(&mut self, watts: i32) {
        self.send(Command::SetErg { watts });
    }
}

/// Collects 1 Hz ride samples and writes them as a FIT activity file.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct RideRecorder {
    activity: fit::Activity,
    last_altitude: Option<f32>,
    pending_break: bool,
}

#[godot_api]
impl RideRecorder {
    /// Adds one sample. `unix_time` in seconds (Time.get_unix_time_from_system()).
    /// `world_x` and `world_z` are the local world horizontal coordinates in metres
    /// (+x East, -z North); pass NaN when no world position is available.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn add_sample(
        &mut self,
        unix_time: f64,
        distance_m: f64,
        speed_mps: f32,
        altitude_m: f32,
        power_w: i32,
        cadence_rpm: f32,
        heart_rate: i32,
        world_x: f32,
        world_z: f32,
    ) {
        if let Some(prev) = self.last_altitude {
            if altitude_m > prev {
                self.activity.total_ascent_m += altitude_m - prev;
            }
        }
        self.last_altitude = Some(altitude_m);
        let world_pos = (world_x.is_finite() && world_z.is_finite()).then_some((world_x, world_z));
        let track_break = self.pending_break && !self.activity.samples.is_empty();
        self.pending_break = false;
        self.activity.samples.push(fit::Sample {
            time: unix_time.floor() as i64,
            distance_m,
            speed_mps,
            altitude_m,
            power_w: power_w.clamp(0, 65534) as u16,
            cadence_rpm: cadence_rpm.round().clamp(0.0, 254.0) as u8,
            heart_rate: heart_rate.clamp(0, 254) as u8,
            world_pos,
            track_break,
        });
    }

    /// Marks a discontinuous jump in position (e.g. changing route mid-ride) so the
    /// next recorded sample emits a FIT timer stop/start pair and does not count
    /// the instant altitude difference toward total ascent.
    #[func]
    fn mark_break(&mut self) {
        if !self.activity.samples.is_empty() {
            self.pending_break = true;
        }
        self.last_altitude = None;
    }

    /// Forces a file's written data to disk (the ride journal), on a thread so
    /// that a slow disk never stalls a frame.
    #[func]
    fn sync_to_disk(path: GString) {
        let path = path.to_string();
        std::thread::spawn(move || {
            if let Ok(f) = std::fs::OpenOptions::new().append(true).open(path) {
                let _ = f.sync_data();
            }
        });
    }

    #[func]
    fn sample_count(&self) -> i64 {
        self.activity.samples.len() as i64
    }

    /// Sets the virtual map id (`valley`, `fantasy`, `volcano`) used to anchor GPS coordinates.
    #[func]
    fn set_map(&mut self, map_id: GString) {
        self.activity.map_id = map_id.to_string();
    }

    /// Sets the activity sport (`cycling` or `rowing`) based on the trainer type.
    #[func]
    fn set_sport(&mut self, sport: GString) {
        self.activity.sport = fit::Sport::from_name(&sport.to_string());
    }

    /// Sets the local UTC offset in seconds (positive east of UTC) for FIT `local_timestamp`.
    #[func]
    fn set_utc_offset(&mut self, offset_secs: i32) {
        self.activity.utc_offset_secs = offset_secs;
    }

    /// Writes the FIT file; returns an empty string on success, else the error.
    #[func]
    fn save_fit(&self, path: GString) -> GString {
        if self.activity.samples.len() < 2 {
            return GString::from("not enough samples");
        }
        match fit::write_file(std::path::Path::new(&path.to_string()), &self.activity) {
            Ok(()) => GString::new(),
            Err(e) => GString::from(e.to_string().as_str()),
        }
    }

    #[func]
    fn clear(&mut self) {
        self.activity = fit::Activity::default();
        self.last_altitude = None;
    }
}

impl TrainerLink {
    fn send(&self, cmd: Command) {
        if let Some(tx) = &self.tx {
            let _ = tx.send(cmd);
        }
    }

    fn emit(&mut self, signal: &str, args: &[Variant]) {
        self.base_mut().emit_signal(signal, args);
    }

    fn dispatch(&mut self, ev: Event) {
        match ev {
            Event::Found { address, name, services, rssi } => {
                let services: PackedStringArray = services.iter().map(|s| GString::from(s.as_str())).collect();
                self.emit("device_found", &[address.to_variant(), name.to_variant(), services.to_variant(), rssi.to_variant()]);
            }
            Event::ScanFinished => self.emit("scan_finished", &[]),
            Event::Connected { address, name, control } => {
                self.connected = true;
                self.control = GString::from(control.as_str());
                self.emit("trainer_connected", &[address.to_variant(), name.to_variant(), control.to_variant()]);
            }
            Event::Disconnected => {
                if self.connected {
                    self.connected = false;
                    self.emit("trainer_disconnected", &[]);
                }
            }
            Event::ShifterConnected { address, name } => {
                self.emit("shifter_connected", &[address.to_variant(), name.to_variant()]);
            }
            Event::ShifterDisconnected { address } => {
                self.emit("shifter_disconnected", &[address.to_variant()]);
            }
            Event::ShifterButton { action } => {
                self.emit("shifter_button", &[action.to_variant()]);
            }
            Event::Power { watts, cadence } => self.emit("power_updated", &[watts.to_variant(), cadence.to_variant()]),
            Event::HeartRate { bpm } => self.emit("heart_rate_updated", &[bpm.to_variant()]),
            Event::Rowing { stroke_rate, strokes, pace_s, watts, resistance } => {
                self.emit("rowing_updated", &[stroke_rate.to_variant(), strokes.to_variant(), pace_s.to_variant(), watts.to_variant(), resistance.to_variant()]);
            }
            Event::SensorConnected { address, name, kind, battery } => {
                self.emit("sensor_connected", &[address.to_variant(), name.to_variant(), kind.to_variant(), battery.to_variant()]);
            }
            Event::SensorDisconnected { address } => self.emit("sensor_disconnected", &[address.to_variant()]),
            Event::SensorHeartRate { bpm } => self.emit("sensor_heart_rate", &[bpm.to_variant()]),
            Event::SensorCadence { rpm } => self.emit("sensor_cadence", &[rpm.to_variant()]),
            Event::FanConnected { address, name } => {
                self.emit("fan_connected", &[address.to_variant(), name.to_variant()]);
            }
            Event::FanDisconnected { address } => {
                self.emit("fan_disconnected", &[address.to_variant()]);
            }
            Event::FanState { speed_pct, mode } => {
                self.emit("fan_state_updated", &[i32::from(speed_pct).to_variant(), i32::from(mode).to_variant()]);
            }
            Event::ConnectFailed { address, error } => {
                godot_warn!("[ble] {address}: {error}");
                self.emit("connect_failed", &[address.to_variant(), error.to_variant()]);
            }
            Event::NoAdapter(msg) => {
                godot_warn!("[ble] {msg}");
                self.emit("adapter_missing", &[msg.to_variant()]);
            }
            Event::Log(msg) => godot_print!("[ble] {msg}"),
            Event::Error(msg) => {
                godot_warn!("[ble] {msg}");
                self.emit("error", &[msg.to_variant()]);
            }
        }
    }
}


/// Heavy terrain bakes for the world builder (erosion, horizon maps).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct TerrainBake {}

#[godot_api]
impl TerrainBake {
    /// Hydraulic erosion. `mask` (0..1 per node) limits where material may be removed.
    #[func]
    fn erode(heights: PackedFloat32Array, mask: PackedFloat32Array, res: i32, cell: f32, droplets: i32, seed: i64) -> PackedFloat32Array {
        let mut h = heights.as_slice().to_vec();
        let p = terrain::ErodeParams { droplets: droplets.max(0) as usize, seed: seed as u64, ..Default::default() };
        terrain::erode(&mut h, mask.as_slice(), res as usize, cell, &p);
        PackedFloat32Array::from(h.as_slice())
    }

    /// Horizon maps: 4 RGBA8 images (16 directions) followed by one L8 sky-visibility image.
    #[func]
    fn horizon(heights: PackedFloat32Array, res: i32, cell: f32, max_dist: f32) -> PackedByteArray {
        let (mut hz, ao) = terrain::horizon(heights.as_slice(), res as usize, cell, max_dist);
        hz.extend_from_slice(&ao);
        PackedByteArray::from(hz.as_slice())
    }

    /// Blend weights (16) that select the horizon for a sun azimuth atan2(z, x).
    #[func]
    fn sun_weights(azimuth: f32) -> PackedFloat32Array {
        PackedFloat32Array::from(terrain::sun_weights(azimuth).as_slice())
    }

    /// Render-grid heights ((res-1)*2+1 per side) with ridged rock detail and erosion.
    #[func]
    fn refine(coarse: PackedFloat32Array, mask: PackedFloat32Array, res: i32, cell: f32, amplitude: f32, droplets: i32, seed: i64) -> PackedFloat32Array {
        let h = terrain::refine(coarse.as_slice(), mask.as_slice(), res as usize, cell, amplitude, droplets.max(0) as usize, seed as u64);
        PackedFloat32Array::from(h.as_slice())
    }

    /// Road layout over the map (see roadpath.rs): lattice nodes from `start` to
    /// `goal` in map cells, as flat [i0, j0, i1, j1, ...]; empty if unreachable.
    #[func]
    fn road_path(heights: PackedFloat32Array, blocked: PackedByteArray, res: i32, cell: f32, start: Vector2i, goal: Vector2i, start_dir: Vector2, step: i32, grade_ok: f32) -> PackedInt32Array {
        let p = roadpath::PathParams { step, grade_ok, start_dir: roadpath::heading_of(start_dir.x, start_dir.y) };
        let path = roadpath::road_path(heights.as_slice(), blocked.as_slice(), res as usize, cell, (start.x, start.y), (goal.x, goal.y), &p);
        let flat: Vec<i32> = path.iter().flat_map(|c| [c.0, c.1]).collect();
        PackedInt32Array::from(flat.as_slice())
    }

    /// The ground without what reaches over the roads (`lines`: their centre lines, `width`
    /// to each side); it stays `below` metres under them.
    #[func]
    fn clear_roads(heights: PackedFloat32Array, res: i32, cell: f32, lines: Array<PackedVector3Array>, width: f32, below: f32) -> PackedFloat32Array {
        let mut h = heights.as_slice().to_vec();
        for line in lines.iter_shared() {
            let line: Vec<[f32; 3]> = line.as_slice().iter().map(|p| [p.x, p.y, p.z]).collect();
            terrain::clear_road(&mut h, res as usize, cell, &line, width, below);
        }
        PackedFloat32Array::from(h.as_slice())
    }

    #[func]
    fn downsample2(fine: PackedFloat32Array, fres: i32) -> PackedFloat32Array {
        PackedFloat32Array::from(terrain::downsample2(fine.as_slice(), fres as usize).as_slice())
    }

    /// [vertices, normals, uvs, tangents, indices] for one terrain chunk.
    #[func]
    fn chunk_arrays(heights: PackedFloat32Array, res: i32, cell: f32, half: f32, i0: i32, j0: i32, cells: i32) -> VarArray {
        let a = terrain::chunk_arrays(heights.as_slice(), res as usize, cell, half, i0 as usize, j0 as usize, cells as usize);
        let verts: PackedVector3Array = a.verts.iter().map(|v| Vector3::new(v[0], v[1], v[2])).collect();
        let norms: PackedVector3Array = a.normals.iter().map(|v| Vector3::new(v[0], v[1], v[2])).collect();
        let uvs: PackedVector2Array = a.uvs.iter().map(|v| Vector2::new(v[0], v[1])).collect();
        let tans = PackedFloat32Array::from(a.tangents.as_slice());
        let idx = PackedInt32Array::from(a.indices.as_slice());
        let mut out = VarArray::new();
        for v in [verts.to_variant(), norms.to_variant(), uvs.to_variant(), tans.to_variant(), idx.to_variant()] {
            out.push(&v);
        }
        out
    }

    /// [error in metres, indices, error, indices ..]: coarser levels of the same chunk.
    #[func]
    fn chunk_lods(heights: PackedFloat32Array, res: i32, i0: i32, j0: i32, cells: i32, steps: i32) -> VarArray {
        let mut out = VarArray::new();
        for l in terrain::chunk_lods(heights.as_slice(), res as usize, i0 as usize, j0 as usize, cells as usize, steps as usize) {
            out.push(&l.error.to_variant());
            out.push(&PackedInt32Array::from(l.indices.as_slice()).to_variant());
        }
        out
    }

    /// Rock faces within `params.range` of a road (see cliffs.rs): the rock weight
    /// per node, then one [vertices, normals, uvs, uv2s, tangents, indices] per
    /// map chunk.
    /// `road_dist` is on the gameplay grid (INF or large = unknown), `displacement`
    /// a square 8-bit map, `keep_out` holds (x, z, radius).
    #[func]
    fn cliffs(heights: PackedFloat32Array, res: i32, cell: f32, road_dist: PackedFloat32Array, displacement: PackedByteArray, keep_out: PackedVector3Array, params: VarDictionary) -> VarArray {
        let num = |k: &str, d: f32| params.get(k).and_then(|v| v.try_to::<f64>().ok()).map_or(d, |v| v as f32);
        let res = res as usize;
        let coarse = (res - 1) / 2 + 1;
        let mut dist = road_dist.as_slice().to_vec();
        for d in &mut dist {
            *d = if d.is_finite() { d.min(1e9) } else { 1e9 };
        }
        cliffs::spread_distance(&mut dist, coarse, cell * 2.0);
        // To the render grid (bilinear).
        let mut fine = vec![0.0f32; res * res];
        for j in 0..res {
            for i in 0..res {
                let (a, b) = (i / 2, j / 2);
                let (a1, b1) = (a + i % 2, b + j % 2);
                fine[j * res + i] = 0.25 * (dist[b * coarse + a] + dist[b * coarse + a1] + dist[b1 * coarse + a] + dist[b1 * coarse + a1]);
            }
        }
        let keep: Vec<[f32; 3]> = keep_out.as_slice().iter().map(|v| [v.x, v.y, v.z]).collect();
        let inp = cliffs::Input { heights: heights.as_slice(), res, cell, half: (res - 1) as f32 * cell * 0.5, road_dist: &fine, disp: displacement.as_slice(), keep_out: &keep };
        let p = cliffs::CliffParams {
            tile: num("tile", 8.0),
            tile_big: num("tile_big", 35.0),
            amp: num("amp", 1.0),
            amp_big: num("amp_big", 4.0),
            range: num("range", 350.0),
            slope: [num("slope_from", 0.18), num("slope_to", 0.32)],
            outcrops: num("outcrops", 0.0),
        };
        let mut out = VarArray::new();
        let (chunks, weight) = cliffs::build(&inp, &p);
        out.push(&PackedFloat32Array::from(weight.as_slice()).to_variant());
        for c in chunks {
            let v3 = |a: &[[f32; 3]]| a.iter().map(|v| Vector3::new(v[0], v[1], v[2])).collect::<PackedVector3Array>();
            let v2 = |a: &[[f32; 2]]| a.iter().map(|v| Vector2::new(v[0], v[1])).collect::<PackedVector2Array>();
            let mut part = VarArray::new();
            for v in [v3(&c.verts).to_variant(), v3(&c.normals).to_variant(), v2(&c.uvs).to_variant(), v2(&c.uv2s).to_variant(), PackedFloat32Array::from(c.tangents.as_slice()).to_variant(), PackedInt32Array::from(c.indices.as_slice()).to_variant()] {
                part.push(&v);
            }
            out.push(&part.to_variant());
        }
        out
    }

    /// `mask` (square, 8 bit, the whole map) without the places where rock stands.
    #[func]
    fn clear_rock(mask: PackedByteArray, weight: PackedFloat32Array) -> PackedByteArray {
        let mut m = mask.as_slice().to_vec();
        let (n, res) = ((m.len() as f64).sqrt() as usize, (weight.len() as f64).sqrt() as usize);
        cliffs::clear_rock(&mut m, n, weight.as_slice(), res);
        PackedByteArray::from(m.as_slice())
    }

    #[func]
    fn max_horizon_deg() -> f32 {
        terrain::MAX_HORIZON_DEG
    }
}

/// Live window / display capture for the in-ride screenshare PiP viewer.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct ScreenShare {
    base: Base<RefCounted>,
    session: capture::CaptureSession,
}

#[godot_api]
impl ScreenShare {
    #[func]
    fn is_available(&self) -> bool {
        capture::is_os_capture_available()
    }

    #[func]
    fn list_sources(&self) -> Array<VarDictionary> {
        let mut out = Array::new();
        for s in capture::list_os_sources() {
            let mut d = VarDictionary::new();
            d.set("id", s.id);
            d.set("kind", s.kind);
            d.set("title", s.title);
            d.set("app", s.app);
            out.push(&d);
        }
        out
    }

    #[func]
    fn start(&mut self, source_id: GString, max_width: i32, fps: i32) -> bool {
        self.session.start_os(source_id.to_string(), max_width.max(320) as u32, fps.clamp(5, 30) as u32)
    }

    #[func]
    fn start_test_pattern(&mut self, width: i32, height: i32) -> bool {
        self.session.start_test_pattern(width.max(160) as u32, height.max(90) as u32, 15)
    }

    #[func]
    fn stop(&mut self) {
        self.session.stop();
    }

    #[func]
    fn poll_frame(&self) -> bool {
        self.session.poll_frame()
    }

    #[func]
    fn get_image(&self) -> Option<Gd<Image>> {
        let frame = self.session.take_frame()?;
        let data = PackedByteArray::from(frame.rgba.as_slice());
        Image::create_from_data(frame.width as i32, frame.height as i32, false, ImageFormat::RGBA8, &data)
    }

    #[func]
    fn status(&self) -> GString {
        GString::from(&self.session.status())
    }

    #[func]
    fn source_title(&self) -> GString {
        GString::from(&self.session.title)
    }
}
