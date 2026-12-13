# yardlock-demo

A small, public example of [Yardlock](https://github.com/BlackWebWolf/yardlock), the approval-gated package gateway,
used end to end. "Acme Shop" is a platform team with a Node/TypeScript web app, a Go API, Terraform, Helm charts and
a kind cluster. It adopts Yardlock in the order of
[securing your environment](https://github.com/BlackWebWolf/yardlock/blob/main/docs/securing-your-environment.md):

1. **Shadow mode**: everything installs, `shadow-report` shows what enforcement would block.
2. **Seed**: file the baseline of what the repos already use.
3. **Enforce**: new dependencies need a request and an approval.
4. **Close the network**: CI, containerd and Kyverno only accept what Yardlock serves.

In about 15 minutes of reading and running you see what changes for developers, CI, approvers and the cluster.
Each step is a script with a trimmed expected output next to it (`scenarios/NN-name.sh`, `NN-name.expected.txt`).

## Personas

They match the users of Yardlock's local stack.

| Persona | Role | In the demo |
|---|---|---|
| alice | developer | adds a dependency, is refused with a request link, runs `yardlock why`, files the request |
| bob | approver (sandbox, staging) | decides staging requests and anything that policy sends to review |
| carol | approver (prod) | decides prod requests; cannot skip staging |
| grace | approver (staging, prod) | web UI only, no API token |
| dana | revoker | revokes a compromised version in the incident; also the identity of the AI agent session |
| eve | admin and auditor | SBOM per feed, changes, audit verification and anchors |

Feeds: `sandbox` (no age gate, clean scans auto-approve), `staging` (7 day age gate, promotes from sandbox), `prod`
(7 days, promotes from staging). `adopt` is the shadow-mode feed for scenario 1. See `policy/`.

## Prerequisites

- docker, go (1.24 or later, for GOAUTH), node and npm, terraform, helm, kubectl. `kind` is installed by
  `cluster/up.sh` into `.bin/`.
- A [yardlock](https://github.com/BlackWebWolf/yardlock) checkout next to this repo (or set `YARDLOCK_REPO`), with its
  local stack running: `make local-up` in that checkout. The scripts read the stack's URL, CA and persona tokens from
  it. The default host is `yardlock.localhost:8443`.
- Remote mode, against another Yardlock: set `YARDLOCK_URL` (for example `https://yardlock.example.com`) and one
  token per persona: `ALICE_TOKEN`, `BOB_TOKEN`, `CAROL_TOKEN`, `DANA_TOKEN`, `EVE_TOKEN`.
- Build against Yardlock v0.2.1 or later. The scripts build the `yardlock` CLI from the checkout into `.bin/`.
- Local RAM: one scan worker, one kind node. Scans queue, so a step can wait minutes (scripts poll up to 15 minutes).

Tokens, rendered client config and logs live in `.state/` (untracked). Nothing here is pushed or applied to a real
cloud; Terraform only runs `init`, `validate` and `plan`.

## The walkthrough

`make walkthrough` runs steps 2 to 15 in order (everything that needs no extra stack configuration). Or run one step
with `make scenario-NN`. Exit code 77 means a documented stack prerequisite is missing, not a failure. Expected
output below is trimmed; the full text is in the linked `.expected.txt`.

| # | Step | Make target | What it proves |
|---|---|---|---|
| 1 | [shadow mode](scenarios/01-shadow-mode.sh) | `scenario-01` | A shadow feed serves unapproved packages, `shadow-report` lists what enforce would block. **Needs stack config, no expected file yet.** |
| 2 | [seed](scenarios/02-seed.sh) | `scenario-02` | `yardlock seed --repo` prints a plan, then files the baseline as one request. |
| 3 | [enforce](scenarios/03-enforce.sh) | `scenario-03` | A new npm dependency is refused with a request link, `why` explains, alice requests, bob approves, install works. |
| 4 | [promotion](scenarios/04-promotion.sh) | `scenario-04` | sandbox to staging to prod; `promotes_from` and self-approval refusals; carol approves prod. |
| 5 | [release-age gate](scenarios/05-release-age.sh) | `scenario-05` | A release younger than 7 days is held in staging and prod even with a clean scan. |
| 6 | [vulnerable version](scenarios/06-vulnerable-version.sh) | `scenario-06` | A critical finding is rejected by policy, a high one goes to review. **No expected file yet.** |
| 7 | [malware heuristics](scenarios/07-malware-heuristics.sh) | `scenario-07` | An npm install script (core-js postinstall) is flagged and needs a person. **No expected file yet.** |
| 8 | [Go](scenarios/08-go.sh) | `scenario-08` | `go build` via GOPROXY, go.sum verified through the sumdb pass-through, unapproved version refused. |
| 9 | [Terraform](scenarios/09-terraform.sh) | `scenario-09` | Providers via network mirror, module via registry; unapproved module refused. |
| 10 | [Helm](scenarios/10-helm.sh) | `scenario-10` | Repo alias and OCI chart; trivy-config findings go to review; images inventoried. |
| 11 | [OCI](scenarios/11-oci.sh) | `scenario-11` | Approval is of a digest; a tag pointing at an unapproved digest is refused. |
| 12 | [Kubernetes](scenarios/12-kubernetes.sh) | `cluster-test` | Kyverno rejects non-Yardlock images; containerd has no Docker Hub fallback. |
| 13 | [incident](scenarios/13-incident.sh) | `scenario-13` | dana revokes a version; the next `npm ci` fails; `where-used` lists who pulled it. |
| 14 | [compliance](scenarios/14-compliance.sh) | `scenario-14` | CycloneDX SBOM per feed, changes, audit chain verified, anchors. |
| 15 | [AI agents](scenarios/15-ai-agents.sh) | `scenario-15` | `yardlock mcp`: an agent checks and requests a dependency; read-only mode drops the request tool. |
| 16 | [notifications](scenarios/16-notifications.sh) | `scenario-16` | Signed webhook events reach a local receiver (`make receiver-up`). **Needs stack config, no expected file yet.** |

Steps 1 and 16 need server configuration that the local stack does not have yet (a shadow feed, a notification sink),
see [docs/yardlock-prerequisites.md](docs/yardlock-prerequisites.md). Step 2 passes without it but only auto-approves
with a policy seed gate (`SEED_GATE=1`). Step 5 picks a real release from the last 6 days and exits 3 if none exists.

### Expected output, in short

Step 3, enforce (alice is refused, then told what to do):

```
404 Not Found - GET https://yardlock.example.com/staging/npm/<pkg> - no approved version of <pkg> in this feed;
request it at https://yardlock.example.com/requests/new?feed=staging&format=npm&package=<pkg>
...
Feed staging: requestable
  Not approved in this feed, so the feed does not list it.
  Request it: yardlock request pkg npm <pkg> <ver> --feed staging --reason TEXT
```

Step 4, promotion:

```
  refused: yardlock promote: server returned 409 not_approved: not approved
  refused: yardlock promote: server returned 403 forbidden: not an approver of feed staging
```

Step 5, release age:

```
Feed staging: pending (request <id>)
  Outcome: hold until <date>
    - younger than the feed release-age gate
```

Step 8, Go:

```
go: github.com/google/uuid@v1.5.0: reading https://yardlock.example.com/sandbox/go/.../v1.5.0.info: 404 Not Found
	server response: yardlock: github.com/google/uuid@v1.5.0 is not approved in this feed; request it at ...
```

Step 12, Kubernetes:

```
Error from server: admission webhook "validate.kyverno.svc-fail" denied the request:
feed-from-namespace-label: 'validation error: Images must come from the Yardlock feed named by the namespace label ...
```

Step 13, incident:

```
  refused: yardlock revoke: server returned 403 forbidden: not an approver of feed sandbox     (alice)
Revoked npm <pkg>@<ver> (version <id>)                                                         (dana)
  refused: npm error code E404                                                                 (next npm ci)
```

Step 14, compliance:

```
Subject:      oidc:eve
sandbox  CycloneDX 1.6: components > 0: True; every component has a purl and a hash: True
```

## Repository layout

| Path | Contents |
|---|---|
| `SCOPE.md`, `docs/` | scope of the demo, working conventions, [Yardlock prerequisites and gaps](docs/yardlock-prerequisites.md) |
| `Makefile` | every step as a target; `make help` lists them |
| `services/web`, `services/api`, `services/tools` | the app: npm lockfile, Go module, one pinned CLI (jq) via the raw format |
| `images/` | Dockerfiles with `FROM` the Yardlock registry, pinned by digest |
| `client-config/` | per-persona, per-feed config for npm, Go, Terraform, Helm, Docker, containerd (`render.sh`) |
| `infra/terraform`, `infra/helm` | providers and module via Yardlock; cert-manager and podinfo charts |
| `cluster/` | one-node kind cluster, containerd mirrors without fallback, Kyverno policy, default-deny egress |
| `ci/` | GitLab CI, GitHub Actions and the shared `yardlock-ci.sh` (diff, request, promote); `make ci-lint` |
| `policy/` | `policy.yaml` and `feeds.yaml`, commented rule by rule |
| `scenarios/` | one script and `.expected.txt` per step, shared libs, fixtures, the MCP session |
| `scripts/` | `lib.sh` (personas, tokens, CLI), app bootstrap, image build, local webhook receiver |

## What changes

- **Developers**: the registry URL points at a feed. An unapproved dependency fails with a link; `yardlock why` says
  what to do. Lockfiles keep public `resolved` URLs, so they work against any Yardlock.
- **CI**: merge requests run `diff` (fail on unapproved entries) and `request`; protected main runs `promote`.
  GitLab uses the CI JWT; GitHub Actions uses a static token until GitHub OIDC is supported.
- **Approvers**: decisions come from the web UI or CLI, with scanner findings and the age gate shown; nobody approves
  their own request.
- **Cluster**: images come from the Yardlock feed of the namespace and are pinned by digest (Kyverno); nodes have no
  other registry (containerd) and egress is denied except to Yardlock.

## Known limits and Yardlock gaps

Full list with details: [docs/yardlock-prerequisites.md](docs/yardlock-prerequisites.md).

- **Bugs**: `yardlock request <Dockerfile>` fails when `FROM` names the Yardlock host; trivy sometimes fails with
  `file exists` under concurrent image scans; 400 errors hide the reason (only in the gateway log).
- **Throughput**: one scan worker serialises everything; large provider, Helm and OCI scans delay small requests by
  minutes.
- **Stack config needed**: shadow feed `adopt` (`YARDLOCK_FEED_MODES`, restart), a notification sink file, a policy seed
  gate, CI JWT approver groups, a token for grace so promotions can be completed from scripts.
- **CLI usability**: `why` and `request` exit 0 for pending items (no `--wait`); `status` hides the findings list;
  no `yardlock setup <format>`; `promote` takes version ids only.
- **Platform**: on macOS, Go, Terraform and Helm ignore `SSL_CERT_FILE`, so scenarios 8 to 10 run those tools in
  containers; Docker builds may need `--network host` (Colima); kind needs the stack host mapped inside the node;
  scenario 11 cannot move a real upstream tag, so it uses a second tag as stand-in; the GitLab pipeline is only
  linted locally.
