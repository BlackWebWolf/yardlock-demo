#!/usr/bin/env bash
# Render client configuration for one persona and feed into .state/client/<persona>-<feed>/ (untracked, mode 0700).
# Usage: client-config/render.sh <persona> <feed>
# Tokens only ever land in .state; templates in client-config/templates hold placeholders.
. "$(dirname "$0")/../scripts/lib.sh"
persona=${1:?usage: render.sh <persona> <feed>}; feed=${2:?usage: render.sh <persona> <feed>}
out="$DEMO_STATE/client/$persona-$feed"
mkdir -p "$out"; chmod 0700 "$DEMO_STATE/client" "$out"
umask 077
token "$persona" >"$out/token"; [ -s "$out/token" ] || die "no token for $persona"
for t in "$DEMO_DIR"/client-config/templates/*.tmpl; do
	name=$(basename "$t" .tmpl)
	sed -e "s|@URL@|$YARDLOCK_URL|g" -e "s|@HOST@|$YARDLOCK_HOST|g" -e "s|@FEED@|$feed|g" \
	    -e "s|@DIR@|$out|g" -e "s|@CA@|${YARDLOCK_CA:-}|g" "$t" |
	while IFS= read -r line; do printf '%s\n' "${line//@TOKEN@/$(cat "$out/token")}"; done >"$out/$name"
	case $name in *.sh|goauth) chmod 0700 "$out/$name" ;; esac
done
log "rendered $out"
