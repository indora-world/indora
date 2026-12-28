// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Counters and gauges in the Prometheus text format (`GET /metrics`).

use std::fmt::Write;
use std::sync::atomic::{AtomicU64, Ordering};

macro_rules! metrics {
    ($($name:ident: $kind:literal, $help:literal;)*) => {
        #[derive(Default)]
        pub struct Metrics {
            $(pub $name: AtomicU64,)*
        }

        impl Metrics {
            pub fn render(&self) -> String {
                let mut out = String::new();
                $(
                    let _ = writeln!(out, "# HELP indora_{} {}", stringify!($name), $help);
                    let _ = writeln!(out, "# TYPE indora_{} {}", stringify!($name), $kind);
                    let _ = writeln!(out, "indora_{} {}", stringify!($name), self.$name.load(Ordering::Relaxed));
                )*
                out
            }
        }
    };
}

metrics! {
    auth_ok_total: "counter", "Successful sign-ins and token refreshes.";
    auth_failed_total: "counter", "Rejected sign-ins and refreshes.";
    accounts_created_total: "counter", "Accounts created.";
    refresh_reuse_total: "counter", "Refresh tokens used twice (the token family was revoked).";
    rate_limited_total: "counter", "Requests or messages refused by a rate limit.";
    joins_total: "counter", "Room assignments handed out.";
    ws_connections: "gauge", "Open realtime connections.";
    ws_connections_total: "counter", "Realtime connections accepted.";
    ws_rejected_total: "counter", "Realtime connections refused (ticket, capacity, protocol).";
    rooms: "gauge", "Rooms on this node.";
    riders: "gauge", "Riders in rooms on this node.";
    state_messages_total: "counter", "Rider state messages received.";
    chat_messages_total: "counter", "Chat messages relayed.";
    snapshot_bytes_total: "counter", "Snapshot bytes queued for sending.";
    slow_clients_dropped_total: "counter", "Connections closed because they could not keep up.";
    plausibility_flags_total: "counter", "Riders marked unverified by the plausibility checks.";
    tick_micros_max: "gauge", "Slowest room tick in the last 10 seconds, microseconds.";
}

impl Metrics {
    pub fn inc(c: &AtomicU64) {
        c.fetch_add(1, Ordering::Relaxed);
    }

    pub fn add(c: &AtomicU64, n: u64) {
        c.fetch_add(n, Ordering::Relaxed);
    }

    pub fn sub(c: &AtomicU64, n: u64) {
        c.fetch_sub(n, Ordering::Relaxed);
    }

    pub fn dec(c: &AtomicU64) {
        c.fetch_sub(1, Ordering::Relaxed);
    }

    pub fn set(c: &AtomicU64, v: u64) {
        c.store(v, Ordering::Relaxed);
    }

    pub fn max(c: &AtomicU64, v: u64) {
        c.fetch_max(v, Ordering::Relaxed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn renders_prometheus_text() {
        let m = Metrics::default();
        Metrics::inc(&m.joins_total);
        let text = m.render();
        assert!(text.contains("# TYPE indora_joins_total counter\nindora_joins_total 1\n"));
        assert!(text.contains("# TYPE indora_riders gauge\n"));
    }
}
