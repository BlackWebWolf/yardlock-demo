"""Drive `yardlock mcp` over stdio like a coding agent would, and print a stable transcript.

usage: mcp_session.py <package-name> <version> <feed>   (env YARDLOCK_URL / YARDLOCK_TOKEN as for the CLI)
Exit 1 when the protocol answers are wrong. No third-party modules.
"""
import json, subprocess, sys

name, version, feed = sys.argv[1:4]
p = subprocess.Popen(["yardlock", "mcp", "--feed", feed], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
_id = 0


def rpc(method, params=None, notify=False):
    global _id
    msg = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        msg["params"] = params
    if not notify:
        _id += 1
        msg["id"] = _id
    p.stdin.write(json.dumps(msg) + "\n")
    p.stdin.flush()
    if notify:
        return None
    resp = json.loads(p.stdout.readline())
    assert resp["id"] == _id and "error" not in resp, resp
    return resp["result"]


def tool(tname, **args):
    r = rpc("tools/call", {"name": tname, "arguments": args})
    assert not r.get("isError"), r
    return r["structuredContent"]


def need(cond, msg):
    if not cond:
        print("FAIL:", msg, file=sys.stderr)
        p.kill()
        sys.exit(1)


init = rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                          "clientInfo": {"name": "demo-agent", "version": "0"}})
rpc("notifications/initialized", notify=True)
print("initialize:", init["serverInfo"]["name"], "protocol", init["protocolVersion"])
print("server instructions tell the agent to: check before installing, request with a reason, never work around a refusal")
need("check_version" in init["instructions"], "instructions missing")

tools = [t["name"] for t in rpc("tools/list")["tools"]]
print("tools:", ", ".join(sorted(tools)))
need({"check_version", "request_versions", "get_request", "list_approved_versions"} <= set(tools), "tools missing")
need(not any(t in tools for t in ("approve", "reject", "promote", "revoke")), "agents must not be able to decide")

print(f"\nagent> add npm {name}@{version}? check first (feed {feed})")
c = tool("check_version", format="npm", name=name, version=version, feed=feed)
print("check_version:", "installable" if c["installable"] else "not installable")
if not c["installable"]:
    print(f"agent> not approved: request it with a reason, hand the link to the user")
    r = tool("request_versions", items=[{"format": "npm", "name": name, "version": version}], feeds=[feed],
             reason=f"Demo scenario 15: agent adds {name}@{version} as a dependency of the web service")
    rid = r["id"]
    need(r.get("url", "").endswith(f"/requests/{rid}"), f"no request link in {r}")
    print("request_versions: filed; request link given to the user")
    g = tool("get_request", id=rid)
    need(g.get("id") == rid and len(g.get("items", [])) == 1, f"get_request {g}")
    print("get_request: the agent can poll the request (1 item)")
    print("RESULT request-filed", rid, file=sys.stderr)
else:
    print("agent> already approved: install it")
    print("RESULT installable", file=sys.stderr)
p.stdin.close()
p.wait(timeout=10)
