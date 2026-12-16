# Docs:
#   Local values (style guide)             https://developer.hashicorp.com/terraform/language/style

# Values used by several files of this folder. A value used by one file only is defined at
# the top of that file (HashiCorp style guide).
locals {
  # Region of every resource of this folder (West Europe refused for this new tenant)
  location = "francecentral"

  # Terraform state storage account of each team, created by bootstrap/.
  # Used by vending.tf (each pipeline's right on its container), groups.tf (team rights) and
  # network.tf (private endpoints of the runner).
  # Problem: looking the storage accounts up (data source) would copy their access keys
  #          into this state.
  # Answer:  build their IDs from their names and the current subscription.
  state_storage_accounts = {
    orion    = { resource_group = "orion-np-tfstate-rg", name = "oriontfstatenp7njx" }
    microcrm = { resource_group = "microcrm-np-tfstate-rg", name = "microcrmtfstatenp7njx" }
  }
  state_storage_account_ids = {
    for team, storage in local.state_storage_accounts :
    team => "/subscriptions/${data.azurerm_client_config.current.subscription_id}/resourceGroups/${storage.resource_group}/providers/Microsoft.Storage/storageAccounts/${storage.name}"
  }
}
