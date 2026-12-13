# Working conventions for this repo (build phase)

Read SCOPE.md first. These rules keep parallel work consistent.

## Environment
- Yardlock local stack runs from `../yardlock` (`make local-up`, full profile, built from main = v0.2.0 + 2026-12-12
  fixes). URL: `$YARDLOCK_URL` from lib.sh (read from the stack's saved host name; never hard-code it, and never
  commit the saved name: tracked files and expected output use yardlock.example.com). CA `../yardlock/deploy/local/.state/ca.crt`.
  Formats enabled: terraform,npm,oci,raw,go,terraform-module,helm; helm repo alias `jetstack`.
  Feeds: sandbox (no age gate, auto-approve clean), staging (7d age, promotes_from sandbox), prod (7d, from staging).
- Personas with API tokens: alice, bob, carol, dana, eve (grace and frank: web UI only).
- Every script sources `scripts/lib.sh`: `token <persona>`, `as <persona> cmd`, `ensure_cli`, `stack <compose args>`,
  `operator <yardlock server args>` (in the gateway container), `auditor verify|anchor`, `run_id`, `log`, `die`.
- Do NOT modify the yardlock repo, and do NOT stop/reset/rebuild the shared stack (other agents use it at the same
  time). If you need a stack or yardlock change, write it in `docs/yardlock-prerequisites.md` (append a section).
- Do not push, publish, create remote repos, or post anywhere. Local work only.

## Files and ownership
- Each agent owns the directories in its brief. Shared files: append only, in a section with your agent name:
  `Makefile` (add targets under a `## <area>` comment), `policy/` (see below), `docs/yardlock-prerequisites.md`.
- `scenarios/NN-name.sh` + `scenarios/NN-name.expected.txt` (trimmed expected output, ids replaced by `<id>`).
  Each script: header comment with "What it proves", sources lib.sh, idempotent, exits non-zero on a wrong result.
- Package versions that must be "new" on each run: rotate (pick from a list per run_id) or rely on
  `make reset` (not yet written) — say which in the script header.

## Constraints (from SCOPE.md)
- Public repo: example.com hosts and env vars only; no real tokens, account ids, personal domains.
- Pin every image by digest and every downloaded tool by sha256.
- Low RAM: Docker has ~10 GB shared with other projects. kind with one node; no extra heavy services.
- Link to yardlock docs (https://github.com/BlackWebWolf/yardlock/blob/main/docs/...) instead of copying them.
