#!/usr/bin/env bash
# Scenario 16: request and decision events reach a webhook sink.
#
# What it proves: with a signed `webhook` sink configured, Yardlock posts request.needs_review when a person must
# decide, request.decided per item and request.completed (who decided each item and why) when the request is
# settled; the local receiver (scripts/receiver, no external service) verifies the HMAC signature and replay
# window of every delivery. Two requests: a clean package (the policy decides, request.completed says "by policy")
# and a vulnerable one that bob (a sandbox approver) rejects (needs_review, then decided and completed by bob).
#
# Prerequisites: the stack's gateway and jobs worker have YARDLOCK_NOTIFY_SINKS_FILE pointing at
# scripts/receiver/sinks.json.example (url http://host.docker.internal:9477/hook, secret
# demo-secret-not-for-production); the local stack mounts `.state/sinks.json` for this since yardlock 0.3.0.
# Without it the script exits 77 (guard). The receiver is started here and stopped at the end (set
# KEEP_RECEIVER=1 to leave it running).
# Versions: ms rotates by run id (fresh request each run); lodash 4.17.19 (high findings) always needs review, and
# a human rejection is repeatable (0.3.0: a rejected version goes back to review, never auto-approves).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

port=${RECEIVER_PORT:-9477}
trap '[ "${KEEP_RECEIVER:-0}" = 1 ] || "$SCN_DIR/../scripts/receiver/receiver.sh" stop 2>/dev/null' EXIT
ver=$(rotate 2.1.0 2.1.1 2.1.2 2.1.3)

step "Is a notification sink configured on the gateway?"
gw=$(stack ps -q gateway 2>/dev/null | head -1)
docker inspect "$gw" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null | grep -q '^YARDLOCK_NOTIFY_SINKS_FILE=' \
	|| prereq "YARDLOCK_NOTIFY_SINKS_FILE is not set on the gateway (sink -> http://host.docker.internal:$port/hook)"
say "YARDLOCK_NOTIFY_SINKS_FILE is set"

step "Start the local receiver"
"$SCN_DIR/../scripts/receiver/receiver.sh" start
events() { curl -fs "http://127.0.0.1:$port/events"; }
want() { # <kind> <request id>: wait for an event
	for _ in $(seq 60); do
		events | jget 'any(e["kind"]=="'"$1"'" and e.get("request_id")=='"$2"' and e["signature_valid"] for e in d)' | grep -q True && return 0
		sleep 2
	done
	fail "no signed $1 event for request $2 reached the receiver"
}

req_to() { as "$1" yardlock request pkg npm "$3" "$4" --feed "$2" --target "$2" --reason "$5" --json | jget 'd[0]["id"]'; }

step "A clean package: policy decides, the team hears request.completed"
id=$(req_to alice sandbox ms "$ver" "demo scenario 16: clean package")
wait_decided alice "$id" >/dev/null
want request.completed "$id"
events | jget '[e for e in d if e.get("request_id")=='"$id"' and e["kind"]=="request.completed"][0]["items"][0]["decided_by"]' | sed 's/^/decided_by: /'
say "request.completed received, signature valid"

step "A vulnerable package: a person must decide, approvers hear request.needs_review"
id=$(req_to alice sandbox lodash 4.17.19 "demo scenario 16: needs a human")
wait_decided alice "$id" >/dev/null
want request.needs_review "$id"
say "request.needs_review received, signature valid"

step "bob (sandbox approver) rejects it: request.decided and request.completed follow"
as bob yardlock reject "$id" --reason "demo scenario 16: high severity findings, use a patched lodash" >/dev/null
want request.decided "$id"
want request.completed "$id"
events | jget '[e for e in d if e.get("request_id")=='"$id"' and e["kind"]=="request.completed"][0]["items"][0]["decided_by"]' | sed -E 's/^/decided_by: /; s/@.*/@example.com/'

step "Events seen by the receiver for this request"
events | jget '"\n".join(sorted({e["kind"] + " (signature_valid=" + str(e["signature_valid"]).lower() + ")" for e in d if e.get("request_id")=='"$id"'}))'
say
say "OK: signed events for needs_review, decided and completed reached the local receiver"
