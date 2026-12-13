# yardlock-demo: scope for a separate session

Goal: a public example repository that shows Yardlock end to end on a realistic small product, so a platform team can
see in 15 minutes what changes for developers, CI, approvers and the cluster. It uses every Yardlock component and
every format, and doubles as a living integration test of the client docs.

Status: scoped 2026-12-12, nothing built. Yardlock is at v0.2.0 (tag), with fixes from 2026-12-12 on main (GOAUTH,
OSV Go database, trivy-config default) that the demo needs: build against v0.2.1 or later.

## Audience and story

"Acme Shop" platform team adopts Yardlock. The repo walks through the adoption order of
`docs/securing-your-environment.md`: shadow mode, seed, enforce, close the network.

Personas (match the devidp users of the local stack so the demo runs with `make try`-style credentials):
- alice, developer: adds a dependency, gets blocked, requests it from the error link or `yardlock why`.
- bob, sandbox and staging approver; carol, prod approver; grace, staging and prod approver.
- dana, revoker: revokes a compromised version during an "incident".
- eve, admin and auditor: users and groups, audit verification, compliance reports.

## Repository layout (proposal)

```
yardlock-demo/
  README.md                 story, 15-minute walkthrough, links to each step
  Makefile                  up / seed / walkthrough / down; every step scripted and idempotent
  services/
    web/                    small Node/TypeScript app: package-lock.json (npm)
    api/                    small Go service: go.mod/go.sum (Go modules via GOPROXY)
    tools/                  one pinned CLI downloaded via the raw format
  images/
    Dockerfile.web          FROM <yardlock>/<feed>/node:..@sha256 (OCI)
    Dockerfile.api          FROM <yardlock>/<feed>/golang:..@sha256 + distroless (OCI)
  infra/
    terraform/              providers (aws, random) via network_mirror + one registry module
                            (terraform-module, e.g. cloudposse/label/null)
    helm/                   umbrella chart or Argo-style app set: cert-manager (jetstack repo) + one OCI chart
  cluster/
    kind.yaml               kind cluster with containerd hosts.toml pointing at Yardlock (no fallback)
    kyverno/                images-from-yardlock policy (digest-pinned, feed per namespace label)
    netpol/                 default-deny egress except Yardlock
  ci/
    .gitlab-ci.yml          request on MR, promote on protected main (CI JWT, require_protected_ref)
    github-actions/         same flow with a static token until GitHub OIDC is supported (G-VAL-10)
  client-config/            npmrc, GOPROXY/GOAUTH script, .terraformrc, helm repo add, docker/containerd snippets
  policy/                   the feeds file and policy used, with comments on each rule
  scenarios/                one script + expected output per scenario (below)
```

## Scenarios to script (each: command, expected output, what it proves)

1. Shadow mode: everything installs; `yardlock shadow-report` lists what enforce would have blocked.
2. Seed: `yardlock seed --repo .` files the baseline; seed gate auto-approves clean, aged versions.
3. Enforce: a new npm dependency is refused with the request link; `yardlock why` explains; request, approve.
4. Promotion: sandbox -> staging -> prod with self-approval refused and promotes_from enforced.
5. Release-age gate: a fresh release is held in staging/prod, auto-approved after the age gate (simulate with a
   policy using a short gate for the demo feed).
6. Vulnerable version: osv/trivy finding sends it to review or reject; show the findings in the UI.
7. Malware heuristics: npm install-script package flagged (npm-heuristics).
8. Go: `go build` through GOPROXY, go.sum verified through the sumdb pass-through; unapproved version refused.
9. Terraform: provider via network_mirror and module via the module registry; unapproved module refused.
10. Helm: chart repo alias and OCI chart; trivy-config findings go to review (operator RBAC), images inventoried.
11. OCI: digest-pinned pulls, tag moved upstream does not follow the approval.
12. Kubernetes enforcement: Kyverno rejects a non-Yardlock image; containerd has no Docker Hub fallback.
13. Incident: dana revokes a version; next CI run and next pod pull fail; `where-used` shows who pulled it.
14. Compliance: `yardlock sbom` per feed, `changes`, `audit verify`, audit anchors.
15. AI agents: `yardlock mcp` used by a coding agent to check/request a dependency before adding it.
16. Notifications: Slack/webhook sink receiving request and decision events (webhook.site or a local receiver).

## Where it runs

- Default: local, one command. Yardlock local stack (deploy/local compose) + kind cluster, all on one laptop.
- Optional: point at a remote Yardlock (e.g. the private EKS test install) with `YARDLOCK_URL` + token; no
  infrastructure code for Yardlock itself in this repo (that stays in the yardlock repo and private infra repos).

## Constraints

- Public repo: no account ids, tailnet names, personal domains or real tokens; example.com hosts and env vars only.
- Every image and tool pinned by digest/sha256, like the yardlock repo.
- Scripts idempotent and re-runnable (versions rotate like the e2e suite, or the demo resets its database).
- Low-RAM friendly: kind with one node; scanners at concurrency 1.
- Reuse, do not copy: client snippets link to yardlock docs; only the demo-specific parts live here.

## Open decisions for the user

1. GitLab, GitHub or both for the CI part (Yardlock CI JWT is GitLab-shaped today; GitHub OIDC is gap G-VAL-10).
2. Repo name and visibility (`BlackWebWolf/yardlock-demo`, public?).
3. Local-only, or also a recorded run against the EKS test install (screenshots/GIF in the README).
4. Whether scenario 12 (Kyverno + containerd in kind) is in v1 or a follow-up.

## Prerequisites in yardlock before or during the demo work

- Release v0.2.1 with the 2026-12-12 fixes (GOAUTH docs, OSV Go DB, trivy-config default).
- Chart: a way to pass check settings to the scan worker (worker extraEnv); today only gateway/jobs get extraEnv.
- `yardlock setup <format>` (prints client config) would shorten client-config/ a lot; optional.

## Suggested split into agents (next session)

1. App + client config (services/, images/, client-config/), verified against the local stack.
2. Infra formats (infra/terraform, infra/helm) + scenarios 8-11.
3. Cluster enforcement (cluster/) + scenario 12.
4. CI (ci/) + scenarios 3-5, 13.
5. Walkthrough README + scenario scripts 1-2, 6-7, 14-16; final end-to-end run.
