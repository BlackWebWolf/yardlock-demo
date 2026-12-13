# Scenarios

Each scenario is `NN-name.sh` plus `NN-name.expected.txt` (trimmed output, request ids as `<id>`, the stack's host as
`yardlock.example.com`). A script prints what it proves in its header, is safe to re-run, and exits non-zero on a
wrong result. Exit code **77** means a documented stack prerequisite is missing, not a failure.
Run one with `make scenario-NN`; `scenarios/_capture.sh NN-name` regenerates its expected file.

Scenarios 1, 2, 6, 7 and 14-16 are detailed below. The others, in short (details in each script's header):

| # | Scenario | What it proves |
|---|---|---|
| 3 | `03-enforce.sh` | A new npm dependency is refused with a request link; `why` explains; self-approval refused; bob approves; install works |
| 4 | `04-promotion.sh` | sandbox -> staging -> prod; skipping staging refused (`promotes_from`); approver groups and self-approval enforced |
| 5 | `05-release-age.sh` | A release younger than 7 days is held in staging/prod and nobody can waive the hold (exits 3 if no fresh release is found) |
| 8 | `08-go.sh` | `go build` through GOPROXY with GOAUTH, go.sum via the sumdb pass-through, unapproved version refused |
| 9 | `09-terraform.sh` | Providers via network_mirror, module via the module registry, unapproved provider/module refused |
| 10 | `10-helm.sh` | Chart repo alias and OCI chart through Yardlock, unapproved chart versions refused |
| 11 | `11-oci.sh` | Approval is of a digest: the approved digest pulls, other tags/digests are refused |
| 12 | `12-kubernetes.sh` | kind + containerd without Docker Hub fallback, Kyverno admits only digest-pinned images from the namespace's feed |
| 13 | `13-incident.sh` | dana revokes a version; the next clean install fails; `where-used` shows who pulled it |

| # | Scenario | What it proves | Prerequisites | Versions rotate |
|---|---|---|---|---|
| 1 | `01-shadow-mode.sh` | A shadow feed serves unapproved packages (builds keep working) while `shadow-report` lists what enforce would block; the enforce feed refuses the same fetch | Feed `adopt` in shadow mode: `YARDLOCK_FEED_MODES=adopt=shadow` on gateway and jobs (restart). Exits 77 until then | No (any unapproved version; report window 1h) |
| 2 | `02-seed.sh` | `yardlock seed` prints a plan (dry run), then files one seed request for the baseline of a repo | None to run. For auto-approval of clean aged versions a policy seed gate (`SEED_GATE=1`) | No (new request per run; fixture repo `scenarios/fixtures/seed-repo`, `SEED_REPO=.` for the whole demo) |
| 6 | `06-vulnerable-version.sh` | OSV/trivy findings: critical -> rejected by policy, high -> needs review; findings in `status --json` and the request page of the web UI | osv + trivy checks (local default) | No (minimist 0.0.8, lodash 4.17.20: the finding belongs to the version) |
| 7 | `07-malware-heuristics.sh` | npm-heuristics flags `npm-install-script` (core-js postinstall) -> review; a clean package auto-approves | npm-heuristics check (local default) | core-js version by run id |
| 14 | `14-compliance.sh` | As eve: CycloneDX 1.6 SBOM per feed with decision evidence, changes report, audit chain verified, anchor written and verified (`--anchors`) | Local stack (audit role as compose service); run scenarios 6/7 first for history | Not needed (read-only plus an append-only anchor) |
| 15 | `15-ai-agents.sh` | `yardlock mcp` scripted JSON-RPC session as dana: initialize, tools/list, check_version, request_versions, get_request; read-only mode drops the request tool; config in `scenarios/agent/mcp.json.example` | None | ms version by run id |
| 16 | `16-notifications.sh` | Signed webhook events (`request.needs_review`, `request.completed`) reach the local receiver (`scripts/receiver`), signature and replay window verified | `YARDLOCK_NOTIFY_SINKS_FILE` on gateway and jobs with `scripts/receiver/sinks.json.example` (restart). Exits 77 until then | ms version by run id |

## How versions rotate

Scenarios that need a "new" version pick one from a short list by `run_id` (`scripts/lib.sh`: the id is a timestamp
saved in `.state/run-id`, so it changes after `make reset`/deleting `.state`). Findings and install scripts are
properties of a version, so scenarios 6 and 7 use fixed versions and rely on the policy deciding the same way each
time. The scan worker runs one scan at a time (low-RAM profile): a request may wait minutes behind other work, so
the scripts poll up to 15 minutes.

Prerequisites that need the stack restarted are listed in `docs/yardlock-prerequisites.md` (section "agent 5").
