#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
awk '/^case "\$1" in$/ { exit } { print }' "$ROOT/source/payload/xray-subscription" > "$WORK/library"
. "$WORK/library"
XRAY_DIR="$WORK/xray"
mkdir -p "$XRAY_DIR"
SOURCE_FILE="$XRAY_DIR/source.txt"
CONFIG_FILE="$XRAY_DIR/config.json"
LINKS_FILE="$XRAY_DIR/links"
FALLBACK_FILE="$XRAY_DIR/reserves"
PINGS_FILE="$XRAY_DIR/pings"
HEALTH_FILE="$XRAY_DIR/health"
SELECTION_FILE="$XRAY_DIR/selection"
DIRECT_FILE="$XRAY_DIR/direct-state"
FAIL_OPEN_FILE="$XRAY_DIR/fail-open"
NEXT_RECOVERY_FILE="$XRAY_DIR/recovery-time"
EVENT_LOG="$XRAY_DIR/events"
RUN_FILE="$XRAY_DIR/run"
LINK='vless://11111111-1111-1111-1111-111111111111@example.test:443#Pinned'
printf '%s\n' "$LINK" > "$SOURCE_FILE"
printf '%s\n' "$LINK" > "$LINKS_FILE"
printf 'selection_mode=manual\nactive_server=Pinned\n' > "$SELECTION_FILE"
printf '{"old_vpn":true}\n' > "$CONFIG_FILE"
RESTARTS=0
probe_link() { return 1; }
xray() { return 0; }
port_ready() { return 0; }
restart_xray() { RESTARTS=$((RESTARTS + 1)); }
if select_best manual >/dev/null; then
    echo 'A failed VPN was reported as working' >&2
    exit 1
fi
test -s "$DIRECT_FILE"
grep -q '"protocol": "freedom"' "$CONFIG_FILE"
[ "$(cat "$SOURCE_FILE")" = "$LINK" ]
[ "$RESTARTS" -eq 1 ]
if select_best manual >/dev/null; then exit 1; fi
[ "$RESTARTS" -eq 1 ]

probe_link() { printf 123; }
render_vless_config() { printf '{"vpn":true}\n' > "$2"; }
health_check nested >/dev/null
test ! -e "$DIRECT_FILE"
grep -q '"vpn":true' "$CONFIG_FILE"
grep -q '^selection_mode=manual$' "$SELECTION_FILE"
[ "$RESTARTS" -eq 2 ]

printf 'off\n' > "$FAIL_OPEN_FILE"
probe_link() { return 1; }
if select_best manual >/dev/null; then exit 1; fi
test ! -e "$DIRECT_FILE"
[ "$RESTARTS" -eq 2 ]

printf 'on\n' > "$FAIL_OPEN_FILE"
enable_direct_fallback >/dev/null
printf 'off\n' > "$FAIL_OPEN_FILE"
configure_traffic_policy
test ! -e "$DIRECT_FILE"
grep -q '"protocol": "blackhole"' "$CONFIG_FILE"
echo 'Changing direct mode to blocking takes effect immediately: PASS'

URL_FILE="$XRAY_DIR/url"
STATE_FILE="$XRAY_DIR/state"
printf 'https://subscription.example.test/list\n' > "$URL_FILE"
printf 'on\n' > "$FAIL_OPEN_FILE"
subscription_hwid() { printf 'valid-router-id'; }
curl() { return 22; }
if update_subscription >/dev/null 2>&1; then
    echo 'A failed subscription download was reported as successful' >&2
    exit 1
fi
test -s "$DIRECT_FILE"
[ "$(cat "$SOURCE_FILE")" = "$LINK" ]
echo 'Expired/unreachable subscription still checks cached VPN and enables direct: PASS'
PROBE_CALLS="$WORK/probe-calls"
probe_link() { printf 'probe\n' >> "$PROBE_CALLS"; return 1; }
watchdog >/dev/null
test ! -e "$PROBE_CALLS"
printf '0\n' > "$NEXT_RECOVERY_FILE"
if watchdog >/dev/null; then exit 1; fi
test -s "$PROBE_CALLS"
echo 'Direct mode recovery checks are throttled: PASS'
echo 'All VPNs down -> direct once -> VPN recovery; blocking option: PASS'
