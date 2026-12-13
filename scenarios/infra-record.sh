#!/usr/bin/env bash
# infra-record.sh NN-name: run scenario NN-name.sh and store its scrubbed output as NN-name.expected.txt
# (host replaced by yardlock.example.com, request/item ids by <id>, durations and digests left as printed).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
n=$1
"$(dirname "$0")/$n.sh" 2>&1 | scrub | tee "$(dirname "$0")/$n.expected.txt"
exit "${PIPESTATUS[0]}"
