#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
awk '/^case "\$1" in$/ { exit } { print }' "$ROOT/source/payload/xray-subscription" > "$WORK/library"
cat > "$WORK/runner" <<'EOF'
#!/bin/sh
. "$1/library"
LOCK_DIR="$1/lock"
RUN_FILE="$1/pid"
work_dir=$1
task() {
    printf '%s\n' "$$" >> "$work_dir/executions"
    touch "$work_dir/started"
    while [ ! -f "$work_dir/release" ]; do sleep 0.1; done
}
run_task task
EOF
sh "$WORK/runner" "$WORK" > "$WORK/first.log" 2>&1 &
first_pid=$!
attempt=0
while [ ! -f "$WORK/started" ]; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 50 ] || { kill "$first_pid"; exit 1; }
    sleep 0.1
done
if sh "$WORK/runner" "$WORK" > "$WORK/second.log" 2>&1; then
    echo 'Concurrent task was incorrectly reported as successful' >&2
    exit 1
fi
[ "$(wc -l < "$WORK/executions" | tr -d ' ')" -eq 1 ]
grep -q 'already running' "$WORK/second.log"
touch "$WORK/release"
wait "$first_pid"
test ! -d "$WORK/lock"
test ! -e "$WORK/pid"
sh "$WORK/runner" "$WORK" >/dev/null
[ "$(wc -l < "$WORK/executions" | tr -d ' ')" -eq 2 ]
echo 'Concurrent tasks are serialized; lock and PID are cleaned up: PASS'
