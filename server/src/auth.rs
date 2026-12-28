// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Signing keys, signed tokens and secret handling.
//!
//! Tokens are compact JWS / JWT with EdDSA (Ed25519) signatures. Only one
//! header is accepted (`{"alg":"EdDSA","typ":"JWT","kid":...}` byte for byte),
//! so there is no algorithm negotiation to attack. Two audiences:
//! - `api`: access tokens for the HTTP API (15 min),
//! - `rt`: single-use tickets for one realtime room on one node (60 s).
//!
//! Realtime nodes only need the public key, so they can be added without
//! access to the database or the signing key.

use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, bail};
use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD as B64;
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

pub const ISSUER: &str = "indora";
pub const AUD_API: &str = "api";
pub const AUD_REALTIME: &str = "rt";
/// Allowed clock difference between nodes, seconds.
const LEEWAY: u64 = 30;

pub fn now_secs() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// `n` random bytes from the operating system's CSPRNG.
pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    getrandom::fill(&mut b).expect("operating system random source");
    b
}

/// A random URL-safe identifier of `bytes` random bytes.
pub fn random_id(bytes: usize) -> String {
    let mut b = vec![0u8; bytes];
    getrandom::fill(&mut b).expect("operating system random source");
    B64.encode(b)
}

pub fn sha256(parts: &[&[u8]]) -> [u8; 32] {
    let mut h = Sha256::new();
    for p in parts {
        h.update((p.len() as u64).to_le_bytes());
        h.update(p);
    }
    h.finalize().into()
}

pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && bool::from(a.ct_eq(b))
}

pub fn b64(data: &[u8]) -> String {
    B64.encode(data)
}

pub fn unb64(s: &str) -> Option<Vec<u8>> {
    B64.decode(s.as_bytes()).ok()
}

/// Claims of every token. Ticket-only fields are absent in access tokens.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Claims {
    pub iss: String,
    pub aud: String,
    /// Account id.
    pub sub: String,
    pub iat: u64,
    pub exp: u64,
    pub jti: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ticket: Option<Ticket>,
}

/// What a realtime node needs to admit a rider, without asking the database.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Ticket {
    pub node: String,
    pub room: String,
    pub map: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub code: Option<String>,
    pub name: String,
    pub kit: u8,
    #[serde(default)]
    pub figure: u8,
    /// Rider weight in kg, for the plausibility checks; never sent to others.
    pub weight: f32,
}

#[derive(Debug, PartialEq)]
pub enum TokenError {
    Malformed,
    BadSignature,
    WrongIssuerOrAudience,
    Expired,
}

pub struct Keys {
    signing: Option<SigningKey>,
    verifying: VerifyingKey,
    header_b64: String,
}

impl Keys {
    fn from_signing(signing: SigningKey) -> Keys {
        let verifying = signing.verifying_key();
        let mut k = Keys::from_verifying(verifying);
        k.signing = Some(signing);
        k
    }

    pub fn from_verifying(verifying: VerifyingKey) -> Keys {
        let kid = &b64(&sha256(&[&verifying.to_bytes()]))[..12];
        let header = format!(r#"{{"alg":"EdDSA","typ":"JWT","kid":"{kid}"}}"#);
        Keys { signing: None, verifying, header_b64: b64(header.as_bytes()) }
    }

    /// A key that exists only for this process (tests, throwaway servers).
    pub fn ephemeral() -> Keys {
        Keys::from_signing(SigningKey::from_bytes(&random_bytes::<32>()))
    }

    /// Loads the signing key, or creates it (readable by the owner only).
    pub fn load_or_create(path: &Path) -> anyhow::Result<Keys> {
        if path.exists() {
            let text = std::fs::read_to_string(path).with_context(|| format!("reading {}", path.display()))?;
            let raw = unb64(text.trim()).context("signing key is not base64url")?;
            let seed: [u8; 32] = raw.try_into().map_err(|_| anyhow::anyhow!("signing key must be 32 bytes"))?;
            return Ok(Keys::from_signing(SigningKey::from_bytes(&seed)));
        }
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let seed = random_bytes::<32>();
        write_private(path, b64(&seed).as_bytes())?;
        tracing::info!(path = %path.display(), "created a new signing key");
        Ok(Keys::from_signing(SigningKey::from_bytes(&seed)))
    }

    pub fn public_b64(&self) -> String {
        b64(&self.verifying.to_bytes())
    }

    pub fn from_public_b64(s: &str) -> anyhow::Result<Keys> {
        let raw = unb64(s).context("public key is not base64url")?;
        let bytes: [u8; 32] = raw.try_into().map_err(|_| anyhow::anyhow!("public key must be 32 bytes"))?;
        Ok(Keys::from_verifying(VerifyingKey::from_bytes(&bytes)?))
    }

    pub fn can_sign(&self) -> bool {
        self.signing.is_some()
    }

    pub fn sign(&self, claims: &Claims) -> anyhow::Result<String> {
        let Some(key) = &self.signing else { bail!("this node has no signing key") };
        let payload = b64(&serde_json::to_vec(claims)?);
        let input = format!("{}.{}", self.header_b64, payload);
        let sig = key.sign(input.as_bytes());
        Ok(format!("{input}.{}", b64(&sig.to_bytes())))
    }

    /// Checks signature, issuer, audience and lifetime.
    pub fn verify(&self, token: &str, audience: &str) -> Result<Claims, TokenError> {
        if token.len() > 4096 {
            return Err(TokenError::Malformed);
        }
        let mut parts = token.split('.');
        let (Some(h), Some(p), Some(s), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else {
            return Err(TokenError::Malformed);
        };
        if h != self.header_b64 {
            return Err(TokenError::Malformed);
        }
        let sig = unb64(s).and_then(|b| Signature::from_slice(&b).ok()).ok_or(TokenError::Malformed)?;
        let input_len = h.len() + 1 + p.len();
        self.verifying.verify_strict(&token.as_bytes()[..input_len], &sig).map_err(|_| TokenError::BadSignature)?;
        let claims: Claims = unb64(p).and_then(|b| serde_json::from_slice(&b).ok()).ok_or(TokenError::Malformed)?;
        if claims.iss != ISSUER || claims.aud != audience {
            return Err(TokenError::WrongIssuerOrAudience);
        }
        let now = now_secs();
        if claims.exp + LEEWAY < now || claims.iat > now + LEEWAY {
            return Err(TokenError::Expired);
        }
        Ok(claims)
    }

    pub fn issue(&self, sub: &str, audience: &str, ttl_secs: u64, ticket: Option<Ticket>) -> anyhow::Result<(String, Claims)> {
        let now = now_secs();
        let claims =
            Claims { iss: ISSUER.into(), aud: audience.into(), sub: sub.into(), iat: now, exp: now + ttl_secs, jti: random_id(12), ticket };
        Ok((self.sign(&claims)?, claims))
    }
}

#[cfg(unix)]
fn write_private(path: &Path, data: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    f.write_all(data)
}

#[cfg(not(unix))]
fn write_private(path: &Path, data: &[u8]) -> std::io::Result<()> {
    // Windows: the file inherits the ACL of its folder (the user's or the
    // service account's profile); see docs/SERVER.md for production setups.
    use std::io::Write;
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).open(path)?;
    f.write_all(data)
}

/// Hash of a device secret as stored in the database. Device secrets are 32
/// random bytes made by the client, so a fast hash is enough (no password
/// stretching needed); the device id is mixed in so equal secrets differ.
pub fn device_secret_hash(device_id: &str, secret: &[u8]) -> [u8; 32] {
    sha256(&[b"gh-device-v1", device_id.as_bytes(), secret])
}

/// Hash of a refresh token as stored in the database.
pub fn refresh_hash(token: &str) -> [u8; 32] {
    sha256(&[b"gh-refresh-v1", token.as_bytes()])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ticket() -> Ticket {
        Ticket {
            node: "n1".into(),
            room: "r1".into(),
            map: "valley".into(),
            code: None,
            name: "Flo".into(),
            kit: 2,
            figure: 1,
            weight: 72.0,
        }
    }

    #[test]
    fn round_trip() {
        let k = Keys::ephemeral();
        let (t, c) = k.issue("acc", AUD_REALTIME, 60, Some(ticket())).unwrap();
        let back = k.verify(&t, AUD_REALTIME).unwrap();
        assert_eq!(back, c);
        assert_eq!(back.ticket.unwrap().room, "r1");
    }

    #[test]
    fn rejects_wrong_audience_and_other_keys() {
        let k = Keys::ephemeral();
        let (t, _) = k.issue("acc", AUD_API, 60, None).unwrap();
        assert_eq!(k.verify(&t, AUD_REALTIME), Err(TokenError::WrongIssuerOrAudience));
        let other = Keys::ephemeral();
        assert_eq!(other.verify(&t, AUD_API), Err(TokenError::Malformed)); // other kid
        let public_only = Keys::from_public_b64(&k.public_b64()).unwrap();
        assert!(public_only.verify(&t, AUD_API).is_ok());
        assert!(public_only.issue("x", AUD_API, 60, None).is_err());
    }

    #[test]
    fn rejects_tampering_and_alg_tricks() {
        let k = Keys::ephemeral();
        let (t, _) = k.issue("acc", AUD_API, 60, None).unwrap();
        let parts: Vec<&str> = t.split('.').collect();
        let forged = b64(br#"{"iss":"indora","aud":"api","sub":"admin","iat":0,"exp":99999999999,"jti":"x"}"#);
        let tampered = format!("{}.{}.{}", parts[0], forged, parts[2]);
        assert_eq!(k.verify(&tampered, AUD_API), Err(TokenError::BadSignature));
        let none_alg = format!("{}.{}.", b64(br#"{"alg":"none","typ":"JWT"}"#), parts[1]);
        assert_eq!(k.verify(&none_alg, AUD_API), Err(TokenError::Malformed));
        assert_eq!(k.verify("a.b", AUD_API), Err(TokenError::Malformed));
        assert_eq!(k.verify(&format!("{t}.x"), AUD_API), Err(TokenError::Malformed));
    }

    #[test]
    fn rejects_expired() {
        let k = Keys::ephemeral();
        let now = now_secs();
        let c = Claims {
            iss: ISSUER.into(),
            aud: AUD_API.into(),
            sub: "a".into(),
            iat: now - 1000,
            exp: now - 100,
            jti: "j".into(),
            ticket: None,
        };
        let t = k.sign(&c).unwrap();
        assert_eq!(k.verify(&t, AUD_API), Err(TokenError::Expired));
    }

    #[test]
    fn key_file_round_trip() {
        let dir = std::env::temp_dir().join(format!("gh-key-{}", random_id(6)));
        let path = dir.join("signing.key");
        let a = Keys::load_or_create(&path).unwrap();
        let b = Keys::load_or_create(&path).unwrap();
        assert_eq!(a.public_b64(), b.public_b64());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn hashes_are_domain_separated() {
        assert_ne!(device_secret_hash("d", b"x"), refresh_hash("x"));
        assert!(ct_eq(&refresh_hash("a"), &refresh_hash("a")));
        assert!(!ct_eq(&refresh_hash("a"), &refresh_hash("b")));
    }
}
