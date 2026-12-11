#!/usr/bin/env bash
# Move only Xray's published port, preserving its config, keys and client URI.
# Run as a background systemd unit so a VPN reconnect cannot interrupt rollback.
set -Eeuo pipefail
cd "$(dirname "$0")/../../.."
[[ $EUID == 0 ]] || { echo "Run as root"; exit 1; }
[[ ${1:-} == --apply ]] || { echo "Explicit --apply required"; exit 1; }
xray=vless-reality-xray-1
xdir=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$xray")
xcompose=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$xray")
[[ $xdir == /opt/vless-reality && $xcompose == "$xdir/"* && $xcompose != *,* && -f $xcompose ]] ||
    { echo "Unexpected Xray Compose layout; stopping before changes."; exit 1; }
[[ "$(docker inspect -f '{{.State.Running}}' "$xray")" == true ]]
[[ "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$xray")" == xray ]]
[[ "$(docker port "$xray" 8443/tcp)" == "0.0.0.0:443" ]] ||
    { echo "Xray is not on the expected old port; stopping."; exit 1; }
[[ -z "$(ss -H -ltn 'sport = :18443')" ]] || { echo "Port 18443 already occupied"; exit 1; }
curl -fsS --max-time 15 http://127.0.0.1:18083/ -o /dev/null
curl -fsS --max-time 15 --resolve app.xn--e1afjejob0g.xn--p1ai:8443:127.0.0.1 \
    https://app.xn--e1afjejob0g.xn--p1ai:8443/app -o /dev/null
# Test the existing REALITY fallback handshake, without printing the private config.
sni=$(python3 - "$xdir/config.json" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))
names = cfg["inbounds"][0]["streamSettings"]["realitySettings"]["serverNames"]
web = {"xn--e1afjejob0g.xn--p1ai", "www.xn--e1afjejob0g.xn--p1ai", "app.xn--e1afjejob0g.xn--p1ai"}
if not names or any(n.lower() in web for n in names):
    sys.exit("Conflicting Reality SNI; migration stopped before changes.")
print(names[0])
PY
)
probe_vpn() {
    python3 - "$sni" "$1" <<'PY'
import socket, ssl, sys
with socket.create_connection(("127.0.0.1", int(sys.argv[2])), timeout=12) as tcp:
    with ssl.create_default_context().wrap_socket(tcp, server_hostname=sys.argv[1]) as tls:
        if not tls.version():
            raise RuntimeError("No TLS handshake")
PY
}
probe_vpn 443
docker compose -f compose.site.yml run --rm --no-deps front haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
candidate=$(mktemp "$xdir/.compose-port-XXXXXX.yml")
backup="$xcompose.backup-$(date +%Y%m%d-%H%M%S)"
cp -p "$xcompose" "$backup"
python3 - "$xcompose" "$candidate" <<'PY'
import sys
from pathlib import Path
old = Path(sys.argv[1]).read_text()
a = "0.0.0.0:443:8443/tcp"
if old.count(a) != 1:
    sys.exit("Unexpected Xray port mapping; no changes made.")
Path(sys.argv[2]).write_text(old.replace(a, "127.0.0.1:18443:8443/tcp"))
PY
# Verify before doing anything disruptive. The candidate lives in the same directory.
docker compose -f "$candidate" config --quiet
chmod --reference="$xcompose" "$candidate"
rollback() {
    trap - ERR INT TERM
    echo "Switch failed; restoring Xray's original public port." >&2
    docker compose -f compose.site.yml stop front || true
    cp -p "$backup" "$xcompose"
    docker compose -f "$xcompose" up -d --no-deps --force-recreate xray || true
    echo "Original compose restored: $backup" >&2
    exit 1
}
trap rollback ERR INT TERM
mv "$candidate" "$xcompose"
docker compose -f "$xcompose" up -d --no-deps --force-recreate xray
[[ "$(docker port "$xray" 8443/tcp)" == "127.0.0.1:18443" ]]
probe_vpn 18443
docker compose -f compose.site.yml up -d --no-deps front
for attempt in $(seq 1 15); do
    if curl -fsS --max-time 3 --resolve app.xn--e1afjejob0g.xn--p1ai:443:127.0.0.1 \
        https://app.xn--e1afjejob0g.xn--p1ai/app -o /dev/null; then
        break
    fi
    sleep 1
done
curl -fsS --max-time 15 --resolve app.xn--e1afjejob0g.xn--p1ai:443:127.0.0.1 \
    https://app.xn--e1afjejob0g.xn--p1ai/app -o /dev/null
probe_vpn 443
trap - ERR INT TERM
echo "READY: HAProxy external 443, Xray loopback 18443, Mini App TLS via 443. DNS unchanged."
echo "Xray rollback backup: $backup"
