#!/usr/bin/env bash
# Capture a scenario's output as its .expected.txt: scenarios/_capture.sh 06-vulnerable-version
# Replaces ids with <id>, the stack's real host with yardlock.example.com, digests and times with placeholders.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
name=$1
host=${YARDLOCK_HOST%:*}
out=scenarios/$name.expected.txt
bash "scenarios/$name.sh" 2>&1 | sed -E \
	-e "s#${YARDLOCK_URL}#https://yardlock.example.com#g" -e "s#${YARDLOCK_HOST}#yardlock.example.com#g" -e "s#${host}#yardlock.example.com#g" \
	-e 's#(requests/)[0-9]+#\1<id>#g' -e 's#([Rr]equest[= ])[0-9]+#\1<id>#g' \
	-e 's#sha256:[0-9a-f]{64}#sha256:<digest>#g' \
	-e 's#(Generated|expiry) [0-9]{4}-[0-9]{2}-[0-9]{2}#\1 <date>#g' \
	-e 's#[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z#<time>#g' \
	-e '/level=warning|Container yardlock|^ *Network /d' >"$out"
if grep -q -F "$host" "$out"; then echo "stack host leaked into $out" >&2; exit 1; fi
echo "wrote $out"
