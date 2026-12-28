# Docs:
#   terraform block               https://developer.hashicorp.com/terraform/language/block/terraform
#   Version constraints           https://developer.hashicorp.com/terraform/language/expressions/version-constraints
#   Dependency lock file          https://developer.hashicorp.com/terraform/language/files/dependency-lock

# Settings for Terraform itself: which versions may run this folder. Same versions as
# platform/. The exact provider versions are pinned in .terraform.lock.hcl, which is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Looks the cluster up
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # Creates the namespaces, inside the cluster
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
  }
}
