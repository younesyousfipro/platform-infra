# Docs:
#   Module providers              https://developer.hashicorp.com/terraform/language/modules/develop/providers

# Providers this module needs. A module states a minimum version only: the exact version is
# pinned by the folder that calls it (its .terraform.lock.hcl), not here.
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.16"
    }

    # Waits between two steps (time_sleep in main.tf)
    time = {
      source  = "hashicorp/time"
      version = ">= 0.14"
    }
  }
}
