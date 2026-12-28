// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Plausibility checks on what a rider reports. Speed comes from power in the
//! client (game/scripts/ride/ride_physics.gd); the server runs the same model
//! with generous allowances (best-case drag, full draft) and flags riders whose
//! speed, progress or power cannot be real. Flagged riders are marked
//! "unverified" for everyone and logged; they can keep riding.

use crate::protocol::{FLAG_PAUSED, FLAG_WAITING, RiderState};
use crate::world::RouteGeo;

const G: f32 = 9.81;
const RHO: f32 = 1.225;
const DRIVETRAIN_EFF: f32 = 0.976;
const MAX_DRIVE_FORCE: f32 = 900.0;
const BIKE_MASS: f32 = 9.0;
const CRR: f32 = 0.004;
const CDA: f32 = 0.32;
/// Best draft the client model allows (40 % less drag), with margin.
const BEST_DRAFT: f32 = 0.55;

/// Steady-state speed the client model reaches (used by tests on both sides).
pub fn steady_speed(power: f32, grade_percent: f32, mass: f32, draft: f32) -> f32 {
    let mut v = 5.0;
    for _ in 0..20_000 {
        v = step(v, power, grade_percent, mass, draft, 0.05);
    }
    v
}

/// One step of the client's model (ride_physics.gd `step`).
pub fn step(v: f32, power: f32, grade_percent: f32, mass: f32, draft: f32, dt: f32) -> f32 {
    let m = mass + BIKE_MASS;
    let theta = (grade_percent / 100.0).atan();
    let f_grav = m * G * theta.sin();
    let f_roll = if v > 0.05 { m * G * CRR * theta.cos() } else { 0.0 };
    let f_aero = 0.5 * RHO * CDA * draft * v * v;
    let f_drive = if power > 0.0 { (power * DRIVETRAIN_EFF / v.max(0.6)).min(MAX_DRIVE_FORCE) } else { 0.0 };
    let accel = (f_drive - f_grav - f_roll - f_aero) / (m + 1.4);
    (v + accel * dt).max(0.0)
}

/// Power a person can hold, W/kg, by averaging window (generous upper limits).
const POWER_LIMITS: [(usize, f32); 4] = [(5, 25.0), (60, 12.0), (300, 8.0), (1200, 6.8)];

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Issue {
    TooFast,
    Teleport,
    Power,
}

pub struct Validator {
    mass: f32,
    /// Upper bound of the rider's speed from their power.
    v_max: f32,
    last: Option<(f64, RiderState)>,
    /// 1 Hz power history (W) for the rolling averages.
    power_1hz: Vec<f32>,
    power_acc: (f32, f32),
    /// Suspicion score: rises on every issue, decays over time.
    score: f32,
    pub flagged: bool,
}

impl Validator {
    pub fn new(weight_kg: f32) -> Validator {
        Validator {
            mass: weight_kg.clamp(30.0, 200.0),
            v_max: 0.0,
            last: None,
            power_1hz: Vec::with_capacity(1300),
            power_acc: (0.0, 0.0),
            score: 0.0,
            flagged: false,
        }
    }

    /// Checks one state received at `t` seconds (server clock). Returns an
    /// issue if this sample was implausible; `flagged` turns true once the
    /// issues persist.
    pub fn check(&mut self, t: f64, s: &RiderState, route: &RouteGeo) -> Option<Issue> {
        let Some((t0, prev)) = self.last.replace((t, *s)) else {
            // Joining while already riding: trusted once, the model decays it.
            self.v_max = s.speed.min(20.0);
            return None;
        };
        let dt = ((t - t0) as f32).clamp(0.0, 5.0);
        if dt <= 0.0 {
            return None;
        }
        self.score = (self.score - dt * 0.2).max(0.0);
        self.add_power(s.power as f32, dt);
        if s.flags & (FLAG_PAUSED | FLAG_WAITING) != 0 || prev.route != s.route {
            self.v_max = s.speed.min(self.v_max);
            return None;
        }
        // Speed: integrate the best case from the reported power.
        let grade = route.grade(s.d);
        let mut v = self.v_max;
        let n = (dt / 0.05).ceil() as usize;
        for _ in 0..n {
            v = step(v, s.power.max(prev.power) as f32, grade, self.mass, BEST_DRAFT, dt / n as f32);
        }
        // Descents need no power: allow what gravity gives on the steepest bit nearby.
        let free = steady_speed_cached(grade.min(route.grade(s.d - 20.0)).min(route.grade(s.d + 20.0)), self.mass);
        // The bound follows the model only, never the reported speed, so it
        // cannot be ratcheted up by small steps.
        self.v_max = v;
        let mut issue = None;
        if s.speed > v.max(free) * 1.1 + 1.0 {
            issue = Some(Issue::TooFast);
        }
        // Progress: the distance travelled must fit the reported speeds.
        let moved = route.delta(prev.d, s.d).abs();
        let allowed = (prev.speed.max(s.speed) + 2.0) * dt * 1.5 + 5.0;
        if moved > allowed {
            issue = Some(Issue::Teleport);
        }
        if issue.is_none() && self.power_implausible() {
            issue = Some(Issue::Power);
        }
        if issue.is_some() {
            self.score += match issue {
                Some(Issue::Teleport) => 3.0,
                _ => 1.0,
            };
            if self.score >= 8.0 {
                self.flagged = true;
            }
        }
        issue
    }

    fn add_power(&mut self, w: f32, dt: f32) {
        self.power_acc.0 += w * dt;
        self.power_acc.1 += dt;
        while self.power_acc.1 >= 1.0 {
            let avg = self.power_acc.0 / self.power_acc.1;
            self.power_1hz.push(avg);
            self.power_acc.0 -= avg;
            self.power_acc.1 -= 1.0;
            if self.power_1hz.len() > 1250 {
                self.power_1hz.drain(..50);
            }
        }
    }

    fn power_implausible(&self) -> bool {
        let n = self.power_1hz.len();
        POWER_LIMITS.iter().any(|&(secs, wkg)| n >= secs && self.power_1hz[n - secs..].iter().sum::<f32>() / secs as f32 > wkg * self.mass)
    }
}

/// Coasting speed on a grade (no power), from a small table: descents are
/// checked every message, so this must be cheap.
fn steady_speed_cached(grade: f32, mass: f32) -> f32 {
    if grade >= -0.5 {
        return 0.0;
    }
    // Terminal speed: m·g·(sinθ - Crr·cosθ) = ½·ρ·CdA·draft·v²
    let m = mass + BIKE_MASS;
    let theta = (grade / 100.0).atan();
    let f = m * G * (-theta.sin() - CRR * theta.cos());
    if f <= 0.0 { 0.0 } else { (f / (0.5 * RHO * CDA * BEST_DRAFT)).sqrt() }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::world::tests::square_map;

    #[test]
    fn model_matches_the_client() {
        // Same reference points as game/tests/test_online.gd.
        let v = steady_speed(200.0, 0.0, 75.0, 1.0);
        assert!((v - 9.426).abs() < 0.01, "flat 200 W: {v}");
        let v = steady_speed(250.0, 6.0, 75.0, 1.0);
        assert!((v - 4.332).abs() < 0.01, "6 % 250 W: {v}");
    }

    /// Rides `seconds` at a fixed reported speed (5 messages a second).
    fn ride(v: &mut Validator, route: &RouteGeo, power: u16, speed: f32, seconds: usize, start: f32) -> (Vec<Option<Issue>>, f32) {
        let mut d = start;
        let mut out = Vec::new();
        for i in 0..seconds * 5 {
            d += speed * 0.2;
            let s = RiderState { route: 0, d: d.rem_euclid(route.length), lane: 1.6, speed, power, cadence: 90, flags: 0 };
            out.push(v.check(i as f64 * 0.2, &s, route));
        }
        (out, d)
    }

    /// Rides like the game does: speed from power with the client's model.
    fn ride_honest(v: &mut Validator, route: &RouteGeo, power: u16, draft: f32, seconds: usize) -> Vec<Option<Issue>> {
        let (mut d, mut speed) = (0.0f32, 0.0f32);
        let mut out = Vec::new();
        for i in 0..seconds * 5 {
            for _ in 0..12 {
                speed = step(speed, power as f32, route.grade(d), 75.0, draft, 1.0 / 60.0);
                d += speed / 60.0;
            }
            let s = RiderState { route: 0, d: d.rem_euclid(route.length), lane: 1.6, speed, power, cadence: 90, flags: 0 };
            out.push(v.check(i as f64 * 0.2, &s, route));
        }
        out
    }

    #[test]
    fn honest_riders_pass() {
        let m = square_map();
        let r = &m.routes[0];
        for power in [120, 220, 400] {
            let mut v = Validator::new(75.0);
            let issues = ride_honest(&mut v, r, power, 1.0, 240);
            assert!(issues.iter().all(|i| i.is_none()), "{power} W: {:?}", issues.iter().flatten().collect::<Vec<_>>());
            assert!(!v.flagged);
        }
    }

    #[test]
    fn drafting_riders_pass() {
        let m = square_map();
        let r = &m.routes[0];
        for draft in [0.67, 0.60] {
            let mut v = Validator::new(75.0);
            let issues = ride_honest(&mut v, r, 200, draft, 240);
            assert!(issues.iter().all(|i| i.is_none()), "draft={draft}");
            assert!(!v.flagged);
        }
    }

    /// Honest riders on every route of the exported maps are never flagged.
    /// The client takes the grade over ±8 m, the server over ±20 m, so the
    /// simulated rider rides 30 % steeper grades than the server sees.
    #[test]
    fn honest_riders_pass_on_the_real_maps() {
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("data/maps");
        if !dir.exists() {
            return;
        }
        let world = crate::world::World::load(&dir).unwrap();
        for map in ["valley", "fantasy", "volcano"] {
            let m = world.map(map).unwrap();
            for (k, route) in m.routes.iter().enumerate() {
                for (power, mass) in [(140.0, 58.0), (320.0, 72.0), (420.0, 95.0)] {
                    let mut v = Validator::new(mass);
                    let (mut d, mut speed, mut t) = (0.0f32, 0.0f32, 0.0f64);
                    // One lap, at most 10 km.
                    while d < route.length.min(10_000.0) {
                        for _ in 0..12 {
                            let g = route.grade(d) * 1.3;
                            speed = step(speed, power, g, mass, 0.67, 1.0 / 60.0);
                            d += speed / 60.0;
                        }
                        t += 0.2;
                        let s = RiderState {
                            route: k as u8,
                            d: d.rem_euclid(route.length),
                            lane: 1.6,
                            speed,
                            power: power as u16,
                            cadence: 90,
                            flags: 0,
                        };
                        v.check(t, &s, route);
                        assert!(!v.flagged, "{map}/{} flagged at {d:.0} m ({power} W, {mass} kg, {speed:.1} m/s)", route.id);
                    }
                }
            }
        }
    }

    #[test]
    fn speed_hacks_are_flagged() {
        let m = square_map();
        let r = &m.routes[0];
        let mut v = Validator::new(75.0);
        let (issues, _) = ride(&mut v, r, 150, 16.0, 30, 150.0);
        assert!(issues.contains(&Some(Issue::TooFast)));
        assert!(v.flagged);
    }

    #[test]
    fn teleports_are_flagged() {
        let m = square_map();
        let r = &m.routes[0];
        let mut v = Validator::new(75.0);
        let s = |d: f32| RiderState { route: 0, d, lane: 1.6, speed: 9.0, power: 200, cadence: 90, flags: 0 };
        assert_eq!(v.check(0.0, &s(10.0), r), None);
        assert_eq!(v.check(0.2, &s(12.0), r), None);
        assert_eq!(v.check(0.4, &s(150.0), r), Some(Issue::Teleport));
    }

    #[test]
    fn superhuman_power_is_flagged() {
        let m = square_map();
        let r = &m.routes[0];
        let mut v = Validator::new(60.0);
        // 1000 W for 70 s is 16.7 W/kg over a minute.
        let speed = steady_speed(1000.0, 0.0, 60.0, 1.0);
        let (issues, _) = ride(&mut v, r, 1000, speed, 70, 150.0);
        assert!(issues.contains(&Some(Issue::Power)));
        assert!(v.flagged);
    }

    #[test]
    fn pauses_reset_the_model() {
        let m = square_map();
        let r = &m.routes[0];
        let mut v = Validator::new(75.0);
        let paused = RiderState { route: 0, d: 10.0, lane: 1.6, speed: 0.0, power: 0, cadence: 0, flags: FLAG_PAUSED };
        assert_eq!(v.check(0.0, &paused, r), None);
        assert_eq!(v.check(1.0, &paused, r), None);
        let go = RiderState { flags: 0, speed: 0.5, power: 300, ..paused };
        assert_eq!(v.check(1.2, &go, r), None);
    }

    #[test]
    fn riding_on_at_speed_after_a_pause_passes() {
        let m = square_map();
        let r = &m.routes[0];
        let mut v = Validator::new(75.0);
        // On the flat part of the map.
        let ride = RiderState { route: 0, d: 150.0, lane: 1.6, speed: 8.0, power: 180, cadence: 88, flags: 0 };
        assert_eq!(v.check(0.0, &ride, r), None);
        // The client sends the speed it will go on with, not 0.
        for i in 1..=15 {
            assert_eq!(v.check(i as f64 * 0.2, &RiderState { power: 0, flags: FLAG_PAUSED, ..ride }, r), None);
        }
        for i in 1..=15 {
            let s = RiderState { d: 150.0 + i as f32 * 1.6, ..ride };
            assert_eq!(v.check(3.0 + i as f64 * 0.2, &s, r), None, "after {i}");
        }
        assert!(!v.flagged);
    }
}
