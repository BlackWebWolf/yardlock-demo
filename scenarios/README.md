# Scenarios

Each scenario is `NN-name.sh` plus `NN-name.expected.txt` (trimmed output, request ids as `<id>`, the stack's host as
`yardlock.example.com`). A script prints what it proves in its header, is safe to re-run, and exits non-zero on a
wrong result. Exit code **77** is only a guard: a documented stack prerequisite (the shadow feed `adopt`, the
notification sink file) is missing, not a failure. Written for Yardlock 0.3.0: requests name `--target` (a bare
`--feed X` now goes through the promotion chain to prod), and the local stack runs with `policy/feeds.yaml` and
`policy/policy.yaml`. Run one with `make scenario-NN`; `scenarios/_capture.sh NN-name` regenerates its expected file.

Scenarios 3-5 and 8-13 in short (details in each script's header); 1, 2, 6, 7 and 14-16 in the second table:

| # | Scenario | What it proves |
|---|---|---|
| 3 | `03-enforce.sh` | A new npm dependency is refused with a request link; `why` explains; alice requests with `--target staging` (chain sandbox > staging); self-approval refused; bob approves the staging step; install works |
| 4 | `04-promotion.sh` | One request for prod walks sandbox -> staging -> prod, decided step by step (bob, then carol), four-eyes on every step, no feed skipped; then `promote --format/--package/--version` by approvers (`promotes_from` enforced, grace as second approver) |
| 5 | `05-release-age.sh` | A request for prod passes sandbox (no gate), then a release younger than 7 days is held in staging with prod waiting behind it; nobody can waive the hold (exits 3 if no fresh release is found) |
| 8 | `08-go.sh` | `go build` through GOPROXY with GOAUTH (config from `yardlock setup go`), go.sum via the sumdb pass-through, unapproved version refused |
| 9 | `09-terraform.sh` | Providers via network_mirror, module via the module registry, unapproved provider/module refused |
| 10 | `10-helm.sh` | Chart repo alias and OCI chart through Yardlock; trivy-config findings send both charts to review and bob decides with a reason (the scan summary, the `helm-image` inventory and the decision are printed); unapproved chart versions refused |
| 11 | `11-oci.sh` | Approval is of a digest: the approved digest pulls, other tags/digests are refused. With the stack's optional upstream registry (compose profile `upstream`; the gateway must also allow it, see prerequisites) the script moves a tag upstream for real; otherwise a never-approved busybox tag stands in |
| 12 | `12-kubernetes.sh` | kind + containerd without Docker Hub fallback, Kyverno admits only digest-pinned images from the namespace's feed |
| 13 | `13-incident.sh` | dana revokes a version (requested with `--target sandbox`); the next clean install fails; `why` shows the revocation; `where-used` shows who pulled it |

| # | Scenario | What it proves | Prerequisites | Versions rotate |
|---|---|---|---|---|
| 1 | `01-shadow-mode.sh` | A shadow feed (`adopt`) serves unapproved packages (builds keep working) while `shadow-report` lists what enforce would block; the enforce feed refuses the same fetch | Feed `adopt` with `mode: shadow` (`feeds apply` of `policy/feeds.yaml`, no restart since 0.3.0; exits 77 as a guard if absent) | No (any unapproved version; report window 1h) |
| 2 | `02-seed.sh` | `yardlock seed --target staging` prints a plan (dry run), then files one seed request; as alice (`yardlock-seeders`) the seed gate auto-approves clean, aged versions sandbox then staging, no approver | Policy with `feeds.staging.seed: {groups: [yardlock-seeders]}` (`policy/policy.yaml`); `SEED_GATE=0` accepts a stack without the gate | No (new request per run; fixture repo `scenarios/fixtures/seed-repo`, `SEED_REPO=.` for the whole demo) |
| 6 | `06-vulnerable-version.sh` | OSV/trivy findings: critical -> rejected by policy, high -> needs review; findings from `status --findings` and the request page of the web UI; a repeat request joins the open review (0.3.0) instead of hanging | osv + trivy checks (local default) | No (minimist 0.0.8, lodash 4.17.20: the finding belongs to the version) |
| 7 | `07-malware-heuristics.sh` | npm-heuristics: an install script alone (core-js) is medium and approves; a high finding (dotenv reads `.env` files, `npm-sensitive-file`) -> review; a clean package approves | npm-heuristics check (local default) | core-js version by run id; dotenv 16.4.5 fixed (do not approve it in sandbox) |
| 14 | `14-compliance.sh` | As eve: CycloneDX 1.6 SBOM per feed with decision evidence, changes report, audit chain verified, anchor written and verified (`--anchors`) | Local stack (audit role as compose service); run scenarios 6/7 first for history | Not needed (read-only plus an append-only anchor) |
| 15 | `15-ai-agents.sh` | `yardlock mcp` scripted JSON-RPC session as dana: initialize, tools/list, check_version (`state`, `decided`, `next_action`), request_versions with `target`, get_request; read-only mode drops the request tool; config in `scenarios/agent/mcp.json.example` | None | First unrequested `semver` version |
| 16 | `16-notifications.sh` | Signed webhook events (`request.needs_review`, `request.decided`, `request.completed`) reach the local receiver (`scripts/receiver`, started and stopped by the script), signature and replay window verified; one completed by policy, one rejected by bob | Sink file with `scripts/receiver/sinks.json.example` as `YARDLOCK_NOTIFY_SINKS_FILE` (local stack: `.state/sinks.json`); exits 77 as a guard if absent | ms version by run id; lodash 4.17.19 (a human rejection repeats) |

## How versions rotate

Scenarios that need a "new" version pick one from a short list by `run_id` (`scripts/lib.sh`: the id is a timestamp
saved in `.state/run-id`, so it changes after `make reset`/deleting `.state`). Findings and install scripts are
properties of a version, so scenarios 6 and 7 use fixed versions and rely on the policy deciding the same way each
time. The scan worker runs one scan at a time (low-RAM profile; large OCI/Helm versions use a second lane since 0.3.0): a
request may wait minutes behind other work, so the scripts poll up to 15 minutes.

What Yardlock 0.3.0 fixed and what is still open is in `docs/yardlock-prerequisites.md`.
