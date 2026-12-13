# client-config

Per-persona, per-feed client configuration for every format, rendered from `templates/` by

```sh
client-config/render.sh alice sandbox     # -> .state/client/alice-sandbox/ (untracked, mode 0700)
```

Output: `npmrc`, `goenv.sh` + `goauth` (+ `token`), `terraformrc`, `helm-repo-add.sh`, `docker-login.sh`,
`containerd-hosts.toml`. Tokens exist only under `.state/`; the templates hold placeholders. The host comes from
`scripts/lib.sh` (`YARDLOCK_URL`; default `https://yardlock.localhost:8443`). The prose lives in the Yardlock docs:

- npm: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/npm.md
- Go (GOPROXY, GOAUTH, checksum database): https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/go.md
- Terraform: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/terraform.md
- Helm: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/helm.md
- Docker / containerd / BuildKit: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/docker.md
- Raw binaries: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/raw.md

## Demo choices

- **npm lockfile**: `resolved` URLs point at the public registry (`registry.npmjs.org`), not at a Yardlock host.
  npm's default `replace-registry-host=npmjs` rewrites that host to the configured registry on `npm ci`, so the
  same lockfile works against any Yardlock (a host in the lockfile would pin the repo to one deployment, and the
  local host name is not public). `integrity` hashes are checked against the tarball Yardlock serves.
- **Go**: `GOPROXY=<url>/<feed>/go` alone (no `,direct`), `GOAUTH` helper, `GOSUMDB` default, no `GONOSUMDB`.
- **Images**: `FROM ${REGISTRY}/${FEED}/<repo>@sha256:...`; `REGISTRY` and `FEED` are build args
  (`scripts/build-images.sh` passes them). Registry/npm/Go credentials reach the build as BuildKit secrets.
  `yardlock request <Dockerfile>` cannot expand a Yardlock host, so `scripts/bootstrap-apps.sh` requests the
  digests with `yardlock request pkg oci`.

## Docker daemon trust

`docker pull/build` against the local stack needs the daemon to trust the stack CA
(`../yardlock/deploy/local/.state/ca.crt`) for the registry host (on Linux: `/etc/docker/certs.d/<host>/ca.crt`;
on Colima/Docker Desktop: add it inside the VM). This repo never changes daemon settings; if your daemon does not
trust it, pull and inspect with `crane --cacert`-style tooling inside a container instead.
