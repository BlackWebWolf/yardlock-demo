# Yardlock prerequisites and findings for the demo (status: yardlock 0.3.0, 2026-12-13)

Gaps the demo found while it was built against 0.2.x, and what 0.3.0 did about them. Commits and CHANGELOG entries
refer to the yardlock repo (`git log e28c5ee..HEAD`, CHANGELOG.md section 0.3.0). The "0.3.0 re-run" sections below
are the per-area re-runs with their own findings.

## Fixed in yardlock 0.3.0

- A second request for a version already in review stayed `scanning` for ever (scenarios 6, 7): policy now evaluates the new item and it joins the review. b73a243, CHANGELOG 0.3.0 "Fixed".
- A scan timeout looked like a review and could be approved with no check run: results arriving later re-run policy, and `approve` answers 409 `scans_missing` unless `--override-scans`. b73a243, CHANGELOG 0.3.0 "Changed".
- A version a person rejected could be auto-approved by the next request: now `invariant:human-rejected` sends it to review. b73a243, CHANGELOG 0.3.0 "Changed".
- A request for a rejected version waited in the scan queue again: recent trusted verdicts are reused. d56b63e.
- trivy/grype `file exists` on multi-arch images: shared blobs are staged once. 718ffd5.
- `request --feed X` skipped staging for prod: requests now walk the promotion chain with `--target`; CI only asks. b4e54be, d14ec17, 6ded8eb.
- No way to wait or script on state (`why`/`request` exit 0 for pending): `--wait` and `--exit-code` (8 undecided, 9 refused). 7e8a2cc.
- `status` hid the findings: `status --findings`. 7e8a2cc.
- MCP `check_version` was awkward to assert on: `decided` and `next_action`; `request_versions` takes `target`. 7e8a2cc.
- `400 invalid` hid its reason; OCI short names and `FROM <yardlock host>/<feed>/...` Dockerfiles were refused. dc21cbc, b54ac44.
- Feed mode (shadow/enforce) needed a gateway restart and a feeds file at a fixed path: stored in the database, `feeds apply` is live; local stack takes `YARDLOCK_LOCAL_FEEDS` / `YARDLOCK_LOCAL_POLICY`. 2d03685, daa02c4.
- Gateway refused to start with a database feed missing from its file. CHANGELOG 0.3.0 "Fixed".
- Local stack had no notification sink wiring, users `frank`/`grace` had no tokens and nobody was in a seeders group: `.state/sinks.json`, `sync-users`, alice in `yardlock-seeders`. daa02c4.
- `request.completed` missing after a promotion or a released hold. CHANGELOG 0.3.0 "Fixed".
- npm-heuristics sent mainstream packages to review (`@types/*`, `core-js`, `body-parser`) and showed nothing about why: compared with the previous approved version, rules tuned. 15532f6.
- No client setup helper and macOS keychain trust for Go/Terraform/Helm: `yardlock setup <format> --ca`. 89b04b4.
- Moving an OCI tag upstream could not be shown: optional upstream registry in the local stack. daa02c4.
- `export --format json` listed OCI versions by digest only: `tags` added. 7e8a2cc.
- Credential-less OCI pull got a bare 401: the body names the `<host>/<feed>/<repo>` convention (containerd still drops the body, see the cluster re-run); scoped anonymous pull available. be272d2, 78419b9.
- Chart could not pass check settings to the scan worker; one scan queue for everything: `worker.extraEnv`, `config.scan.settings`, scan lanes for large and oci/helm versions. e0b2c6f, 2208a9f.
- Seed plans did not name their target feed: `seed --target`. 6ded8eb.
- GitHub Actions had no OIDC verifier (G-VAL-10). 4bbf89c.

## Fixed after 0.3.0 on main

- Approving a chain step held by the release-age gate answers 409 `held`, and a decision for a step the chain has
  not reached answers 409 `step_not_open` (bc0af8e). Scenario 5 asserts the refusal again.

## Still open

- **`deploy/local/init.sh` `retarget_idp` repacks the secrets archive with macOS `tar`**, which adds `._*`
  AppleDouble entries; loading the archive into the volume then fails (`tar: can't remove old file ._.: Is a
  directory`) and `make local-up` stops. Needs `COPYFILE_DISABLE=1` (and `--no-mac-metadata` where supported) on
  the `tar -cf`.

- **Fresh npm versions still queue behind other work.** With concurrency 1 a new npm version waited about 5 minutes (scenario 7, dotenv) while other agents' scans ran; lanes only split large oci/helm versions off. Verdict reuse helps repeats only.
- `yardlock why` for a rejected version prints `Version: rejected` and then `Feed sandbox: pending (request N)` pointing at an older request of the same version (seen in scenario 6).
- `yardlock why` (read-only) creates the version row: after `why npm semver 7.5.1` the state changes from `unknown` to `requestable`, so MCP `check_version` answers differently depending on whether anyone asked before. Scenario 15 accepts both.
- `status` of a request filed several times lists one scan row per run (`SCAN OF` repeats the same combined result 8 times for minimist@0.0.8) and `status --findings` repeats the findings with it; scripts dedupe with `sort -u`.
- Request JSON shapes: `request --json` is an array (one per feed group), `status --json` an object; top-level `status` is `decided` for approved and rejected alike and `needs_review` for a review, the outcome is in `outcome_summary.state`.
- `yardlock approve` on a chain step that is not open yet answers a bare `409 conflict` (details in the ci agent section).
- `status --wait` on a request in review waits for the human decision (until its timeout, exit 8); a script that only wants "scanning done" must poll `outcome_summary.state`.
- containerd/crictl drop the 401 body, so the credential-less hint never reaches `kubectl describe pod`; `reg.kyverno.io` needs `YARDLOCK_OCI_ENDPOINTS` on the stack (cluster re-run section).
- `yardlock request` on a Dockerfile, the CI templates and the GitLab flow are only linted here: no GitLab in the local stack (ci re-run section).

## 0.3.0 re-run: cluster and scenario 12 (kubernetes agent)

Scenario 12 passes against Yardlock 0.3.0 (exit 0; expected output recaptured). `cluster/up.sh` requests with
`--feed staging --target staging`. Findings:

- **containerd and crictl do not show the readable 401 message.** Yardlock answers a credential-less pull correctly: the
  `/v2/` manifest 401 and the `/v2/token` 401 both carry a body naming the `<host>/<feed>/<repository>` convention,
  `docker login` and `imagePullSecret`. A node pull through the containerd mirror only prints
  `failed to fetch anonymous token: unexpected status from GET request to https://<host>/v2/token?...: 401
  Unauthorized` (also in the pod's `ErrImagePull` event); containerd drops the body. So the message helps docker and
  crane users, not people reading `kubectl describe pod`. The scenario therefore asserts the node error is the 401 from
  Yardlock's token endpoint and shows the message by sending the same two requests with curl. Suggested: nothing
  server-side that containerd would show; consider a hint in docs/clients/docker.md that the node error is only the
  status line. The token endpoint's `WWW-Authenticate` is `Basic realm="yardlock"` for the credential-less token request.
- **Scoped anonymous pull not applied (stack change, option).** `YARDLOCK_OCI_ANONYMOUS_PULL_CIDRS=<kind network
  subnet>` plus `YARDLOCK_OCI_ANONYMOUS_PULL_FEEDS=staging` would make imagePullSecrets unnecessary for the kind nodes,
  and would turn step 3's credential-less pull of `docker.io/library/nginx` into a different result (the name has no
  feed, so with no default feed it should be NAME_UNKNOWN or the readable 401 for a non-feed first element; to be
  re-checked). Behind Docker Desktop/colima the gateway probably sees the VM's NAT address as the peer, not the kind
  container address, so the CIDR must be taken from the gateway's `anonymous:<cidr>` log line, not from `docker network
  inspect kind`; a runbook note for kind on macOS would help. Documented as an option in `cluster/up.sh`.
- **`reg.kyverno.io` needs `YARDLOCK_OCI_ENDPOINTS=reg.kyverno.io=reg.kyverno.io`** on the stack (docs/clients/docker.md).
  Not applied; the demo pulls the identical images as `ghcr.io/kyverno/*`, which needs no setting.
- Kind mapping per the runbook (`getent ahostsv4 host.docker.internal` into the node's `/etc/hosts`) works unchanged
  with kind v0.31.0; `up.sh` already did this. It is lost on node restart, as the runbook says.
- Host load: with other agents scanning, `kind create cluster` took far longer than its 120s wait suggests (the control
  plane start and CNI were slow but succeeded); Kyverno's two images were already approved in staging from the earlier
  run (no new request needed after the stack rebuild), so the chain request for them was not exercised this time.
- NetworkPolicy: kindnet enforces it (kind v0.31.0 / node v1.35.0): the same `wget` from the same pod was blocked
  with the policies, allowed with `delete networkpolicy --all`, blocked again after re-applying.

## 0.3.0 re-run: CI and scenarios 3, 4, 5, 13 (ci agent)

Re-run against the 0.3.0 stack (demo feeds and policy). Scenarios 3, 4, 5 and 13 pass and their expected files are
refreshed; `make ci-lint` passes. Changes made for 0.3.0: requests use `--target` everywhere (a request without it goes
through the chain to prod), `promote` uses `--format/--package/--version`, CI only asks (no promote jobs, no approver
groups in `YARDLOCK_CI_JWT_GROUPS`), the GitHub workflow uses OIDC (`YARDLOCK_GITHUB_OIDC_*`, no stored token),
`ci/Dockerfile.ci` is on the v0.3.0 image (digest from `docker buildx imagetools inspect`, read-only), and the
`actions/checkout` pin `11bd7190...` was confirmed as `refs/tags/v4.2.2` with `git ls-remote`. Candidate pools in
`scenarios/ci-lib.sh` were extended (POOL_13 was exhausted after earlier runs).

New Yardlock problems:
- **A person can approve a release-age hold in a chain step (regression of the documented gate).** Scenario 5 used to
  prove that nobody can waive the hold (`approve` on a held item: 409 conflict). On 0.3.0, `yardlock approve <id>
  --feed staging` by bob on a chain step in state `held` ("younger than the feed release-age gate") succeeded: the
  decision was recorded (`expires_at: null`), staging approved a 1-day-old release, and the prod step then held on its
  own gate. So the `min_release_age` of the staging feed is waivable by any staging approver in a chain request. Not
  in CHANGELOG or docs/decisions.md. Side effect on the stack: svelte@5.61.0 (published 2026-12-13) is approved in
  staging (request 116, decision by bob, 365d); revoke it if unwanted. Scenario 5 no longer tries to approve the hold.
- `yardlock approve` on a chain step that is not open yet (prod while staging waits) answers
  `409 conflict: conflict with current state`; the message does not say that the previous step is undecided.
- Not run on real CI: GitLab and GitHub workflows are linted only; `yardlock-ci.sh diff` and the `diff --feed prod`
  shape (81 npm entries all `missing` in prod, so `request prod prod` asks for the whole lockfile) were checked against
  the stack with alice's token. `request` from the script was not run (it would file requests for the whole lockfile).
- The CI image has to carry the 0.3.0 CLI; with v0.2.1 `request --target` and `--wait` do not exist.

## Coordinator: regression confirmed in 0.3.0 (request chains) - fixed in bc0af8e

- **A person can approve a chain step held by the release-age gate.** `internal/catalog/approval.go` `decideItem`
  only checks the version state (`needs_review` or `approved`), not the item's outcome. Before request chains a held
  version was still `quarantined`, so approving it answered 409. In a chain the version is already `approved` in the
  previous feed, so a held staging/prod step passes the check and the approval waives the gate. Seen in scenario 5 on
  the local stack: request 116, svelte@5.61.0 (published the same day) approved into staging for 365 days by bob.
  Expected: 409 for items whose outcome is `hold` until `outcome_until` (or an explicit, audited override like
  `override_scans`). Introduced with request chains (b4e54be / d14ec17); not in CHANGELOG or decisions.md.

## 0.3.0 re-run: apps and infra formats (agent: apps + scenarios 8-11)

Closed by 0.3.0 and used: `yardlock request <Dockerfile>` with Yardlock `FROM` lines (the host must be the server's URL
host, so `bootstrap-apps.sh` requests a copy whose `ARG REGISTRY` default is that host; the checked-in default stays
`yardlock.example.com`), `--target`, `--wait`, `--exit-code`, `status --findings`, `yardlock setup` (client-config/ is
now a thin wrapper), `400` reasons in the message.

New problems, in order of impact:

- **Scan verdicts from before an upgrade are reused, so 0.3.0 fixes do not reach versions scanned earlier.** Every
  npm-heuristics verdict on the web lockfile's `@types/*` and `safer-buffer` dated 2026-12-12 (old rules:
  `npm-typosquat` "scope confusion" on `@types/body-parser`, `npm-network`/`npm-child-process`/`npm-sensitive-file` on
  `.d.ts` files) and kept sending them to review after the 0.3.0 rebuild; the same holds for old trivy `error`
  verdicts (`golang:1.26-alpine`, `distroless/static-debian12`: the `file exists` bug, fixed in 0.3.0, still
  reported as `trivy=error` and "needs a human decision" with no vulnerability scan). A person can do nothing useful
  with an `error` verdict (approving without a vulnerability result is not justified), so the demo bumped to other
  digests. Wanted: a verdict records the check version (or rule-set hash), and a request for a version whose verdict
  came from an older check version, or ended in `error`, scans again; or `yardlock rescan <version>` for operators.
- **A second request for an unchanged lockfile stays pending after a person approved its reviewed items.** Request 122
  (same lockfile as 109, whose six `needs_review` items bob had approved) listed the items as `state: approved`
  but `status: pending` and stayed `in review` until bob approved it again. It is the same family as the coordinator's
  "second request for a version in needs_review never completes" bug: the new request item should take the version's
  current decision. `bootstrap-apps.sh` avoids it by running `diff`/`why --exit-code` first and requesting only what
  is not approved.
- **The optional local upstream registry (scenario 11, moved tag) cannot be used from the local stack.** The profile
  starts (`stack --profile upstream up -d --no-recreate --no-deps upstream-registry`, no other service recreated) and
  `upstream.localhost` is in `YARDLOCK_OCI_ENDPOINTS`, but a request for it answers `502 upstream: upstream error`; the
  gateway log says `upstream address is not allowed: 172.19.0.9` and `upstream URL must use https`. docs/runbooks/local.md
  says `.localhost` ends up as plain HTTP, but the SSRF guard also refuses the private compose address.
  `deploy/local/compose.yaml` needs `YARDLOCK_UPSTREAM_ALLOW_CIDRS` (the compose subnet) and
  `YARDLOCK_UPSTREAM_ALLOW_HTTP_HOSTS=upstream.localhost:5000` on gateway and jobs (and scan, if it fetches); that
  recreates those services, so it was not done. Scenario 11 probes with a request and falls back to its stand-in (a
  never-approved tag) with this reason printed; the real path (publish, request, pull, move the tag with `docker push`,
  refused, old digest still pulls) is written but could not be run.
- **Real findings on the newest base images.** `node:22-alpine` (the demo's old pin) is rejected by policy (critical
  cross-spawn CVE inside npm; a rejection cannot be overridden). `node:24-alpine` and `golang:1.26-alpine3.23` need a
  review for high CVEs in npm's bundled node-tar/glob and in the Go 1.26.11 stdlib and alpine openssl/busybox; bob
  approved both with the reasons recorded on requests 126 and 147. `golang:1.25-alpine` is end of life (`eol.runtime`
  high). Not a Yardlock bug, but a team pinning "latest" images will see this on every rebuild.
- **`docker build` and the Yardlock CA.** Docker 27 / colima: `/etc/docker/certs.d/<host>:<port>/ca.crt` makes
  `docker pull` trust the stack, but the BuildKit built into dockerd fails the token request with `x509: ... not
  trusted` for `FROM`. `build-images.sh` pulls the pinned bases with `docker pull` first; BuildKit then uses the local
  image. (docs/runbooks/local.md describes `--network host` but not this.) The certs.d file for this stack's host was
  added in the colima VM (additive, no restart). `yardlock setup docker --ca` prints the same steps.
- **Minor**: `yardlock setup all --write` prints `wrote ...` and `docker: nothing written` lines on stderr (noisy in
  scripts, harmless); `request` of a Dockerfile whose `ARG REGISTRY` default is a placeholder host fails with `registry
  "..." is not allowed (add it to the OCI endpoints)`, a hint to the build-arg problem would help (the CLI cannot take
  `--build-arg`).

Evidence: scenarios 8, 9, 10, 11 exit 0 (captured); `make apps-bootstrap` passes: `npm ci` 81 packages and `tsc`
(web), `go build` in the clients container (api), `jq` fetched and sha256-verified, both images built
(`acme-shop-web:demo` 170 MB, `acme-shop-api:demo` 11.6 MB). Dependency bumps made to get there: express 4.21.2 ->
4.22.3 (body-parser 1.20.9, path-to-regexp 0.1.13, qs 6.16.3: osv high findings on the old set), chi v5.2.2 -> v5.5.0
(three high advisories), node 22-alpine -> 24-alpine, golang 1.26-alpine -> 1.26-alpine3.23, distroless debian12 ->
debian13. Lockfiles were regenerated against the public registry metadata only (`npm install --package-lock-only`,
`go get`); all installs go through Yardlock.
