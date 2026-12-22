#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT HUP INT TERM

RUNNER="$TMP_DIR/xray-subscription"
CRON_FILE="$TMP_DIR/root.cron"
SCHEDULE_FILE="$TMP_DIR/schedule"

sed \
    -e "s#XRAY_DIR='/etc/xray'#XRAY_DIR='$TMP_DIR/xray'#" \
    -e "s#CRON_FILE='/etc/crontabs/root'#CRON_FILE='$CRON_FILE'#" \
    "$ROOT_DIR/source/payload/xray-subscription" |
    awk '/^case "\$1" in$/ { exit } { print }' > "$RUNNER"

cat >> "$RUNNER" <<EOF
CRON_FILE='$CRON_FILE'
SCHEDULE_FILE='$SCHEDULE_FILE'
printf '%s\\n' '*/3 * * * * /usr/libexec/xray-subscription health-check # xray-subscription-health' > '$CRON_FILE'
printf '%s\\n' '10m' > '$SCHEDULE_FILE'
configure_cron
EOF
chmod 755 "$RUNNER"
"$RUNNER" >/dev/null

[ "$(cat "$SCHEDULE_FILE")" = '10m' ] || {
    echo '10-minute schedule was not saved' >&2
    exit 1
}
[ "$(wc -l < "$CRON_FILE" | tr -d ' ')" = 2 ] || {
    echo 'unexpected extra cron entries remain' >&2
    exit 1
}
grep -Fqx '*/10 * * * * /usr/libexec/xray-subscription update # xray-subscription' "$CRON_FILE" || {
    echo '10-minute update cron entry is missing' >&2
    exit 1
}
grep -Fqx '* * * * * /usr/libexec/xray-subscription watchdog > /tmp/xray-subscription-watchdog.log 2>&1 # xray-subscription-health' "$CRON_FILE"

cat >> "$RUNNER" <<EOF
printf '%s\\n' '6' > '$SCHEDULE_FILE'
configure_cron
EOF
"$RUNNER" >/dev/null
[ "$(cat "$SCHEDULE_FILE")" = '6h' ] || {
    echo 'legacy six-hour schedule was not normalized' >&2
    exit 1
}

echo 'schedule cron entries are correct'
