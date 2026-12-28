// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Cross-platform window and monitor capture pipeline for the in-ride
//! screenshare viewer, plus an animated test-pattern generator for demos and
//! headless tests.
//!
//! Captured frames stay strictly in memory (never written to disk or sent over
//! the network). Real OS capture is gated behind the `screen-capture` cargo
//! feature (enabled by default; disable with `--no-default-features` if system
//! PipeWire/XCB headers are unavailable).

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

#[derive(Clone, Debug)]
pub struct SourceInfo {
    pub id: String,
    pub kind: &'static str, // "window" or "display"
    pub title: String,
    pub app: String,
}

#[derive(Clone, Debug)]
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// Single-slot latest-frame mailbox: producers overwrite unread older frames so
/// latency stays bounded to a single frame.
#[derive(Default)]
pub struct LatestFrameSlot {
    inner: Mutex<Option<Frame>>,
}

impl LatestFrameSlot {
    pub fn new() -> Self {
        Self { inner: Mutex::new(None) }
    }

    pub fn push(&self, frame: Frame) {
        if let Ok(mut guard) = self.inner.lock() {
            *guard = Some(frame);
        }
    }

    pub fn has_frame(&self) -> bool {
        self.inner.lock().map(|g| g.is_some()).unwrap_or(false)
    }

    pub fn take(&self) -> Option<Frame> {
        self.inner.lock().ok().and_then(|mut g| g.take())
    }

    pub fn clear(&self) {
        if let Ok(mut g) = self.inner.lock() {
            *g = None;
        }
    }
}

/// Simple capture rate pacer (clamped to 5..=30 fps).
pub struct FramePacer {
    interval: Duration,
    last: Option<Instant>,
}

impl FramePacer {
    pub fn new(fps: u32) -> Self {
        let clamped = fps.clamp(5, 30);
        Self {
            interval: Duration::from_secs_f64(1.0 / clamped as f64),
            last: None,
        }
    }

    #[cfg(test)]
    pub fn interval(&self) -> Duration {
        self.interval
    }

    pub fn wait_next(&mut self, stop: &AtomicBool) {
        if let Some(prev) = self.last {
            let elapsed = prev.elapsed();
            if elapsed < self.interval {
                let mut rem = self.interval - elapsed;
                let step = Duration::from_millis(15);
                while rem > Duration::ZERO && !stop.load(Ordering::Relaxed) {
                    let s = rem.min(step);
                    thread::sleep(s);
                    rem = rem.saturating_sub(s);
                }
            }
        }
        self.last = Some(Instant::now());
    }
}

/// Converts packed BGRA8 bytes to RGBA8 in place / new buffer.
#[allow(dead_code)]
pub fn bgra_to_rgba(bgra: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(bgra.len());
    for px in bgra.chunks_exact(4) {
        out.push(px[2]);
        out.push(px[1]);
        out.push(px[0]);
        out.push(px[3]);
    }
    out
}

/// Downscales an RGBA8 image to at most `max_width` pixels wide using an
/// area/box average while preserving aspect ratio. Returns the original data
/// cloned when already within `max_width`.
#[allow(dead_code)]
pub fn downscale_rgba(src: &[u8], src_w: u32, src_h: u32, max_w: u32) -> (u32, u32, Vec<u8>) {
    if src_w == 0 || src_h == 0 || max_w == 0 || src.len() < (src_w as usize * src_h as usize * 4) {
        return (0, 0, Vec::new());
    }
    if src_w <= max_w {
        return (src_w, src_h, src[..(src_w as usize * src_h as usize * 4)].to_vec());
    }
    let dst_w = max_w.max(2);
    let dst_h = ((src_h as u64 * dst_w as u64) / src_w as u64).max(2) as u32;
    let mut dst = vec![0u8; dst_w as usize * dst_h as usize * 4];
    let sw = src_w as usize;
    let sh = src_h as usize;
    let dw = dst_w as usize;
    let dh = dst_h as usize;

    for y in 0..dh {
        let y0 = y * sh / dh;
        let y1 = ((y + 1) * sh / dh).max(y0 + 1).min(sh);
        for x in 0..dw {
            let x0 = x * sw / dw;
            let x1 = ((x + 1) * sw / dw).max(x0 + 1).min(sw);
            let mut r: u32 = 0;
            let mut g: u32 = 0;
            let mut b: u32 = 0;
            let mut a: u32 = 0;
            let mut n: u32 = 0;
            for sy in y0..y1 {
                let row = sy * sw;
                for sx in x0..x1 {
                    let i = (row + sx) * 4;
                    r += src[i] as u32;
                    g += src[i + 1] as u32;
                    b += src[i + 2] as u32;
                    a += src[i + 3] as u32;
                    n += 1;
                }
            }
            let o = (y * dw + x) * 4;
            dst[o] = (r / n) as u8;
            dst[o + 1] = (g / n) as u8;
            dst[o + 2] = (b / n) as u8;
            dst[o + 3] = (a / n) as u8;
        }
    }
    (dst_w, dst_h, dst)
}

/// Generates an animated mock presentation slide (RGBA8) used for demo mode,
/// screenshots (`--screenshare_demo=1`), and automated tests.
pub fn generate_test_pattern(width: u32, height: u32, tick: u32) -> Vec<u8> {
    let w = width.max(32) as usize;
    let h = height.max(32) as usize;
    let mut buf = vec![0u8; w * h * 4];

    let mut fill_rect = |x0: usize, y0: usize, x1: usize, y1: usize, col: [u8; 4]| {
        let xa = x0.min(w);
        let xb = x1.min(w);
        let ya = y0.min(h);
        let yb = y1.min(h);
        for y in ya..yb {
            let row = y * w;
            for x in xa..xb {
                let i = (row + x) * 4;
                buf[i..i + 4].copy_from_slice(&col);
            }
        }
    };

    // Deep slate slide backdrop.
    fill_rect(0, 0, w, h, [18, 22, 34, 255]);
    // Top Teams-indigo presentation header bar.
    let hdr_h = (h / 9).max(16);
    fill_rect(0, 0, w, hdr_h, [54, 59, 134, 255]);
    fill_rect(0, hdr_h.saturating_sub(2), w, hdr_h, [118, 126, 245, 255]);

    // Left-side slide outline blocks (simulated slide bullet points).
    let pad_x = w / 16;
    let col_w = w * 38 / 100;
    let mut y = hdr_h + h / 12;
    fill_rect(pad_x, y, pad_x + col_w * 3 / 4, y + (h / 24).max(6), [235, 240, 252, 255]);
    y += h / 10;
    for k in 0..4usize {
        let bw = col_w * (75 + ((k * 13) % 25)) / 100;
        let bh = (h / 38).max(4);
        fill_rect(pad_x, y, pad_x + (h / 40).max(4), y + bh, [118, 126, 245, 255]);
        fill_rect(pad_x + (h / 20).max(8), y, pad_x + bw, y + bh, [164, 174, 198, 255]);
        y += h / 13;
    }

    // Right-side architecture diagram / live metrics chart card.
    let cx0 = w * 50 / 100;
    let cy0 = hdr_h + h / 12;
    let cx1 = w - pad_x;
    let cy1 = h - h / 8;
    fill_rect(cx0, cy0, cx1, cy1, [26, 32, 48, 255]);

    let bars = 6usize;
    let inner_w = cx1.saturating_sub(cx0 + 24);
    let inner_h = cy1.saturating_sub(cy0 + 28);
    let slot = (inner_w / bars).max(6);
    let bar_w = (slot * 65 / 100).max(4);
    let palette: [[u8; 4]; 6] = [
        [70, 172, 240, 255],
        [98, 132, 245, 255],
        [62, 199, 118, 255],
        [242, 184, 72, 255],
        [235, 112, 82, 255],
        [156, 120, 245, 255],
    ];
    for b in 0..bars {
        let wave = ((tick as f32 * 0.25 + b as f32 * 0.9).sin() * 0.14 + 0.45 + b as f32 * 0.08).clamp(0.18, 0.92);
        let bh = (inner_h as f32 * wave) as usize;
        let bx0 = cx0 + 14 + b * slot;
        let by0 = cy1.saturating_sub(14 + bh);
        fill_rect(bx0, by0, bx0 + bar_w, cy1.saturating_sub(14), palette[b]);
    }

    // Animated presenter laser pointer sweeping across the diagram.
    let phase = (tick as f32 * 0.12).sin() * 0.5 + 0.5;
    let px = cx0 + 18 + ((inner_w.saturating_sub(20)) as f32 * phase) as usize;
    let py = cy0 + 20 + ((inner_h / 3) as f32 * ((tick as f32 * 0.19).cos() * 0.5 + 0.5)) as usize;
    let pr = (h / 72).max(3);
    fill_rect(px.saturating_sub(pr), py.saturating_sub(pr), px + pr, py + pr, [255, 86, 86, 255]);

    // Bottom slide progress bar.
    let prog_y0 = h.saturating_sub((h / 24).max(8));
    fill_rect(pad_x, prog_y0, w - pad_x, prog_y0 + 4, [44, 52, 74, 255]);
    let prog_w = ((w - 2 * pad_x) as f32 * ((tick % 120) as f32 / 120.0)) as usize;
    fill_rect(pad_x, prog_y0, pad_x + prog_w.max(12), prog_y0 + 4, [242, 184, 72, 255]);

    buf
}

pub fn is_os_capture_available() -> bool {
    cfg!(feature = "screen-capture")
}

#[cfg(feature = "screen-capture")]
pub fn list_os_sources() -> Vec<SourceInfo> {
    let mut out = Vec::new();
    if let Ok(windows) = xcap::Window::all() {
        for win in windows {
            let minimized = win.is_minimized().unwrap_or(false);
            let w = win.width().unwrap_or(0);
            let h = win.height().unwrap_or(0);
            if minimized || w < 120 || h < 80 {
                continue;
            }
            let title = win.title().unwrap_or_default();
            let app = win.app_name().unwrap_or_default();
            if title.trim().is_empty() && app.trim().is_empty() {
                continue;
            }
            if let Ok(id) = win.id() {
                out.push(SourceInfo {
                    id: format!("window:{id}"),
                    kind: "window",
                    title: if title.trim().is_empty() { app.clone() } else { title },
                    app,
                });
            }
        }
    }
    if let Ok(monitors) = xcap::Monitor::all() {
        for (idx, mon) in monitors.into_iter().enumerate() {
            let name = mon.name().unwrap_or_else(|_| format!("Display {}", idx + 1));
            let id = mon.id().unwrap_or(idx as u32);
            let w = mon.width().unwrap_or(0);
            let h = mon.height().unwrap_or(0);
            out.push(SourceInfo {
                id: format!("display:{id}"),
                kind: "display",
                title: if w > 0 && h > 0 { format!("{name} ({w}x{h})") } else { name },
                app: "Display".into(),
            });
        }
    }
    out
}

#[cfg(not(feature = "screen-capture"))]
pub fn list_os_sources() -> Vec<SourceInfo> {
    Vec::new()
}

/// Manages a single background capture session (either OS capture or test pattern).
pub struct CaptureSession {
    slot: Arc<LatestFrameSlot>,
    status: Arc<Mutex<String>>,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<()>>,
    pub title: String,
}

impl Default for CaptureSession {
    fn default() -> Self {
        Self::new()
    }
}

impl CaptureSession {
    pub fn new() -> Self {
        Self {
            slot: Arc::new(LatestFrameSlot::new()),
            status: Arc::new(Mutex::new("idle".into())),
            stop: Arc::new(AtomicBool::new(false)),
            worker: None,
            title: String::new(),
        }
    }

    pub fn status(&self) -> String {
        self.status.lock().map(|s| s.clone()).unwrap_or_else(|_| "idle".into())
    }

    pub fn poll_frame(&self) -> bool {
        self.slot.has_frame()
    }

    pub fn take_frame(&self) -> Option<Frame> {
        self.slot.take()
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(h) = self.worker.take() {
            let _ = h.join();
        }
        self.slot.clear();
        if let Ok(mut st) = self.status.lock() {
            *st = "idle".into();
        }
        self.title.clear();
    }

    pub fn start_test_pattern(&mut self, width: u32, height: u32, fps: u32) -> bool {
        self.stop();
        let w = width.clamp(160, 1920);
        let h = height.clamp(90, 1080);
        self.title = "Demo Screenshare (Architecture Review)".into();
        let stop = Arc::new(AtomicBool::new(false));
        self.stop = Arc::clone(&stop);
        let slot = Arc::clone(&self.slot);
        let status = Arc::clone(&self.status);
        if let Ok(mut st) = status.lock() {
            *st = "streaming".into();
        }
        // Push an initial frame synchronously so headless tests and screenshots
        // immediately have a valid image on frame 1.
        slot.push(Frame { width: w, height: h, rgba: generate_test_pattern(w, h, 0) });

        let handle = thread::Builder::new().name("gh-capture-demo".into()).spawn(move || {
            let mut pacer = FramePacer::new(fps);
            let mut tick: u32 = 1;
            while !stop.load(Ordering::Relaxed) {
                pacer.wait_next(&stop);
                if stop.load(Ordering::Relaxed) {
                    break;
                }
                slot.push(Frame { width: w, height: h, rgba: generate_test_pattern(w, h, tick) });
                tick = tick.wrapping_add(1);
            }
        });
        match handle {
            Ok(h) => {
                self.worker = Some(h);
                true
            }
            Err(_) => false,
        }
    }

    #[cfg(feature = "screen-capture")]
    pub fn start_os(&mut self, source_id: String, max_width: u32, fps: u32) -> bool {
        self.stop();
        let max_w = max_width.clamp(320, 1920);
        let stop = Arc::new(AtomicBool::new(false));
        self.stop = Arc::clone(&stop);
        let slot = Arc::clone(&self.slot);
        let status = Arc::clone(&self.status);
        if let Ok(mut st) = status.lock() {
            *st = "connecting".into();
        }
        self.title = source_id.clone();

        let handle = thread::Builder::new().name("gh-capture-os".into()).spawn(move || {
            let mut pacer = FramePacer::new(fps);
            let mut failures = 0u32;
            while !stop.load(Ordering::Relaxed) {
                pacer.wait_next(&stop);
                if stop.load(Ordering::Relaxed) {
                    break;
                }
                let captured = capture_once(&source_id);
                match captured {
                    Ok((w, h, rgba)) => {
                        failures = 0;
                        let (dw, dh, scaled) = downscale_rgba(&rgba, w, h, max_w);
                        if dw > 0 && dh > 0 {
                            slot.push(Frame { width: dw, height: dh, rgba: scaled });
                            if let Ok(mut st) = status.lock() {
                                *st = "streaming".into();
                            }
                        }
                    }
                    Err(msg) => {
                        failures += 1;
                        if let Ok(mut st) = status.lock() {
                            *st = format!("waiting: {msg}");
                        }
                        if failures > 15 {
                            thread::sleep(Duration::from_millis(500));
                        }
                    }
                }
            }
        });
        match handle {
            Ok(h) => {
                self.worker = Some(h);
                true
            }
            Err(_) => false,
        }
    }

    #[cfg(not(feature = "screen-capture"))]
    pub fn start_os(&mut self, _source_id: String, _max_width: u32, _fps: u32) -> bool {
        if let Ok(mut st) = self.status.lock() {
            *st = "unavailable".into();
        }
        false
    }
}

impl Drop for CaptureSession {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(feature = "screen-capture")]
fn capture_once(source_id: &str) -> Result<(u32, u32, Vec<u8>), String> {
    if let Some(id_s) = source_id.strip_prefix("window:") {
        let want: u32 = id_s.parse().map_err(|_| "invalid window id".to_string())?;
        let wins = xcap::Window::all().map_err(|e| e.to_string())?;
        let win = wins
            .into_iter()
            .find(|w| w.id().ok() == Some(want))
            .ok_or_else(|| "window closed".to_string())?;
        let img = win.capture_image().map_err(|e| e.to_string())?;
        return Ok((img.width(), img.height(), img.into_raw()));
    }
    if let Some(id_s) = source_id.strip_prefix("display:") {
        let want: u32 = id_s.parse().map_err(|_| "invalid display id".to_string())?;
        let mons = xcap::Monitor::all().map_err(|e| e.to_string())?;
        let mon = mons
            .into_iter()
            .enumerate()
            .find(|(idx, m)| m.id().unwrap_or(*idx as u32) == want)
            .map(|(_, m)| m)
            .ok_or_else(|| "display not found".to_string())?;
        let img = mon.capture_image().map_err(|e| e.to_string())?;
        return Ok((img.width(), img.height(), img.into_raw()));
    }
    // Fallback: match window title substring (e.g. "teams" auto-attach).
    let needle = source_id.to_lowercase();
    let wins = xcap::Window::all().map_err(|e| e.to_string())?;
    let win = wins
        .into_iter()
        .find(|w| {
            !w.is_minimized().unwrap_or(false)
                && (w.title().unwrap_or_default().to_lowercase().contains(&needle)
                    || w.app_name().unwrap_or_default().to_lowercase().contains(&needle))
        })
        .ok_or_else(|| "window not found".to_string())?;
    let img = win.capture_image().map_err(|e| e.to_string())?;
    Ok((img.width(), img.height(), img.into_raw()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bgra_to_rgba_swaps_red_and_blue() {
        let bgra = [10u8, 20, 30, 255, 0, 128, 255, 200];
        let rgba = bgra_to_rgba(&bgra);
        assert_eq!(rgba, vec![30, 20, 10, 255, 255, 128, 0, 200]);
    }

    #[test]
    fn downscale_preserves_aspect_and_averages_box() {
        // 4x2 image: left 2x2 is red (200,0,0,255), right 2x2 is blue (0,0,200,255).
        let mut src = vec![0u8; 4 * 2 * 4];
        for y in 0..2 {
            for x in 0..4 {
                let i = (y * 4 + x) * 4;
                if x < 2 {
                    src[i..i + 4].copy_from_slice(&[200, 0, 0, 255]);
                } else {
                    src[i..i + 4].copy_from_slice(&[0, 0, 200, 255]);
                }
            }
        }
        let (dw, dh, dst) = downscale_rgba(&src, 4, 2, 2);
        assert_eq!((dw, dh), (2, 2)); // clamped min height 2
        assert_eq!(&dst[0..4], &[200, 0, 0, 255]);
        assert_eq!(&dst[4..8], &[0, 0, 200, 255]);

        // Already within max_w returns unchanged dimensions.
        let (nw, nh, same) = downscale_rgba(&src, 4, 2, 8);
        assert_eq!((nw, nh), (4, 2));
        assert_eq!(same, src);
    }

    #[test]
    fn latest_frame_slot_drops_older_frames() {
        let slot = LatestFrameSlot::new();
        assert!(!slot.has_frame());
        slot.push(Frame { width: 2, height: 2, rgba: vec![1; 16] });
        slot.push(Frame { width: 4, height: 2, rgba: vec![9; 32] });
        assert!(slot.has_frame());
        let got = slot.take().expect("should have newest frame");
        assert_eq!(got.width, 4);
        assert_eq!(got.rgba[0], 9);
        assert!(!slot.has_frame());
    }

    #[test]
    fn frame_pacer_clamps_fps_bounds() {
        let low = FramePacer::new(1);
        assert_eq!(low.interval(), Duration::from_secs_f64(1.0 / 5.0));
        let high = FramePacer::new(120);
        assert_eq!(high.interval(), Duration::from_secs_f64(1.0 / 30.0));
    }

    #[test]
    fn test_pattern_is_valid_rgba_and_animates() {
        let a = generate_test_pattern(320, 180, 0);
        let b = generate_test_pattern(320, 180, 15);
        assert_eq!(a.len(), 320 * 180 * 4);
        assert_ne!(a, b);
    }
}
