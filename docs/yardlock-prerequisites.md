
## agent 1 (apps + client config): gaps found

- `yardlock request <Dockerfile>` cannot be used when the FROM line names the Yardlock registry (the demo's
  `FROM ${REGISTRY}/${FEED}/...@sha256:...`): the parser treats the Yardlock host as an upstream registry and the
  server answers `400 invalid request`. A Dockerfile that is already rewritten to the gateway should be accepted
  (strip `<own host>/<feed>/`), or `request` should take `--registry-prefix`. Workaround: `request pkg oci
  docker.io/library/<name> sha256:<digest>`.
- `yardlock request pkg oci node 22-alpine` answers a bare `invalid request`; the server log says `invalid
  repository name "node"` (needs `docker.io/library/node`) and only digests are accepted as versions in the working
  call. The CLI should canonicalise the name and print the server's reason.
- Error bodies of `400 invalid` hide the reason (`invalid request`); the reason is only in the gateway log.
- npm: `npm-heuristics=warn` sends mainstream packages (`body-parser`, `@types/node`, `@types/express`, ...) to
  `needs_review` in the sandbox feed, so a plain express app cannot be bootstrapped hands-free. Either the
  heuristics need tuning for these (what raised the warning is not visible in `yardlock status`/`why` output), or the
  demo needs an approver step (scenario 3).
- Docker daemon trust: the build container cannot reach the local stack by its host name (resolves to loopback);
  `docker build --network host` is needed on Colima. A documented `yardlock setup docker` would help.

## agent 5 (scenarios 1, 2, 6, 7, 14, 15, 16)

Needed on the stack for the scenarios that cannot run against the stack as started. All are server configuration;
none of them was applied (the shared stack is not restarted by the scenario work).

- **Scenario 1 (shadow mode)**: a feed in shadow mode. `policy/feeds.yaml` defines `adopt` with `mode: shadow`, but the
  feed's mode is read at gateway start to build the shadow adapters, and the local stack mounts its own
  `deploy/local/feeds.yaml`. Needed: `YARDLOCK_FEED_MODES=adopt=shadow` (or the feeds file with `adopt`) on gateway and
  jobs, i.e. a gateway+jobs restart. The script exits 77 until `feeds show` lists `adopt` and a fetch through it
  returns 200. `yardlock shadow-report` is a server command (reads the DB), so it runs through `operator`, not as a
  persona.
- **Scenario 2 (seed gate)**: `deploy/local/` uses `examples/policy/standard.yaml`, whose seed gate
  (`feeds.<feed>.seed: {groups, until}`) is commented out, so seed requests wait for a human. The script still passes
  (plan, filing, per-item scan results); with `SEED_GATE=1` it requires auto-approval. Needed: a policy with
  `feeds.staging.seed` (the demo's `policy/policy.yaml` has the snippet) and a persona in the seeders group; devidp
  has no `yardlock-seeders` group today, so use `until:` only. Even then items auto-approve only after the 7d
  release-age gate, which fresh test packages cannot meet: use old, stable versions (the fixture does).
- **Scenario 16 (notifications)**: a sink needs `YARDLOCK_NOTIFY_SINKS_FILE` on gateway and jobs. The local compose
  has no setting or mount for it. Needed in `deploy/local/compose.yaml`: mount `${YARDLOCK_LOCAL_STATE_DIR}/sinks.json`
  and set the variable on gateway and jobs (same pattern as `checks.yaml`); copy
  `scripts/receiver/sinks.json.example` there. The sink URL is `http://host.docker.internal:9477/hook` (plain HTTP to
  the host; Linux needs `extra_hosts: host.docker.internal:host-gateway`). Restart gateway and jobs.
- Gaps seen:
  - `yardlock status` shows only the count and summary of findings, not the findings; the full list (id, severity,
    location) is only in `status --json` (`scans[].findings`) and the web UI. A `--findings` flag would help demos.
  - `yardlock request --json` returns a JSON array (one request per feed group), `status --json` an object.
  - Requesting an already-decided version creates a new version row and rescans it (a re-run of a rejected version
    sits in the scan queue again), so re-runs wait as long as a first run when the scan worker is busy
    (concurrency 1; a big OCI/Helm scan blocks every npm scan behind it for minutes).
  - The seed plan files `staging` only; the dry-run output does not say that prod needs a second promote.
  - `yardlock mcp` `check_version` returns `state: requestable` the first time and `pending` after a request, but
    `installable: false` for both; fine for agents, awkward to assert on.
  - The scan worker log shows trivy failing on images with `file exists` (staging dir collision) under concurrent
    OCI work from other clients.

## cluster enforcement (agent 3: cluster/, scenario 12)

- Node pulls cannot use the Docker Hub path anonymously-with-credentials: containerd's `hosts.toml` cannot carry
  credentials, so the demo uses an `imagePullSecret` per namespace (created by `cluster/up.sh` from `token alice`).
  A first-class way to give nodes a per-cluster token (or `YARDLOCK_OCI_ANONYMOUS_PULL` scoped to a source CIDR /
  one feed) would let `docker.io` mirror entries work for pods that do not carry a secret.
- Without `YARDLOCK_OCI_DEFAULT_FEED`, a node pull of `docker.io/library/nginx` reaches Yardlock and fails with 401
  (anonymous token refused) instead of a readable "not in a feed" message. The demo relies on that failure as the
  proof of "no fallback"; a clearer error for credential-less pulls naming the feed convention would help.
- Kyverno images are published at `reg.kyverno.io` by default in recent chart versions, which is not in Yardlock's
  allowed upstream list (`docker.io, ghcr.io, quay.io, registry.k8s.io, gcr.io, public.ecr.aws, mcr.microsoft.com`).
  The demo overrides the chart to `ghcr.io/kyverno/*` (same images). Consider documenting `YARDLOCK_OCI_ENDPOINTS`
  for `reg.kyverno.io`.
- Large multi-arch indexes (ghcr.io/kyverno/kyverno, 5 platforms) stay `quarantined` for many minutes on the local
  stack (one scan worker); a scan of the sibling `kyvernopre` ended `trivy=error` with
  `open /tmp/yardlock-vuln-.../image/blobs/sha256/...: file exists` (temp dir collision between concurrent scans of
  the same image layers), which needed a human decision to approve. Worth a bug report.
- `yardlock why` exits 0 for a version that is pending/quarantined; scripts must parse the "Feed X: approved" line.
- kind needs the stack's host name mapped inside the node (`/etc/hosts` via `docker exec`, to `host.docker.internal`)
  because kind has no `extraHosts`; `yardlock.localhost` would resolve to the node itself, so the default local host
  name does not work from containers without that mapping.

## infra formats (agent 2: infra/, scenarios 8-11)

- macOS Go, Terraform and Helm verify TLS with the system keychain and ignore `SSL_CERT_FILE`, so a local stack whose
  CA is (deliberately) not installed system-wide is not trusted by them (`x509: ... certificate is not trusted`).
  The demo runs these tools in containers on the stack's `clients` network (`scenarios/infra-lib.sh`, `run_tool`).
  A `yardlock setup <format>` / docs note about this, or an option to export the CA for the system trust store,
  would help macOS users; `GOINSECURE` does not apply to GOPROXY hosts.
- `yardlock why` and `yardlock request` exit 0 for pending/needs-review versions; scripts must parse the state
  (`why --json` -> `feeds[0].state`). A `--wait` / `--exit-code` option would remove the polling loop in every script.
- The single scan worker serialises everything: large provider archives (hashicorp/aws), Helm and OCI scans queue
  behind lockfile requests from other users for tens of minutes. Per-format or per-size queues (or a second scan
  worker for the local stack) would keep small requests responsive.
- `yardlock export --format json` lists OCI versions by digest only; the tag alias is only in `status`/`why --json`.
- Moving an upstream tag cannot be simulated against docker.io; a local upstream registry in `YARDLOCK_OCI_ENDPOINTS`
  for the local stack (e.g. `demo=registry:5000`) would let scenario 11 actually move a tag and show the refusal.

## Agent 4: CI + approval flow (ci/, policy/, scenarios 3, 4, 5, 13)

### Feeds file and policy on the local stack
- The stack bind-mounts `deploy/local/feeds.yaml` at a fixed path (no variable); the policy is overridable with
  `YARDLOCK_LOCAL_POLICY`. `policy/policy.yaml` has the same rules and order as `examples/policy/standard.yaml` (only
  comments differ), so the demo passes with either file.
- `yardlock feeds apply` is the live mechanism, and it accepts the file on stdin through the gateway container:
  `operator feeds apply --dry-run --file /dev/stdin < policy/feeds.yaml` (verified: prints `create adopt: ...`).
  It writes feed rows (approvers, TTL, age gate, promotion) in one transaction with audit events, no restart.
  But a feed's `mode` is not stored in the database: it is read from `YARDLOCK_FEEDS_FILE` at gateway/jobs start
  to build the shadow adapters (gaps.md G-VAL-10, "Feed mode changes need a restart"). So the shadow feed `adopt`
  (scenario 1) needs the stack's own `deploy/local/feeds.yaml` to contain it, plus a gateway+jobs restart; applying
  alone creates a feed that still enforces. Also: `serve` fails for feeds in the database that are absent from its
  file unless pruned, so apply `adopt` only together with the file change, never alone. I did NOT apply anything.
- Needed from the stack owner: copy the `adopt` block of `policy/feeds.yaml` into `deploy/local/feeds.yaml`
  (or make `YARDLOCK_LOCAL_FEEDS` overridable like the policy) and restart gateway and jobs.

### Pipelines need approver groups to promote (scenario 4 / ci/.gitlab-ci.yml)
- `yardlock promote` from a CI JWT returns `403 not an approver of feed staging` unless `YARDLOCK_CI_JWT_GROUPS`
  contains the target feed's approver group. Set `developers,staging-approvers,prod-approvers`; protected-ref still
  gates staging/prod (merge-request pipelines get 403 protected_ref_required). This gives every pipeline of the
  namespaces approver membership, though pipelines cannot decide requests. A per-feed mapping would be tighter.
- The local stack has no GitLab, so the GitLab flow could not be run end to end: `ci/.gitlab-ci.yml` is only parsed
  and checked (`make ci-lint`); `ci/scripts/yardlock-ci.sh` was run with alice's API token (diff, promote: the
  promote got the expected 403 for a non-approver).
- GitHub Actions: no OIDC verifier (G-VAL-10), a static token never carries `ref_protected`, so Yardlock cannot
  restrict who promotes from GitHub; the demo gates it with a GitHub environment.

### Behaviour worth knowing (seen while scripting)
- Self-approval is checked against the request's `origin_requesters`: a promotion request filed by bob for a
  version alice originally requested cannot be approved by alice either. Good for four-eyes, but with one token per
  approver group in the local stack it leaves no approver: **grace has no API token**, so a promotion that needs
  review (any new package: no auto rule matches) cannot be completed from a script. Scenario 4 therefore walks the
  chain with direct requests (alice requests, bob approves staging, carol approves prod) and shows the promote
  path only as refusals plus one promotion request that bob cannot approve himself. Suggested: give grace a token in
  the local stack (`tokens.env`), then the demo can use `promote` all the way.
- `promotes_from` only constrains `yardlock promote`; a direct `request --feed prod` for a version never approved in
  staging is a normal request (it was approved directly in my test with staging as target, sandbox untouched).
- The pipeline-side flow of `yardlock promote` works on version ids; the id comes from `yardlock why --json`
  (`.resolved.id`). A `promote --package/--version` form would remove the lookup from CI.
- Scan queue: the single scan worker serves one global queue, so a scenario that files a new request waits behind
  other agents' lockfile requests (observed: tens of minutes). Scenario scripts wait up to 15 minutes per step.
- `yardlock diff --json` marks pending entries `pending` and unknown ones `missing`; `diff` exits 1 for both, but
  `request` is only useful for `missing` (the script requests only those).

## Coordinator: bugs confirmed on the stack (2026-12-13)

- **A second request for a version in `needs_review` never completes.** `internal/pipeline/evaluate.go`
  (`HandleEvaluate`, `case core.StateNeedsReview`) returns without an outcome when the new request item has none, and
  no scan is queued because the version is already scanned. The request stays `scanning` forever (5 such requests on
  the demo stack: 30, 44, 55, 60, 85). Effect on the demo: scenarios 6 and 7 use fixed versions, so every re-run after
  the first hangs until its 15-minute wait fails. Expected: the new item joins the open review (outcome
  `needs_review`), or policy is re-evaluated for its feed.
- **trivy `file exists` on image scans** (`open /tmp/yardlock-vuln-*/image/blobs/sha256/...: file exists`), seen
  repeatedly in one scan worker's log: the trivy scan errors and the image goes to review without vulnerability
  results. Two scan worker containers do not collide with each other (separate /tmp); the collision is inside one.
- **Scan timeout looks like a review.** Under a long queue, items end `needs_review: scan did not finish in time`
  with no scan data; a person can approve them without any check having run (six were approved this way during the
  build: requests 37, 38, 39, 46, 47, 53).
