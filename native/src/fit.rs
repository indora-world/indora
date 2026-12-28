// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Minimal FIT activity encoder (Garmin FIT protocol) for indoor rides.
//!
//! Writes file_id, sport, timer events, 1 Hz records (including WGS84 GPS
//! coordinates projected onto a per-map open-ocean anchor), one lap, one
//! session and the activity message. Sport is derived from the trainer type
//! (cycling or rowing) with sub_sport = virtual_activity.

use std::io::Write;

/// Seconds between the Unix epoch and the FIT epoch (1989-12-31T00:00:00Z).
pub const FIT_EPOCH_OFFSET: i64 = 631_065_600;

const BT_ENUM: u8 = 0x00;
const BT_UINT8: u8 = 0x02;
const BT_UINT16: u8 = 0x84;
const BT_SINT32: u8 = 0x85;
const BT_UINT32: u8 = 0x86;
const BT_UINT32Z: u8 = 0x8C;

const MESG_FILE_ID: u16 = 0;
const MESG_SPORT: u16 = 12;
const MESG_SESSION: u16 = 18;
const MESG_LAP: u16 = 19;
const MESG_RECORD: u16 = 20;
const MESG_EVENT: u16 = 21;
const MESG_ACTIVITY: u16 = 34;

const SPORT_CYCLING: u8 = 2;
const SPORT_ROWING: u8 = 15;
const SUB_SPORT_VIRTUAL: u8 = 58;

const METERS_PER_DEG_LAT: f64 = 111_320.0;
const SEMICIRCLES_PER_DEG: f64 = 2_147_483_648.0 / 180.0; // 2^31 / 180

/// Activity sport exported in FIT `sport`, `lap`, and `session` messages.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Sport {
    #[default]
    Cycling,
    Rowing,
}

impl Sport {
    pub fn from_name(name: &str) -> Self {
        match name {
            "rowing" => Self::Rowing,
            _ => Self::Cycling,
        }
    }

    fn fit_id(self) -> u8 {
        match self {
            Self::Cycling => SPORT_CYCLING,
            Self::Rowing => SPORT_ROWING,
        }
    }
}

/// Low-latitude open-ocean WGS84 anchor (degrees) for a virtual map.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GeoOrigin {
    pub lat_deg: f64,
    pub lon_deg: f64,
}

/// Returns a distinct low-latitude open-ocean WGS84 anchor for each virtual map
/// (`valley`, `fantasy`, `volcano`), far from land, (0, 0), polar latitudes,
/// and the antimeridian (±180°). Unknown ids fall back to `valley`.
pub fn map_origin(map_id: &str) -> GeoOrigin {
    match map_id {
        "fantasy" => GeoOrigin { lat_deg: -15.0, lon_deg: -15.0 },
        "volcano" => GeoOrigin { lat_deg: -15.0, lon_deg: 85.0 },
        _ => GeoOrigin { lat_deg: -10.0, lon_deg: -145.0 },
    }
}

/// Projects local world `(x, z)` metres (+x East, -z North) to WGS84
/// `(lat_deg, lon_deg)` around `origin`.
pub fn world_to_wgs84(origin: GeoOrigin, world_x: f64, world_z: f64) -> (f64, f64) {
    let dx = world_x;
    let dy = -world_z;
    let lat = origin.lat_deg + dy / METERS_PER_DEG_LAT;
    let lon = origin.lon_deg + dx / (METERS_PER_DEG_LAT * origin.lat_deg.to_radians().cos());
    (lat, lon)
}

/// Encodes WGS84 degrees into FIT semicircles (`degrees * 2^31 / 180`).
pub fn deg_to_semicircles(deg: f64) -> i32 {
    (deg * SEMICIRCLES_PER_DEG).round().clamp((i32::MIN + 1) as f64, (i32::MAX - 1) as f64) as i32
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Sample {
    /// Unix time in seconds.
    pub time: i64,
    pub distance_m: f64,
    pub speed_mps: f32,
    pub altitude_m: f32,
    pub power_w: u16,
    pub cadence_rpm: u8,
    /// 0 = no heart rate.
    pub heart_rate: u8,
    /// Local world horizontal position `(x, z)` in metres (+x East, -z North).
    pub world_pos: Option<(f32, f32)>,
    /// True when the rider jumped to another route/location immediately before
    /// this sample, so FIT emits a timer stop/start pair to break the GPS line.
    pub track_break: bool,
}

#[derive(Clone, Debug, Default)]
pub struct Activity {
    pub samples: Vec<Sample>,
    pub total_ascent_m: f32,
    /// Local timezone offset from UTC in seconds (positive east of UTC).
    pub utc_offset_secs: i32,
    /// Virtual map id (`valley`, `fantasy`, `volcano`) selecting the WGS84 anchor.
    pub map_id: String,
    /// Activity sport derived from the trainer type (cycling or rowing).
    pub sport: Sport,
}

fn fit_time(unix: i64) -> u32 {
    (unix - FIT_EPOCH_OFFSET).max(0) as u32
}

const CRC_TABLE: [u16; 16] = [
    0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000,
    0x9C01, 0x8801, 0x4400,
];

pub fn crc16(data: &[u8]) -> u16 {
    let mut crc: u16 = 0;
    for &b in data {
        let mut tmp = CRC_TABLE[(crc & 0xF) as usize];
        crc = (crc >> 4) & 0x0FFF;
        crc = crc ^ tmp ^ CRC_TABLE[(b & 0xF) as usize];
        tmp = CRC_TABLE[(crc & 0xF) as usize];
        crc = (crc >> 4) & 0x0FFF;
        crc = crc ^ tmp ^ CRC_TABLE[((b >> 4) & 0xF) as usize];
    }
    crc
}

/// (field number, size in bytes, base type)
type FieldDef = (u8, u8, u8);

struct Writer {
    buf: Vec<u8>,
}

impl Writer {
    fn define(&mut self, local: u8, global: u16, fields: &[FieldDef]) {
        self.buf.push(0x40 | local);
        self.buf.push(0); // reserved
        self.buf.push(0); // little endian
        self.buf.extend_from_slice(&global.to_le_bytes());
        self.buf.push(fields.len() as u8);
        for &(num, size, bt) in fields {
            self.buf.extend_from_slice(&[num, size, bt]);
        }
    }

    fn data(&mut self, local: u8) -> &mut Vec<u8> {
        self.buf.push(local);
        &mut self.buf
    }
}

fn put_u8(b: &mut Vec<u8>, v: u8) {
    b.push(v);
}
fn put_u16(b: &mut Vec<u8>, v: u16) {
    b.extend_from_slice(&v.to_le_bytes());
}
fn put_i32(b: &mut Vec<u8>, v: i32) {
    b.extend_from_slice(&v.to_le_bytes());
}
fn put_u32(b: &mut Vec<u8>, v: u32) {
    b.extend_from_slice(&v.to_le_bytes());
}

fn altitude_raw(m: f32) -> u16 {
    ((m + 500.0) * 5.0).round().clamp(0.0, 65534.0) as u16
}

pub fn encode(activity: &Activity) -> Vec<u8> {
    let s = &activity.samples;
    let mut w = Writer { buf: Vec::new() };
    let start = s.first().map(|x| x.time).unwrap_or(FIT_EPOCH_OFFSET);
    let end = s.last().map(|x| x.time).unwrap_or(start);
    let elapsed_ms = ((end - start).max(0) * 1000) as u32;
    let distance = s.last().map(|x| x.distance_m).unwrap_or(0.0);
    let origin = map_origin(&activity.map_id);
    let sport_id = activity.sport.fit_id();

    // file_id
    w.define(0, MESG_FILE_ID, &[(0, 1, BT_ENUM), (1, 2, BT_UINT16), (2, 2, BT_UINT16), (3, 4, BT_UINT32Z), (4, 4, BT_UINT32)]);
    let b = w.data(0);
    put_u8(b, 4); // activity
    put_u16(b, 255); // manufacturer: development
    put_u16(b, 1);
    put_u32(b, 0x4748_0001);
    put_u32(b, fit_time(start));

    // sport: explicitly declare sport and sub_sport (virtual_activity)
    w.define(6, MESG_SPORT, &[(0, 1, BT_ENUM), (1, 1, BT_ENUM)]);
    let b = w.data(6);
    put_u8(b, sport_id);
    put_u8(b, SUB_SPORT_VIRTUAL);

    // event: timer start / stop
    w.define(1, MESG_EVENT, &[(253, 4, BT_UINT32), (0, 1, BT_ENUM), (1, 1, BT_ENUM)]);
    let b = w.data(1);
    put_u32(b, fit_time(start));
    put_u8(b, 0); // timer
    put_u8(b, 0); // start

    // records
    let mut rec_fields: Vec<FieldDef> =
        vec![(253, 4, BT_UINT32), (5, 4, BT_UINT32), (6, 2, BT_UINT16), (2, 2, BT_UINT16), (7, 2, BT_UINT16), (4, 1, BT_UINT8)];
    let has_hr = s.iter().any(|x| x.heart_rate > 0);
    if has_hr {
        rec_fields.push((3, 1, BT_UINT8));
    }
    let has_pos = s.iter().any(|x| x.world_pos.is_some());
    if has_pos {
        rec_fields.push((0, 4, BT_SINT32)); // position_lat
        rec_fields.push((1, 4, BT_SINT32)); // position_long
    }
    w.define(2, MESG_RECORD, &rec_fields);
    let mut paused_ms: u32 = 0;
    for (i, x) in s.iter().enumerate() {
        if i > 0 && x.track_break {
            let prev_t = s[i - 1].time;
            let b = w.data(1);
            put_u32(b, fit_time(prev_t));
            put_u8(b, 0); // timer
            put_u8(b, 4); // stop_all

            let b = w.data(1);
            put_u32(b, fit_time(x.time));
            put_u8(b, 0); // timer
            put_u8(b, 0); // start

            if x.time > prev_t {
                paused_ms = paused_ms.saturating_add(((x.time - prev_t) * 1000) as u32);
            }
        }
        let b = w.data(2);
        put_u32(b, fit_time(x.time));
        put_u32(b, (x.distance_m * 100.0).round().max(0.0) as u32);
        put_u16(b, (x.speed_mps * 1000.0).round().clamp(0.0, 65534.0) as u16);
        put_u16(b, altitude_raw(x.altitude_m));
        put_u16(b, x.power_w);
        put_u8(b, x.cadence_rpm);
        if has_hr {
            put_u8(b, if x.heart_rate == 0 { 0xFF } else { x.heart_rate });
        }
        if has_pos {
            if let Some((wx, wz)) = x.world_pos {
                let (lat, lon) = world_to_wgs84(origin, wx as f64, wz as f64);
                put_i32(b, deg_to_semicircles(lat));
                put_i32(b, deg_to_semicircles(lon));
            } else {
                put_i32(b, i32::MAX);
                put_i32(b, i32::MAX);
            }
        }
    }

    let b = w.data(1);
    put_u32(b, fit_time(end));
    put_u8(b, 0); // timer
    put_u8(b, 4); // stop_all

    let timer_ms = elapsed_ms.saturating_sub(paused_ms);

    // summary values
    let n = s.len().max(1) as f64;
    let avg_power = (s.iter().map(|x| x.power_w as f64).sum::<f64>() / n).round() as u16;
    let max_power = s.iter().map(|x| x.power_w).max().unwrap_or(0);
    let pedalling: Vec<&Sample> = s.iter().filter(|x| x.cadence_rpm > 0).collect();
    let avg_cad = if pedalling.is_empty() {
        0
    } else {
        (pedalling.iter().map(|x| x.cadence_rpm as f64).sum::<f64>() / pedalling.len() as f64).round() as u8
    };
    let hrs: Vec<u8> = s.iter().map(|x| x.heart_rate).filter(|&h| h > 0).collect();
    let avg_hr = if hrs.is_empty() { 0xFF } else { (hrs.iter().map(|&h| h as f64).sum::<f64>() / hrs.len() as f64).round() as u8 };
    let max_hr = hrs.iter().copied().max().unwrap_or(0xFF);
    let avg_speed = if timer_ms > 0 { distance / (timer_ms as f64 / 1000.0) } else { 0.0 };
    let max_speed = s.iter().map(|x| x.speed_mps).fold(0.0f32, f32::max);
    let ascent = activity.total_ascent_m.round().clamp(0.0, 65534.0) as u16;

    // lap and session share most fields
    let summary: Vec<FieldDef> = vec![
        (253, 4, BT_UINT32),
        (2, 4, BT_UINT32),
        (7, 4, BT_UINT32),
        (8, 4, BT_UINT32),
        (9, 4, BT_UINT32),
        (0, 1, BT_ENUM),
        (1, 1, BT_ENUM),
        (20, 2, BT_UINT16),
        (21, 2, BT_UINT16),
        (16, 1, BT_UINT8),
        (17, 1, BT_UINT8),
        (18, 1, BT_UINT8),
        (14, 2, BT_UINT16),
        (15, 2, BT_UINT16),
    ];
    let write_summary = |w: &mut Writer, local: u8, event: u8, extra: &dyn Fn(&mut Vec<u8>)| {
        let b = w.data(local);
        put_u32(b, fit_time(end));
        put_u32(b, fit_time(start));
        put_u32(b, elapsed_ms);
        put_u32(b, timer_ms);
        put_u32(b, (distance * 100.0).round() as u32);
        put_u8(b, event);
        put_u8(b, 1); // stop
        put_u16(b, avg_power);
        put_u16(b, max_power);
        put_u8(b, avg_hr);
        put_u8(b, max_hr);
        put_u8(b, avg_cad);
        put_u16(b, (avg_speed * 1000.0).round().min(65534.0) as u16);
        put_u16(b, (max_speed * 1000.0).round().min(65534.0) as u16);
        extra(b);
    };

    // Lap numbers its summary fields differently: avg_power 19, max_power 20, avg_hr 15,
    // max_hr 16, avg_cadence 17, avg_speed 13, max_speed 14, total_ascent 21, sport 25, sub_sport 39.
    let mut lap_fields = summary.clone();
    lap_fields[7].0 = 19;
    lap_fields[8].0 = 20;
    lap_fields[9].0 = 15;
    lap_fields[10].0 = 16;
    lap_fields[11].0 = 17;
    lap_fields[12].0 = 13;
    lap_fields[13].0 = 14;
    lap_fields.push((21, 2, BT_UINT16));
    lap_fields.push((25, 1, BT_ENUM)); // sport
    lap_fields.push((39, 1, BT_ENUM)); // sub_sport
    w.define(3, MESG_LAP, &lap_fields);
    write_summary(&mut w, 3, 9, &|b| {
        put_u16(b, ascent);
        put_u8(b, sport_id);
        put_u8(b, SUB_SPORT_VIRTUAL);
    });

    // session: avg_power 20, max_power 21, avg_hr 16, max_hr 17, avg_cadence 18,
    // avg_speed 14, max_speed 15, total_ascent 22, sport 5, sub_sport 6, first_lap_index 25, num_laps 26
    let mut ses_fields = summary;
    ses_fields.push((22, 2, BT_UINT16));
    ses_fields.push((5, 1, BT_ENUM));
    ses_fields.push((6, 1, BT_ENUM));
    ses_fields.push((25, 2, BT_UINT16));
    ses_fields.push((26, 2, BT_UINT16));
    w.define(4, MESG_SESSION, &ses_fields);
    write_summary(&mut w, 4, 8, &|b| {
        put_u16(b, ascent);
        put_u8(b, sport_id);
        put_u8(b, SUB_SPORT_VIRTUAL);
        put_u16(b, 0);
        put_u16(b, 1);
    });

    // activity
    w.define(
        5,
        MESG_ACTIVITY,
        &[
            (253, 4, BT_UINT32),
            (0, 4, BT_UINT32),
            (1, 2, BT_UINT16),
            (2, 1, BT_ENUM),
            (3, 1, BT_ENUM),
            (4, 1, BT_ENUM),
            (5, 4, BT_UINT32), // local_timestamp
        ],
    );
    let b = w.data(5);
    put_u32(b, fit_time(end));
    put_u32(b, timer_ms);
    put_u16(b, 1);
    put_u8(b, 0); // manual
    put_u8(b, 26); // activity
    put_u8(b, 1); // stop
    put_u32(b, fit_time(end + activity.utc_offset_secs as i64));

    // header + data + crc
    let data = w.buf;
    let mut out = Vec::with_capacity(data.len() + 16);
    out.push(14);
    out.push(0x20); // protocol 2.0
    out.extend_from_slice(&2132u16.to_le_bytes());
    out.extend_from_slice(&(data.len() as u32).to_le_bytes());
    out.extend_from_slice(b".FIT");
    let hcrc = crc16(&out);
    out.extend_from_slice(&hcrc.to_le_bytes());
    out.extend_from_slice(&data);
    let crc = crc16(&out);
    out.extend_from_slice(&crc.to_le_bytes());
    out
}

pub fn write_file(path: &std::path::Path, activity: &Activity) -> std::io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut f = std::fs::File::create(path)?;
    f.write_all(&encode(activity))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_ride() -> Activity {
        let t0 = 1_797_000_000; // 2026-12
        let mut samples = Vec::new();
        let mut d = 0.0;
        for i in 0..1800 {
            let speed = 9.0 + (i as f32 * 0.01).sin();
            d += speed as f64;
            let angle = i as f32 * 0.004;
            samples.push(Sample {
                time: t0 + i,
                distance_m: d,
                speed_mps: speed,
                altitude_m: 20.0 + (i as f32 * 0.005).sin() * 15.0,
                power_w: 180 + (i % 40) as u16,
                cadence_rpm: 88,
                heart_rate: 130 + (i / 60) as u8,
                world_pos: Some((angle.cos() * 1200.0, angle.sin() * 1200.0)),
                track_break: false,
            });
        }
        Activity {
            samples,
            total_ascent_m: 120.0,
            utc_offset_secs: 3600,
            map_id: "valley".into(),
            sport: Sport::Cycling,
        }
    }

    #[test]
    fn crc_of_header_example() {
        // CRC of an empty slice is 0, and appending the CRC yields 0 again.
        let data = b"\x0e\x20\x54\x08\x00\x00\x00\x00.FIT";
        let c = crc16(data);
        let mut with = data.to_vec();
        with.extend_from_slice(&c.to_le_bytes());
        assert_eq!(crc16(&with), 0);
    }

    #[test]
    fn decodes_with_fitparser() {
        let bytes = encode(&sample_ride());
        let records = fitparser::from_bytes(&bytes).expect("valid FIT");
        let kinds: Vec<String> = records.iter().map(|r| r.kind().to_string()).collect();
        assert_eq!(kinds.iter().filter(|k| *k == "record").count(), 1800);
        assert!(kinds.contains(&"sport".to_string()));
        assert!(kinds.contains(&"session".to_string()));
        assert!(kinds.contains(&"lap".to_string()));
        assert!(kinds.contains(&"activity".to_string()));
        let field_str = |rec: &fitparser::FitDataRecord, name: &str| {
            rec.fields().iter().find(|f| f.name() == name).map(|f| f.value().to_string())
        };
        let sport_msg = records.iter().find(|r| r.kind().to_string() == "sport").unwrap();
        assert_eq!(field_str(sport_msg, "sport").as_deref(), Some("cycling"));
        assert_eq!(field_str(sport_msg, "sub_sport").as_deref(), Some("virtual_activity"));
        let lap = records.iter().find(|r| r.kind().to_string() == "lap").unwrap();
        assert_eq!(field_str(lap, "sport").as_deref(), Some("cycling"));
        assert_eq!(field_str(lap, "sub_sport").as_deref(), Some("virtual_activity"));
        let session = records.iter().find(|r| r.kind().to_string() == "session").unwrap();
        assert_eq!(field_str(session, "sport").as_deref(), Some("cycling"));
        assert_eq!(field_str(session, "sub_sport").as_deref(), Some("virtual_activity"));
        assert_eq!(field_str(session, "num_laps").as_deref(), Some("1"));
        let first_rec = records.iter().find(|r| r.kind().to_string() == "record").unwrap();
        let lat_sc = match first_rec.fields().iter().find(|f| f.name() == "position_lat").unwrap().value() {
            fitparser::Value::SInt32(v) => *v,
            other => panic!("unexpected position_lat: {other:?}"),
        };
        let lon_sc = match first_rec.fields().iter().find(|f| f.name() == "position_long").unwrap().value() {
            fitparser::Value::SInt32(v) => *v,
            other => panic!("unexpected position_long: {other:?}"),
        };
        let (exp_lat, exp_lon) = world_to_wgs84(map_origin("valley"), 1200.0, 0.0);
        assert_eq!(lat_sc, deg_to_semicircles(exp_lat));
        assert_eq!(lon_sc, deg_to_semicircles(exp_lon));
        let alt = first_rec
            .fields()
            .iter()
            .find(|f| f.name() == "altitude" || f.name() == "enhanced_altitude")
            .expect("record altitude");
        match alt.value() {
            fitparser::Value::Float64(v) => assert!((*v - 20.0).abs() < 0.5, "unexpected altitude: {v}"),
            other => panic!("unexpected altitude value: {other:?}"),
        }
        let activity = records.iter().find(|r| r.kind().to_string() == "activity").unwrap();
        let local_ts = activity
            .fields()
            .iter()
            .find(|f| f.name() == "local_timestamp")
            .expect("activity.local_timestamp");
        let ts_secs = |v: &fitparser::Value| match v {
            fitparser::Value::Timestamp(dt) => dt.timestamp(),
            fitparser::Value::UInt32(u) => *u as i64 + FIT_EPOCH_OFFSET,
            other => panic!("unexpected timestamp value: {other:?}"),
        };
        let mut ride_plus2 = sample_ride();
        ride_plus2.utc_offset_secs = 7200;
        let records_plus2 = fitparser::from_bytes(&encode(&ride_plus2)).expect("valid FIT");
        let act_plus2 = records_plus2.iter().find(|r| r.kind().to_string() == "activity").unwrap();
        let local_ts_plus2 = act_plus2
            .fields()
            .iter()
            .find(|f| f.name() == "local_timestamp")
            .expect("activity.local_timestamp");
        assert_eq!(ts_secs(local_ts_plus2.value()) - ts_secs(local_ts.value()), 3600);
    }

    #[test]
    fn maps_have_distinct_safe_ocean_anchors() {
        let maps = ["valley", "fantasy", "volcano"];
        let origins: Vec<GeoOrigin> = maps.iter().map(|m| map_origin(m)).collect();
        for (i, a) in origins.iter().enumerate() {
            assert!(a.lat_deg.abs() >= 5.0 && a.lat_deg.abs() <= 30.0, "low-latitude anchor for {}", maps[i]);
            assert!(a.lon_deg.abs() <= 165.0, "far from antimeridian for {}", maps[i]);
            assert!(a.lat_deg.hypot(a.lon_deg) >= 10.0, "far from (0, 0) for {}", maps[i]);
            for (j, b) in origins.iter().enumerate().skip(i + 1) {
                let d_deg = (a.lat_deg - b.lat_deg).hypot(a.lon_deg - b.lon_deg);
                assert!(d_deg > 10.0, "{} and {} anchors must be far apart", maps[i], maps[j]);
            }
            // Full 4096 m x 4096 m map stays well within a 50 km radius of its anchor.
            for (wx, wz) in [(-2048.0, -2048.0), (2048.0, -2048.0), (-2048.0, 2048.0), (2048.0, 2048.0)] {
                let (lat, lon) = world_to_wgs84(*a, wx, wz);
                let dy_m = (lat - a.lat_deg) * METERS_PER_DEG_LAT;
                let dx_m = (lon - a.lon_deg) * METERS_PER_DEG_LAT * a.lat_deg.to_radians().cos();
                assert!(dx_m.hypot(dy_m) < 50_000.0);
                assert!(lat > -85.0 && lat < 85.0 && lon > -179.0 && lon < 179.0);
            }
        }
        assert_eq!(map_origin("unknown"), map_origin("valley"));
    }

    #[test]
    fn projection_orientation_and_semicircle_precision() {
        let origin = map_origin("fantasy");
        let (lat_n, lon_n) = world_to_wgs84(origin, 0.0, -1000.0); // -z is North
        assert!(lat_n > origin.lat_deg);
        assert!((lon_n - origin.lon_deg).abs() < 1e-12);
        let (lat_e, lon_e) = world_to_wgs84(origin, 1000.0, 0.0); // +x is East
        assert!((lat_e - origin.lat_deg).abs() < 1e-12);
        assert!(lon_e > origin.lon_deg);

        // Round-trip precision through FIT semicircles is well under 0.1 m.
        let sc = deg_to_semicircles(lat_n);
        let back_deg = sc as f64 / SEMICIRCLES_PER_DEG;
        assert!((back_deg - lat_n).abs() * METERS_PER_DEG_LAT < 0.1);
    }

    #[test]
    fn rower_exports_rowing_sport_and_virtual_sub_sport() {
        let mut ride = sample_ride();
        ride.map_id = "volcano".into();
        ride.sport = Sport::Rowing;
        let records = fitparser::from_bytes(&encode(&ride)).expect("valid rowing FIT");
        let field_str = |rec: &fitparser::FitDataRecord, name: &str| {
            rec.fields().iter().find(|f| f.name() == name).map(|f| f.value().to_string())
        };
        let sport_msg = records.iter().find(|r| r.kind().to_string() == "sport").unwrap();
        assert_eq!(field_str(sport_msg, "sport").as_deref(), Some("rowing"));
        assert_eq!(field_str(sport_msg, "sub_sport").as_deref(), Some("virtual_activity"));
        let session = records.iter().find(|r| r.kind().to_string() == "session").unwrap();
        assert_eq!(field_str(session, "sport").as_deref(), Some("rowing"));
        assert_eq!(field_str(session, "sub_sport").as_deref(), Some("virtual_activity"));
        let lap = records.iter().find(|r| r.kind().to_string() == "lap").unwrap();
        assert_eq!(field_str(lap, "sport").as_deref(), Some("rowing"));
        assert_eq!(field_str(lap, "sub_sport").as_deref(), Some("virtual_activity"));

        let first_rec = records.iter().find(|r| r.kind().to_string() == "record").unwrap();
        let lon_sc = match first_rec.fields().iter().find(|f| f.name() == "position_long").unwrap().value() {
            fitparser::Value::SInt32(v) => *v,
            other => panic!("unexpected position_long: {other:?}"),
        };
        let (_, exp_lon) = world_to_wgs84(map_origin("volcano"), 1200.0, 0.0);
        assert_eq!(lon_sc, deg_to_semicircles(exp_lon));
    }

    #[test]
    fn encodes_cleanly_without_world_positions() {
        let mut ride = sample_ride();
        ride.samples.truncate(5);
        for s in &mut ride.samples {
            s.world_pos = None;
        }
        let records = fitparser::from_bytes(&encode(&ride)).expect("valid FIT without positions");
        let first_rec = records.iter().find(|r| r.kind().to_string() == "record").unwrap();
        assert!(first_rec.fields().iter().all(|f| f.name() != "position_lat" && f.name() != "position_long"));
        assert!(first_rec.fields().iter().any(|f| f.name() == "altitude" || f.name() == "enhanced_altitude"));
    }

    #[test]
    fn a_break_is_not_riding_time() {
        let mut ride = sample_ride();
        ride.samples.truncate(100);
        // Ridden on two hours after a crash.
        ride.samples[50].track_break = true;
        for x in &mut ride.samples[50..] {
            x.time += 7200;
        }
        let records = fitparser::from_bytes(&encode(&ride)).expect("valid FIT");
        for kind in ["lap", "session", "activity"] {
            let rec = records.iter().find(|r| r.kind().to_string() == kind).unwrap();
            let time = rec.fields().iter().find(|f| f.name() == "total_timer_time").unwrap().value();
            assert_eq!(*time, fitparser::Value::Float64(98.0), "{kind}");
        }
    }

    #[test]
    fn route_jump_emits_timer_stop_and_start_events() {
        let mut ride = sample_ride();
        ride.samples.truncate(10);
        // Simulate a mid-ride teleport to another part of the map at sample 5.
        ride.samples[5].track_break = true;
        ride.samples[5].world_pos = Some((-900.0, 900.0));
        // A break flagged on sample 0 must not emit a redundant stop/start before any data.
        ride.samples[0].track_break = true;

        let records = fitparser::from_bytes(&encode(&ride)).expect("valid FIT with track break");
        let events: Vec<(String, String)> = records
            .iter()
            .filter(|r| r.kind().to_string() == "event")
            .map(|r| {
                let ev = r.fields().iter().find(|f| f.name() == "event").unwrap().value().to_string();
                let ty = r.fields().iter().find(|f| f.name() == "event_type").unwrap().value().to_string();
                (ev, ty)
            })
            .collect();
        assert_eq!(
            events,
            vec![
                ("timer".to_string(), "start".to_string()),
                ("timer".to_string(), "stop_all".to_string()),
                ("timer".to_string(), "start".to_string()),
                ("timer".to_string(), "stop_all".to_string()),
            ]
        );
        // Verify the stop/start pair actually sits between records 4 and 5 in stream order.
        let seq: Vec<String> = records
            .iter()
            .filter(|r| matches!(r.kind().to_string().as_str(), "event" | "record"))
            .map(|r| r.kind().to_string())
            .collect();
        assert_eq!(seq[0], "event");
        assert!(seq[1..=5].iter().all(|k| k == "record"));
        assert_eq!(seq[6], "event");
        assert_eq!(seq[7], "event");
        assert!(seq[8..=12].iter().all(|k| k == "record"));
        assert_eq!(seq[13], "event");
    }
}
