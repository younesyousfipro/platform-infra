# Docs:
#   terraform block               https://developer.hashicorp.com/terraform/language/block/terraform
#   Version constraints           https://developer.hashicorp.com/terraform/language/expressions/version-constraints
#   Dependency lock file          https://developer.hashicorp.com/terraform/language/files/dependency-lock

# Settings for Terraform itself, not for Azure: which versions may run this folder, so that
# every machine gets the same behavior.
# The exact provider versions are pinned in .terraform.lock.hcl, which is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Azure resources. Major version 5: its upgrade guide changed how resource providers
    # are registered, see providers.tf.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
  }
}
