# Docs:
#   azurerm provider settings     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs
#   azuread provider settings     https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs
#   azuread with the Azure CLI    https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/guides/azure_cli

# How Terraform talks to Azure and to Entra ID. No credentials here: both providers reuse
# the session opened with "az login" (account younes@...). The subscription and the tenant
# are the default ones of that session. Check them with "az account show" before any plan.

# Azure resources. Nothing to register: bootstrap/ already registered every resource
# provider the platform needs.
provider "azurerm" {
  features {}
}

# Entra ID: same session, same tenant.
provider "azuread" {}
