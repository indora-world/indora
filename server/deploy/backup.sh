#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Takes a snapshot of what the server cannot rebuild: the database, the signing
# key and the env file with the settings. Safe while the server runs; meant to
# be run every day by a timer. Needs sqlite3.
#
# The game deletes accounts, so a snapshot is kept for 14 days and no longer.
# Other backups of the machine should leave the snapshots out, or they keep the
# data for longer.
#
#   INDORA_HOME         the folder with data/ and env (default ~/indora)
#   INDORA_BACKUP_DIR   where the snapshots go (default $INDORA_HOME/snapshots)
#   INDORA_BACKUP_DAYS  how long a snapshot is kept (default 14)
set -euo pipefail
umask 077

app=${INDORA_HOME:-$HOME/indora}
days=${INDORA_BACKUP_DAYS:-14}
db=$app/data/indora.db
dest=${INDORA_BACKUP_DIR:-$app/snapshots}

mkdir -p "$dest"
chmod 700 "$dest"

# Expire first, so that a failing snapshot never makes old ones live longer.
# A snapshot goes in the last daily run before it would be older than the limit;
# the 12 hours cover the timer's random delay.
cutoff=$(date -u -d "$((days * 24 - 12)) hours ago" +%Y%m%dT%H%M%SZ)
for old in "$dest"/20*Z; do
    if [[ -d $old && ${old##*/} < $cutoff ]]; then
        rm -rf -- "$old"
        echo "expired ${old##*/}"
    fi
done
# Left over from a run that was killed half way.
find "$dest" -mindepth 1 -maxdepth 1 -name '.partial.*' -mmin +60 -exec rm -rf -- {} +

# sqlite3 would create an empty database if there were none.
[[ -f $db ]] || { echo "no database at $db" >&2; exit 1; }

part=$(mktemp -d "$dest/.partial.XXXXXX")
trap 'rm -rf -- "$part"' EXIT

# The backup command copies a consistent state, including what is still in the
# write-ahead log, which copying the file would miss.
sqlite3 -bail "$db" '.timeout 10000' ".backup '$part/indora.db'"
check=$(sqlite3 -bail "$part/indora.db" 'PRAGMA integrity_check;')
[[ $check == ok ]] || { echo "the snapshot is damaged: $check" >&2; exit 1; }
cp -- "$app/data/signing.key" "$app/env" "$part/"
chmod 600 "$part"/*

stamp=$(date -u +%Y%m%dT%H%M%SZ)
mv -T -- "$part" "$dest/$stamp"
trap - EXIT
echo "snapshot $dest/$stamp"
