#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT HUP INT TERM

XRAY_DIR="$TMP_DIR/xray"
BIN_DIR="$TMP_DIR/bin"
RUNNER="$TMP_DIR/xray-subscription"
TEST_LOG="$TMP_DIR/xray.log"
TEST_TARGET_FILE="$TMP_DIR/probe-target"
LINK_ONE='vless://11111111-1111-1111-1111-111111111111@one.example:443#Manual%20one'
LINK_TWO='vless://22222222-2222-2222-2222-222222222222@two.example:443#Other%20server'

mkdir -p "$XRAY_DIR" "$BIN_DIR"
sed "s#XRAY_DIR='/etc/xray'#XRAY_DIR='$XRAY_DIR'#" "$ROOT_DIR/source/payload/xray-subscription" |
    awk '/^case "\$1" in$/ { exit } { print }' > "$RUNNER"
cat >> "$RUNNER" <<'EOF'
# The production parser is tested on OpenWrt. The fixture keeps this regression
# focused on scheduled manual-selection behavior on the local development host.
json_quote() {
    printf '"%s"' "$1"
}

decode_subscription() {
    cp "$1" "$2"
}

restart_xray() { return 0; }

HWID_MACHINE_FILE="$XRAY_DIR/test-machine-id"
printf '%s\n' '0123456789abcdef0123456789abcdef' > "$HWID_MACHINE_FILE"
printf '%s\n' "$$" > "$XRAY_DIR/subscription-run.pid"
update_subscription
EOF
chmod 755 "$RUNNER"

cat > "$BIN_DIR/curl" <<'EOF'
#!/bin/sh
out=''
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        *) shift ;;
    esac
done
if [ "$out" = '/dev/null' ]; then
    if [ "${TEST_FAIL_MANUAL:-0}" = 1 ] && [ "$(cat "$TEST_TARGET_FILE" 2>/dev/null)" = one ]; then
        exit 1
    fi
    printf '0.123'
elif [ -n "$out" ]; then
    printf '%s\n%s\n' "$TEST_LINK_ONE" "$TEST_LINK_TWO" > "$out"
else
    printf '0.123'
fi
EOF
cat > "$BIN_DIR/xray" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_LOG"
config=''
test_only=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        -config) config="$2"; shift 2 ;;
        -test) test_only=1; shift ;;
        *) shift ;;
    esac
done
if [ "$test_only" = 1 ]; then
    rm -f "$TEST_TARGET_FILE"
    exit 0
fi
if [ -n "$config" ]; then
    if grep -q 'one.example' "$config"; then
        printf one > "$TEST_TARGET_FILE"
    else
        printf other > "$TEST_TARGET_FILE"
    fi
fi
# A real proxy remains alive until the probe terminates it. Synchronize readiness
# with the mock listener instead of letting exited background jobs race later probes.
trap 'exit 0' TERM INT
while :; do sleep 1; done
EOF
cat > "$BIN_DIR/netstat" <<'EOF'
#!/bin/sh
printf 'tcp 0 0 127.0.0.1:10810 0.0.0.0:* LISTEN\n'
if [ -s "$TEST_TARGET_FILE" ]; then
    printf 'tcp 0 0 127.0.0.1:10811 0.0.0.0:* LISTEN\n'
fi
EOF
cat > "$BIN_DIR/uci" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 755 "$BIN_DIR/curl" "$BIN_DIR/xray" "$BIN_DIR/netstat" "$BIN_DIR/uci"

printf '%s\n' 'https://subscription.example/list' > "$XRAY_DIR/subscription-url.txt"
printf '%s\n%s\n' "$LINK_ONE" "$LINK_TWO" > "$XRAY_DIR/subscription-links.txt"
printf '%s\n' "$LINK_ONE" > "$XRAY_DIR/source.txt"
cat > "$XRAY_DIR/subscription-selection-state.txt" <<EOF
active_server=Manual%20one
latency_ms=123
selection_mode=manual
probed_at=2026-01-01T00:00:00+0000
EOF

set +e
PATH="$BIN_DIR:$PATH" TEST_LOG="$TEST_LOG" TEST_TARGET_FILE="$TEST_TARGET_FILE" TEST_LINK_ONE="$LINK_ONE" TEST_LINK_TWO="$LINK_TWO" \
    "$RUNNER" >/dev/null 2>&1
set -e

probes=$(grep -c '^run -config ' "$TEST_LOG" || true)
[ "$probes" -eq 1 ] || {
    echo "expected one probe for a healthy manually pinned server, got $probes" >&2
    exit 1
}

mode=$(sed -n 's/^selection_mode=//p' "$XRAY_DIR/subscription-selection-state.txt")
[ "$mode" = manual ] || {
    echo "manual selection was overwritten with mode '$mode'" >&2
    exit 1
}

cat > "$XRAY_DIR/subscription-selection-state.txt" <<EOF
active_server=Manual%20one
latency_ms=123
selection_mode=auto
selection_role=primary
probed_at=2026-01-01T00:00:00+0000
EOF

set +e
PATH="$BIN_DIR:$PATH" TEST_LOG="$TEST_LOG" TEST_TARGET_FILE="$TEST_TARGET_FILE" TEST_LINK_ONE="$LINK_ONE" TEST_LINK_TWO="$LINK_TWO" \
    "$RUNNER" >/dev/null 2>&1
set -e

probes=$(grep -c '^run -config ' "$TEST_LOG" || true)
[ "$probes" -eq 3 ] || {
    echo "expected the automatic mode to probe both servers, got $probes total probes" >&2
    exit 1
}

mode=$(sed -n 's/^selection_mode=//p' "$XRAY_DIR/subscription-selection-state.txt")
[ "$mode" = auto ] || {
    echo "automatic selection was stored as mode '$mode'" >&2
    exit 1
}

printf '%s\n' "$LINK_ONE" > "$XRAY_DIR/source.txt"
cat > "$XRAY_DIR/subscription-selection-state.txt" <<EOF
active_server=Manual%20one
latency_ms=123
selection_mode=manual
selection_role=manual
probed_at=2026-01-01T00:00:00+0000
EOF

set +e
PATH="$BIN_DIR:$PATH" TEST_LOG="$TEST_LOG" TEST_TARGET_FILE="$TEST_TARGET_FILE" TEST_LINK_ONE="$LINK_ONE" TEST_LINK_TWO="$LINK_TWO" TEST_FAIL_MANUAL=1 \
    "$RUNNER" >/dev/null 2>&1
set -e

probes=$(grep -c '^run -config ' "$TEST_LOG" || true)
[ "$probes" -eq 5 ] || {
    echo "expected a failed manual server to probe only the other server, got $probes total probes" >&2
    exit 1
}

mode=$(sed -n 's/^selection_mode=//p' "$XRAY_DIR/subscription-selection-state.txt")
[ "$mode" = manual ] || {
    echo "manual failover changed the selection mode to '$mode'" >&2
    exit 1
}
[ "$(cat "$XRAY_DIR/source.txt")" = "$LINK_TWO" ] || {
    echo 'manual failover did not activate the available replacement server' >&2
    exit 1
}

echo 'scheduled manual and automatic selection behavior is correct'
