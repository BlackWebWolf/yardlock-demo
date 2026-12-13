#!/usr/bin/env bash
# Fetch the pinned CLI tools through Yardlock's raw format and verify them.
# Usage: fetch.sh [feed]   (needs YARDLOCK_URL and YARDLOCK_TOKEN; scripts/bootstrap-apps.sh sets both)
# Docs: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/raw.md
# Two checks: ?sha256= makes the gateway refuse a different pinned digest (409); sha256sum -c re-checks locally.
set -euo pipefail
cd "$(dirname "$0")"
feed=${1:-${YARDLOCK_FEED:-sandbox}}
: "${YARDLOCK_URL:?}" "${YARDLOCK_TOKEN:?}"
arch=$(uname -m); case $arch in x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; esac
# The tool runs on a Linux container/CI runner; fetch the Linux build for this CPU architecture.
mkdir -p bin
grep -v '^#' tools.lock | while IFS='|' read -r tool pkg ver file sum; do
	[ "$file" = "$tool-linux-$arch" ] || continue
	out=bin/$file
	if [ -f "$out" ] && echo "$sum  $out" | shasum -a 256 -c - >/dev/null 2>&1; then
		echo "$out: already present and verified"; continue
	fi
	curl -fsSL ${CURL_CA_BUNDLE:+--cacert "$CURL_CA_BUNDLE"} -H "Authorization: Bearer $YARDLOCK_TOKEN" \
		-o "$out" "$YARDLOCK_URL/$feed/raw/$pkg/$ver/$file?sha256=$sum"
	echo "$sum  $out" | shasum -a 256 -c -
	chmod +x "$out"
done
