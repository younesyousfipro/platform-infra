# Docs:
#   azurerm provider settings     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs
#   Resource provider registration (5.0 change)  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/guides/5.0-upgrade-guide
#   Authenticating with the Azure CLI            https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/guides/azure_cli

# How Terraform talks to Azure. No credentials here: the provider reuses the session opened
# with "az login" (account younes@...), and the subscription is the default one of that
# session. Check it with "az account show" before any plan.

provider "azurerm" {
  features {}

  # The state storage accounts refuse access keys (see main.tf): Terraform must reach the
  # blobs with the Entra ID identity of the session instead.
  storage_use_azuread = true

  # Since azurerm 5.0, the provider registers no resource provider by default.
  # This folder is the first code that runs, with subscription-wide rights: it registers
  # every resource provider the whole platform needs, so that the pipelines, which only
  # have rights on their resource groups, never have to.
  resource_providers_to_register = [
    "Microsoft.Authorization",    # role assignments, locks
    "Microsoft.Compute",          # VMs (runner, ELK)
    "Microsoft.ContainerService", # AKS
    "Microsoft.KeyVault",         # key vaults
    "Microsoft.ManagedIdentity",  # pipeline and resource identities
    "Microsoft.Network",          # VNets, private endpoints, DNS zones, gateway
    "Microsoft.Resources",        # resource groups
    "Microsoft.Storage",          # Terraform state
  ]
}
