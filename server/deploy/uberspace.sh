#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Deploys the server to an Uberspace 8 account (Arch Linux, systemd user
# services): builds it there with the host's Rust, runs it as the user service
# indora.service on <port>, and publishes it through an Uberspace web
# backend, which terminates TLS. Run it again to update; the
# database, the signing key and the env file on the host are kept.
#
#   bash server/deploy/uberspace.sh <user@host> <https URL with a path> [port]
#   bash server/deploy/uberspace.sh user@user.uber.space https://example.org/indora 7350
#
# On the host: ~/indora/{src,target,bin,maps,data,env}. Logs:
#   journalctl --user -u indora -f
set -euo pipefail

target=${1:?usage: uberspace.sh <user@host> <https URL with a path> [port]}
url=${2:?usage: uberspace.sh <user@host> <https URL with a path> [port]}
url=${url%/}
port=${3:-7350}
case $url in
    https://*/*) ;;
    *) echo "The URL must be https:// with a path (e.g. https://example.org/indora):" \
            "a backend at / would replace the domain's web site." >&2; exit 1 ;;
esac
[[ $port =~ ^[0-9]+$ ]] && (( port >= 1024 && port <= 65535 )) || { echo "bad port: $port" >&2; exit 1; }
rest=${url#https://}
domain=${rest%%/*}
path=/${rest#*/}
server_dir=$(cd "$(dirname "$0")/.." && pwd)

echo "== upload sources to $target"
tar -C "$server_dir" -czf - Cargo.toml Cargo.lock src migrations data/maps examples tests |
    ssh -o BatchMode=yes "$target" 'set -e; app=~/indora; mkdir -p "$app"; rm -rf "$app/src.new";
        mkdir "$app/src.new"; tar -xzf - -C "$app/src.new"; rm -rf "$app/src"; mv "$app/src.new" "$app/src"'

echo "== build, install and start on $target (the first build takes a few minutes)"
ssh -o BatchMode=yes "$target" \
    "PORT=$(printf %q "$port") PUBLIC_URL=$(printf %q "$url") BACKEND=$(printf %q "$domain$path") bash -s" <<'REMOTE'
set -euo pipefail
app=$HOME/indora
cd "$app/src"
CARGO_TARGET_DIR=$app/target cargo build --release --locked --bin indora-server -j 4
install -D -m 755 "$app/target/release/indora-server" "$app/bin/indora-server.new"
mv -f "$app/bin/indora-server.new" "$app/bin/indora-server"
rm -rf "$app/maps.new" && cp -r "$app/src/data/maps" "$app/maps.new" && rm -rf "$app/maps" && mv "$app/maps.new" "$app/maps"
mkdir -p "$app/data" && chmod 700 "$app/data"

# Settings: secrets are created once and kept; address, URL and proxy follow
# every deploy. The web backend proxy reaches the account through its own
# network interface (the account has a private network namespace and the port
# is not reachable from outside), so the server listens on all interfaces and
# trusts X-Forwarded-For only from that interface's gateway, the proxy.
umask 077
if [ ! -f "$app/env" ]; then
    cat > "$app/env" <<EOF
INDORA_ROLE=all
INDORA_DATABASE=$app/data/indora.db
INDORA_KEY_FILE=$app/data/signing.key
INDORA_WORLD_DIR=$app/maps
INDORA_METRICS_TOKEN=$(head -c 32 /dev/urandom | base64 | tr -d '/+=\n')
RUST_LOG=info,tower_http=warn
EOF
fi
proxy=$(ip -4 route show default | awk '{print $3; exit}')
sed -i -e '/^INDORA_BIND=/d' -e '/^INDORA_PUBLIC_URL=/d' -e '/^INDORA_TRUSTED_PROXIES=/d' "$app/env"
printf 'INDORA_BIND=0.0.0.0:%s\nINDORA_PUBLIC_URL=%s\nINDORA_TRUSTED_PROXIES=%s\n' "$PORT" "$PUBLIC_URL" "$proxy" >> "$app/env"
chmod 600 "$app/env"

# No sandboxing directives: the unprivileged --user manager on Uberspace cannot
# apply them (the service would fail with status=218/CAPABILITIES).
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/indora.service <<'EOF'
[Unit]
Description=Indora online server
After=network.target

[Service]
Type=simple
WorkingDirectory=%h/indora
EnvironmentFile=%h/indora/env
ExecStart=%h/indora/bin/indora-server
Restart=always
RestartSec=3
KillSignal=SIGTERM
TimeoutStopSec=15

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable indora.service >/dev/null
systemctl --user restart indora.service

for _ in $(seq 1 30); do
    curl -fsS "http://127.0.0.1:$PORT/readyz" >/dev/null 2>&1 && break
    sleep 1
done
curl -fsS "http://127.0.0.1:$PORT/readyz" >/dev/null || { journalctl --user -u indora -n 30 --no-pager; exit 1; }
echo "service is up on 127.0.0.1:$PORT"

uberspace web backend add "$BACKEND" PORT "$PORT" --remove-prefix --force --wait -s
uberspace web backend list
REMOTE

echo "== check $url"
for _ in $(seq 1 20); do
    curl -fsS "$url/v1/info" && echo && break
    sleep 3
done
curl -fsS -o /dev/null "$url/readyz" && echo "Deployed: $url"
