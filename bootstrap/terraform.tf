# Settings for Terraform itself, not for Azure: which versions may run this folder, so that
# every machine (Younes' laptop today, the runner later) gets the same behavior.
# The exact provider versions are pinned in .terraform.lock.hcl, which is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Azure resources (resource groups, storage, network, VMs, role assignments).
    # Major version 5: its upgrade guide changed how resource providers are registered,
    # see providers.tf.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # Entra ID objects: the groups of humans and their members (sub-piece 2c).
    # Separate provider because Entra ID is the directory, not an Azure resource.
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }
}
