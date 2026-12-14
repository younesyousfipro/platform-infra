# How Terraform talks to Azure. No credentials here: both providers reuse the session
# opened with "az login" (account younes@...), and the subscription is the default one of
# that session. Check it with "az account show" before any plan.

provider "azurerm" {
  features {}

  # Since azurerm 5.0, the provider registers no resource provider by default.
  # The bootstrap is the only code that runs with subscription-wide rights: it registers
  # every resource provider the whole platform needs, so that the pipelines, which only
  # have rights on their resource groups, never have to.
  resource_providers_to_register = [
    "Microsoft.Authorization",    # role assignments
    "Microsoft.Compute",          # VMs (runner, ELK)
    "Microsoft.ContainerService", # AKS
    "Microsoft.KeyVault",         # key vaults
    "Microsoft.ManagedIdentity",  # pipeline and resource identities
    "Microsoft.Network",          # VNets, private endpoints, DNS zones, gateway
    "Microsoft.Resources",        # resource groups
    "Microsoft.Storage",          # Terraform state
  ]
}

provider "azuread" {}
