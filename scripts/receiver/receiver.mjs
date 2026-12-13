// Tiny local webhook receiver for Yardlock notification sinks (scenario 16). Node stdlib only, no dependencies.
//
//   POST /hook      accepts a `webhook` sink delivery, verifies X-Yardlock-Signature (HMAC-SHA256 of
//                   "<timestamp>.<body>", sha256=<hex>) and the 5 minute replay window, stores the event, answers 204
//   GET  /events    the stored events as JSON (newest last), each with "signature_valid"
//   GET  /healthz   ok
//
// Env: RECEIVER_PORT (default 9477), RECEIVER_SECRET (the sink's `secret`, default demo-secret-not-for-production),
//      RECEIVER_LOG (JSON lines file, default ./receiver-events.ndjson). Listens on all interfaces so the gateway
//      container can reach it (host.docker.internal); it only ever receives signed demo events.
import http from "node:http";
import crypto from "node:crypto";
import fs from "node:fs";

const port = Number(process.env.RECEIVER_PORT || 9477);
const secret = process.env.RECEIVER_SECRET || "demo-secret-not-for-production";
const logFile = process.env.RECEIVER_LOG || "receiver-events.ndjson";
const seen = new Set(); // events are delivered at least once: deduplicate on id
const events = fs.existsSync(logFile)
  ? fs.readFileSync(logFile, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l))
  : [];
events.forEach((e) => seen.add(e.id));

function verify(body, sig, ts) {
  const sec = Number(ts);
  if (!Number.isFinite(sec) || Math.abs(Date.now() / 1000 - sec) > 300) return false;
  const want = "sha256=" + crypto.createHmac("sha256", secret).update(`${ts}.`).update(body).digest("hex");
  const a = Buffer.from(want), b = Buffer.from(String(sig || ""));
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

http
  .createServer((req, res) => {
    if (req.method === "GET" && req.url === "/healthz") return res.end("ok\n");
    if (req.method === "GET" && req.url === "/events") {
      res.setHeader("content-type", "application/json");
      return res.end(JSON.stringify(events));
    }
    if (req.method === "POST" && req.url === "/hook") {
      const chunks = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        const body = Buffer.concat(chunks);
        const valid = verify(body, req.headers["x-yardlock-signature"], req.headers["x-yardlock-timestamp"]);
        if (!valid) {
          res.statusCode = 401; // 4xx (not 408/429) stops Yardlock's retries
          return res.end("bad signature\n");
        }
        let ev;
        try { ev = JSON.parse(body.toString()); } catch { res.statusCode = 400; return res.end("bad json\n"); }
        if (!seen.has(ev.id)) {
          seen.add(ev.id);
          ev.signature_valid = true;
          events.push(ev);
          fs.appendFileSync(logFile, JSON.stringify(ev) + "\n");
          console.log(`${ev.kind} ${ev.request_id ?? ""} ${ev.title ?? ""}`);
        }
        res.statusCode = 204;
        res.end();
      });
      return;
    }
    res.statusCode = 404;
    res.end();
  })
  .listen(port, "0.0.0.0", () => console.log(`receiver on :${port}`));
