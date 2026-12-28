-- Copyright (c) 2026 Indora GbR and the Indora contributors
-- SPDX-License-Identifier: AGPL-3.0-or-later

-- The open group rides, so that their codes still work after a restart. Who
-- rides in them is not kept.
CREATE TABLE group_rides (
    code TEXT PRIMARY KEY,
    map  TEXT NOT NULL
);
