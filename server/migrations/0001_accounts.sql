-- Copyright (c) 2026 Indora GbR and the Indora contributors
-- SPDX-License-Identifier: AGPL-3.0-or-later

-- Accounts are created by device sign-in. Personal data is kept to what the
-- game needs: a display name, the jersey colour and the rider weight (for the
-- plausibility checks; never shown to others).
CREATE TABLE accounts (
    id           TEXT PRIMARY KEY,
    name         TEXT NOT NULL,
    kit          INTEGER NOT NULL DEFAULT 0,
    weight_kg    REAL NOT NULL DEFAULT 75.0,
    created_at   INTEGER NOT NULL,
    last_seen_at INTEGER NOT NULL
);

-- One row per installation. Only a hash of the device secret is stored.
CREATE TABLE devices (
    device_id   TEXT PRIMARY KEY,
    account_id  TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    secret_hash BLOB NOT NULL,
    created_at  INTEGER NOT NULL
);
CREATE INDEX devices_account ON devices(account_id);

-- Refresh tokens rotate on every use; a family is one sign-in. Using a token
-- twice revokes its whole family (stolen-token detection).
CREATE TABLE refresh_tokens (
    token_hash BLOB PRIMARY KEY,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    family     TEXT NOT NULL,
    expires_at INTEGER NOT NULL,
    used       INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX refresh_tokens_family ON refresh_tokens(family);
CREATE INDEX refresh_tokens_account ON refresh_tokens(account_id);
CREATE INDEX refresh_tokens_expiry ON refresh_tokens(expires_at);
