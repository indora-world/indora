-- Copyright (c) 2026 Indora GbR and the Indora contributors
-- SPDX-License-Identifier: AGPL-3.0-or-later

-- The rider weight is no longer kept: the game sends it with each join and it
-- lives in memory for that ride only (docs/PROTOCOL.md).
ALTER TABLE accounts DROP COLUMN weight_kg;
