# Targets are grouped by area (`## <area>`); each agent appends its own section. `make help` lists them.
.DEFAULT_GOAL := help
SHELL := /bin/bash
.PHONY: help
help: ## list targets
	@grep -hE '^[a-zA-Z0-9_.-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-22s %s\n", $$1, $$2}'

## apps
.PHONY: apps-bootstrap apps-web apps-api apps-tools apps-images client-config
apps-bootstrap: ## request deps as alice on sandbox, wait for approval, npm ci + go build + jq + docker build
	scripts/bootstrap-apps.sh
apps-web: client-config ## npm ci + build services/web through Yardlock (needs approval, see apps-bootstrap)
	cd services/web && npm ci --ignore-scripts --userconfig ../../.state/client/alice-sandbox/npmrc && npm run build
apps-api: client-config ## go build services/api through Yardlock
	. scripts/lib.sh && cd services/api && . ../../.state/client/alice-sandbox/goenv.sh && go build -o api .
apps-tools: ## fetch and sha256-verify the pinned jq through the raw format
	. scripts/lib.sh && YARDLOCK_TOKEN=$$(token alice) services/tools/fetch.sh sandbox
apps-images: ## docker build both images with Yardlock base images pinned by digest
	scripts/build-images.sh alice sandbox
client-config: ## render client config: make client-config PERSONA=alice FEED=sandbox -> .state/client/
	client-config/render.sh $(or $(PERSONA),alice) $(or $(FEED),sandbox)

## cluster
.PHONY: cluster-up cluster-down cluster-test
cluster-up: ## create/converge the one-node kind cluster, Kyverno policy and netpol (needs the Yardlock stack)
	cluster/up.sh
cluster-down: ## delete only the demo kind cluster
	cluster/down.sh
cluster-test: ## scenario 12: Kyverno rejects non-Yardlock images, containerd has no Docker Hub fallback
	scenarios/12-kubernetes.sh

## scenarios 1, 2, 6, 7, 14, 15, 16
.PHONY: scenario-01 scenario-02 scenario-06 scenario-07 scenario-14 scenario-15 scenario-16 scenarios-core receiver-up receiver-down
scenario-01: ## scenario 1: shadow feed serves everything, shadow-report lists what enforce would block (needs the adopt feed in shadow mode)
	scenarios/01-shadow-mode.sh
scenario-02: ## scenario 2: seed dry run, then file the baseline (seed gate auto-approve needs the policy seed gate)
	scenarios/02-seed.sh
scenario-06: ## scenario 6: critical finding is rejected, high finding goes to review
	scenarios/06-vulnerable-version.sh
scenario-07: ## scenario 7: npm-heuristics flags an install script (core-js postinstall)
	scenarios/07-malware-heuristics.sh
scenario-14: ## scenario 14: SBOM per feed, changes, audit verify, anchors (as eve)
	scenarios/14-compliance.sh
scenario-15: ## scenario 15: yardlock mcp scripted agent session: check, request (as dana)
	scenarios/15-ai-agents.sh
scenario-16: ## scenario 16: signed webhook events reach the local receiver (needs a notification sink on the stack)
	scenarios/16-notifications.sh
scenarios-core: scenario-02 scenario-06 scenario-07 scenario-14 scenario-15 ## run the scenarios that need no stack changes (a prerequisite exits 77 for 01 and 16)
receiver-up: ## start the local webhook receiver (scenario 16)
	scripts/receiver/receiver.sh start
receiver-down: ## stop the local webhook receiver
	scripts/receiver/receiver.sh stop

## ci
.PHONY: ci-lint capture-ci scenario-03 scenario-04 scenario-05 scenario-13
ci-lint: ## lint ci/: YAML parses, images pinned by digest, shell parses (local, no network)
	ci/lint.sh
scenario-03: ## scenario 3: enforce: new npm dep refused with request link, why, request, bob approves, install works
	scenarios/03-enforce.sh
scenario-04: ## scenario 4: promotion sandbox->staging->prod: self-approval refused, promotes_from enforced, carol approves prod
	scenarios/04-promotion.sh
scenario-05: ## scenario 5: a release younger than the 7d gate is held in staging/prod (picks a real fresh release at run time)
	scenarios/05-release-age.sh
scenario-13: ## scenario 13: dana revokes a version, next npm ci fails, where-used shows who pulled it
	scenarios/13-incident.sh
capture-ci: ## re-run scenarios 3,4,5,13 and refresh their .expected.txt (ids, host and package names redacted)
	for n in 03-enforce 04-promotion 05-release-age 13-incident; do scenarios/$$n.sh >scenarios/$$n.expected.txt 2>/dev/null || exit 1; done

## infra
.PHONY: scenario-08 scenario-09 scenario-10 scenario-11 infra-scenarios
scenario-08: ## Go: build through GOPROXY, go.sum via sumdb pass-through, unapproved version refused
	scenarios/08-go.sh
scenario-09: ## Terraform: providers via network_mirror, module via registry, unapproved module refused
	scenarios/09-terraform.sh
scenario-10: ## Helm: repo alias + OCI chart, trivy-config review, helm-images inventory
	scenarios/10-helm.sh
scenario-11: ## OCI: digest-pinned pulls, approval is of a digest (a moved tag does not follow)
	scenarios/11-oci.sh
infra-scenarios: scenario-08 scenario-09 scenario-10 scenario-11 ## run scenarios 8-11

## walkthrough
.PHONY: walkthrough
walkthrough: scenario-02 scenario-03 scenario-04 scenario-05 scenario-06 scenario-07 scenario-08 scenario-09 scenario-10 scenario-11 cluster-test scenario-13 scenario-14 scenario-15 ## README walkthrough in order: every scenario that needs no extra stack config (not 01, 16; slow: scans queue, kind)
	@echo "walkthrough done (scenarios 1 and 16 need stack config: see docs/yardlock-prerequisites.md)"
