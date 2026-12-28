// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Token-bucket rate limits: one bucket per key (IP address, account) for the
//! HTTP API, and a plain bucket per realtime connection.

use std::collections::HashMap;
use std::hash::Hash;
use std::net::{IpAddr, Ipv6Addr};
use std::sync::Mutex;
use std::time::Instant;

/// The key a client address is limited by. An IPv6 client usually controls a
/// whole /64 (2^64 addresses), so it counts as one; IPv4 addresses (and
/// IPv4-mapped IPv6 addresses) count one by one.
pub fn client_key(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V4(_) => ip,
        IpAddr::V6(v6) => match v6.to_ipv4_mapped() {
            Some(v4) => IpAddr::V4(v4),
            None => prefix(v6, 4),
        },
    }
}

/// A wider key for IPv6 clients: the /48 a site usually gets, so one site
/// cannot rotate through its 65 536 /64 networks. None for IPv4.
pub fn site_key(ip: IpAddr) -> Option<IpAddr> {
    match ip {
        IpAddr::V6(v6) if v6.to_ipv4_mapped().is_none() => Some(prefix(v6, 3)),
        _ => None,
    }
}

/// The first `segments` 16-bit groups of an address, the rest zero.
fn prefix(ip: Ipv6Addr, segments: usize) -> IpAddr {
    let mut s = ip.segments();
    s[segments..].fill(0);
    IpAddr::V6(Ipv6Addr::from(s))
}

/// `rate` tokens per second, at most `burst` saved up.
#[derive(Clone, Copy, Debug)]
pub struct Bucket {
    tokens: f64,
    last: Instant,
    rate: f64,
    burst: f64,
}

impl Bucket {
    pub fn new(rate: f64, burst: f64) -> Bucket {
        Bucket { tokens: burst, last: Instant::now(), rate, burst }
    }

    pub fn take_at(&mut self, now: Instant) -> bool {
        let dt = now.saturating_duration_since(self.last).as_secs_f64();
        self.last = now;
        self.tokens = (self.tokens + dt * self.rate).min(self.burst);
        if self.tokens >= 1.0 {
            self.tokens -= 1.0;
            true
        } else {
            false
        }
    }

    pub fn take(&mut self) -> bool {
        self.take_at(Instant::now())
    }

    fn full_at(&self, now: Instant) -> bool {
        self.tokens + now.saturating_duration_since(self.last).as_secs_f64() * self.rate >= self.burst
    }
}

/// Buckets by key. Full buckets are forgotten by `prune()` so memory stays
/// bounded by the number of recently active keys; past `max_keys` new keys
/// are refused (protects against floods of spoofed keys).
pub struct KeyedLimiter<K> {
    buckets: Mutex<HashMap<K, Bucket>>,
    rate: f64,
    burst: f64,
    max_keys: usize,
}

impl<K: Eq + Hash + Clone> KeyedLimiter<K> {
    /// `per_minute` requests per minute with bursts of `burst`.
    pub fn per_minute(per_minute: f64, burst: f64) -> Self {
        KeyedLimiter { buckets: Mutex::new(HashMap::new()), rate: per_minute / 60.0, burst, max_keys: 100_000 }
    }

    pub fn check(&self, key: &K) -> bool {
        let now = Instant::now();
        let mut map = self.buckets.lock().unwrap();
        if let Some(b) = map.get_mut(key) {
            return b.take_at(now);
        }
        if map.len() >= self.max_keys {
            return false;
        }
        let mut b = Bucket::new(self.rate, self.burst);
        let ok = b.take_at(now);
        map.insert(key.clone(), b);
        ok
    }

    /// Forgets buckets that are full again.
    pub fn prune(&self) {
        let now = Instant::now();
        self.buckets.lock().unwrap().retain(|_, b| !b.full_at(now));
    }

    pub fn len(&self) -> usize {
        self.buckets.lock().unwrap().len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}

#[cfg(test)]
mod tests {
    use std::net::IpAddr;

    #[test]
    fn ipv6_clients_count_per_network() {
        let key = |a: &str| client_key(a.parse::<IpAddr>().unwrap()).to_string();
        assert_eq!(key("203.0.113.7"), "203.0.113.7");
        assert_eq!(key("::ffff:203.0.113.7"), "203.0.113.7");
        assert_eq!(key("2001:db8:1:2:3:4:5:6"), "2001:db8:1:2::");
        assert_eq!(key("2001:db8:1:2:ffff::1"), key("2001:db8:1:2::9"));
        let site = |a: &str| site_key(a.parse::<IpAddr>().unwrap()).map(|k| k.to_string());
        assert_eq!(site("2001:db8:1:2:3:4:5:6").as_deref(), Some("2001:db8:1::"));
        assert_eq!(site("203.0.113.7"), None);
        assert_eq!(site("::ffff:203.0.113.7"), None);
    }

    use super::*;
    use std::time::Duration;

    #[test]
    fn bucket_refills() {
        let t0 = Instant::now();
        let mut b = Bucket::new(2.0, 3.0);
        assert!(b.take_at(t0) && b.take_at(t0) && b.take_at(t0));
        assert!(!b.take_at(t0));
        assert!(b.take_at(t0 + Duration::from_millis(500)));
        assert!(!b.take_at(t0 + Duration::from_millis(500)));
    }

    #[test]
    fn keys_are_independent_and_pruned() {
        let l = KeyedLimiter::per_minute(60.0, 2.0);
        assert!(l.check(&"a") && l.check(&"a"));
        assert!(!l.check(&"a"));
        assert!(l.check(&"b"));
        assert_eq!(l.len(), 2);
        l.prune();
        assert_eq!(l.len(), 2); // both still partly used
    }
}
