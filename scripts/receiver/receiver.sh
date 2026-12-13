#!/usr/bin/env bash
# start|stop|status|clear for the local webhook receiver (scripts/receiver/receiver.mjs, runs on the host with node).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
dir=$DEMO_STATE/receiver; mkdir -p "$dir"
export RECEIVER_PORT=${RECEIVER_PORT:-9477} RECEIVER_LOG="$dir/events.ndjson"
export RECEIVER_SECRET=${RECEIVER_SECRET:-demo-secret-not-for-production}
up() { curl -fs "http://127.0.0.1:$RECEIVER_PORT/healthz" >/dev/null 2>&1; }
case ${1:-status} in
start)
	up && { log "receiver already running on :$RECEIVER_PORT"; exit 0; }
	command -v node >/dev/null || die "node is required for the receiver"
	nohup node "$(dirname "${BASH_SOURCE[0]}")/receiver.mjs" >"$dir/receiver.log" 2>&1 &
	echo $! >"$dir/pid"
	for _ in $(seq 20); do up && { log "receiver started on :$RECEIVER_PORT (pid $(cat "$dir/pid"))"; exit 0; }; sleep 0.25; done
	die "receiver did not start; see $dir/receiver.log" ;;
stop) [ -f "$dir/pid" ] && kill "$(cat "$dir/pid")" 2>/dev/null || true; rm -f "$dir/pid"; log "receiver stopped" ;;
clear) : >"$RECEIVER_LOG" ;;
status) up && echo running || { echo stopped; exit 1; } ;;
*) die "usage: receiver.sh start|stop|status|clear" ;;
esac
