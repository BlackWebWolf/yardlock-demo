# Acme Shop infra skeleton. Nothing here is ever applied by the demo: `terraform init` and `plan` only,
# through Yardlock (provider network mirror + module registry), with no cloud credentials.

provider "aws" {
  region = "eu-west-1"

  # Offline provider: plan never needs real credentials or an account.
  access_key                  = "demo"
  secret_key                  = "demo"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

# A registry module, resolved through the terraform-module format (pinned).
module "label" {
  source  = "cloudposse/label/null"
  version = "0.25.0"

  namespace   = "acme"
  environment = "sandbox"
  name        = "shop"
}

resource "random_id" "suffix" {
  byte_length = 3
}

resource "aws_s3_bucket" "assets" {
  bucket = "${module.label.id}-assets-${random_id.suffix.hex}"
  tags   = module.label.tags
}

output "bucket_name_prefix" {
  value = module.label.id
}
