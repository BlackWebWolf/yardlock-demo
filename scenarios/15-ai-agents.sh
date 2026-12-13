#!/usr/bin/env bash
# Scenario 15: a coding agent checks and requests dependencies through `yardlock mcp`.
#
# What it proves: `yardlock mcp` (Model Context Protocol over stdio) gives an agent the context it needs: the
# server instructions, check_version / list_approved_versions / get_request, and request_versions with a
# reason. There is no approve/reject/promote/revoke tool: agents are requesters, a person or the policy decides.
# The session below is a scripted JSON-RPC conversation (scenarios/agent/mcp_session.py) as dana, so it is
# the same bytes a real agent sends. `--read-only` removes request_versions.
#
# Agent configuration: scenarios/agent/mcp.json.example (.mcp.json for Claude Code; other clients take the same
# command, args and env); details: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/ai-agents.md
#
# Prerequisites: none beyond the stack. Versions rotate by run id (a package not yet requested is "requestable").
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"


ver=$(rotate 2.1.0 2.1.1 2.1.2 2.1.3)

step "Agent session as dana (feed sandbox): check, then request"
as dana python3 -I "$SCN_DIR/agent/mcp_session.py" ms "$ver" sandbox 2>"$DEMO_STATE/mcp.result" || { cat "$DEMO_STATE/mcp.result" >&2; fail "agent session failed"; }
grep -q '^RESULT' "$DEMO_STATE/mcp.result" || fail "agent session did not finish"

step "Read-only agent: no request tool"
printf '%s\n' \
 '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"demo-agent","version":"0"}}}' \
 '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
 | as dana yardlock mcp --feed sandbox --read-only | tail -1 | jget '"tools: " + ", ".join(sorted(t["name"] for t in d["result"]["tools"]))'
n=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"x","version":"0"}}}' \
 '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | as dana yardlock mcp --feed sandbox --read-only | tail -1 | jget 'sum(1 for t in d["result"]["tools"] if t["name"]=="request_versions")')
[ "$n" = 0 ] || fail "request_versions offered in read-only mode"

step "Agent configuration snippet (scenarios/agent/mcp.json.example)"
cat "$SCN_DIR/agent/mcp.json.example"

say
say "OK: agent checked, requested with a reason, cannot decide"
