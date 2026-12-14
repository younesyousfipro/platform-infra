# Docs:
#   terraform block               https://developer.hashicorp.com/terraform/language/block/terraform
#   Version constraints           https://developer.hashicorp.com/terraform/language/expressions/version-constraints
#   Dependency lock file          https://developer.hashicorp.com/terraform/language/files/dependency-lock

# Settings for Terraform itself, not for Azure: which versions may run this folder, so that
# every machine gets the same behavior. Same versions as bootstrap/.
# The exact provider versions are pinned in .terraform.lock.hcl, which is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Azure resources (resource groups, identities, role assignments, network, VMs)
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # Entra ID, the directory of the tenant: groups and their members.
    # A group is not an Azure resource, hence a second provider.
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }
}
