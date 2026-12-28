-- Copyright (c) 2026 Indora GbR and the Indora contributors
-- SPDX-License-Identifier: AGPL-3.0-or-later

-- Which rider figure others see (0 = male, 1 = female): a look, like the jersey.
ALTER TABLE accounts ADD COLUMN figure INTEGER NOT NULL DEFAULT 0;
