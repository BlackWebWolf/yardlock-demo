# infra/terraform

Providers (`hashicorp/aws`, `hashicorp/random`, pinned) come from the Yardlock provider network mirror; the module
`cloudposse/label/null` (pinned) comes from the Yardlock module registry. Sources in the code stay public
(`cloudposse/label/null`); the CLI configuration decides where they are fetched.

The CLI configuration (`.terraformrc`) contains a token, so it is generated outside the repo, in `.state/`, by
`scripts/` / `scenarios/09-terraform.sh` (see `client-config/` for the template). Nothing is applied.

    make scenario-09        # init + validate + plan through Yardlock

See https://github.com/BlackWebWolf/yardlock/blob/main/docs/clients/terraform.md
