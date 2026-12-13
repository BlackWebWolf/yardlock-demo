#!/usr/bin/env bash
# Scenario 16: request and decision events reach a webhook sink.
#
# What it proves: with a signed `webhook` sink configured, Yardlock posts request.needs_review when a person must
# decide and request.completed (who decided each item and why) when the request is settled; the local receiver
# (scripts/receiver, no external service) verifies the HMAC signature and replay window of every delivery.
#
# Prerequisites (stack side, NOT done by this script; docs/yardlock-prerequisites.md): the gateway and jobs worker need
# YARDLOCK_NOTIFY_SINKS_FILE pointing at a file like scripts/receiver/sinks.json.example (url
# http://host.docker.internal:9477/hook, secret demo-secret-not-for-production). That is a restart of
# the stack's gateway+jobs, so without it this script exits 77. The receiver itself is started here.
# Versions: ms rotates by run id (fresh request each run); lodash 4.17.20 always needs review.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

port=${RECEIVER_PORT:-9477}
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

step "A clean package: policy decides, the team hears request.completed"
id=$(req_id alice npm ms "$ver" sandbox "demo scenario 16: clean package")
wait_decided alice "$id" >/dev/null
want request.completed "$id"
events | jget '[e for e in d if e.get("request_id")=='"$id"' and e["kind"]=="request.completed"][0]["items"][0]["decided_by"]' | sed 's/^/decided_by: /'
say "request.completed received, signature valid"

step "A vulnerable package: a person must decide, approvers hear request.needs_review"
id=$(req_id alice npm lodash 4.17.20 sandbox "demo scenario 16: needs a human")
wait_decided alice "$id" >/dev/null
want request.needs_review "$id"
say "request.needs_review received, signature valid"

step "Events seen by the receiver"
events | jget '"\n".join(sorted({e["kind"] + " (signature_valid=" + str(e["signature_valid"]).lower() + ")" for e in d if e.get("request_id") in ('"$id"',)}))'
say
say "OK: signed events for needs_review and completed reached the local receiver"
