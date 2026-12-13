# infra/helm

Two charts, both installed from Yardlock and never from upstream:

| release | source | how |
|---|---|---|
| cert-manager | `jetstack` repository alias (classic `index.yaml` repo) | `helm repo add jetstack <yardlock>/<feed>/helm/jetstack` |
| podinfo | OCI chart `ghcr.io/stefanprodan/charts/podinfo` | `helm pull/template oci://<yardlock>/<feed>/ghcr.io/stefanprodan/charts/podinfo` |

`releases.txt` pins versions, `*.values.yaml` hold the demo values. Chart URLs are host-specific, so they are
assembled by `scenarios/10-helm.sh` (or Argo CD / helmfile in a real setup) from `$YARDLOCK_URL`. The chart is
approved, not the images it deploys: images are separate `oci` approvals (`helm-images` lists them).

Docs: https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/helm.md
