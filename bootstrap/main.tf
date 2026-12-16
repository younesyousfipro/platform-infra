# Docs:
#   Storing the state in Azure    https://learn.microsoft.com/azure/developer/terraform/store-state-in-azure-storage
#   azurerm_storage_account       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/storage_account
#   azurerm_storage_container     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/storage_container
#   azurerm_management_lock       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/management_lock
#   azurerm_role_assignment       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   lifecycle (prevent_destroy)   https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle

# -----------------------------------------------------------------------------
# Bootstrap: where every Terraform state of the project is stored.
#
# One storage account per team, so that each team owns its state: the platform team
# (this repository) and the MicroCRM team (repository microcrm-infra). Each pipeline later
# gets a data right on its own container only (folder foundation/).
#
# Applied by hand, once, and never destroyed: losing a state means Terraform forgets
# everything it created. Its own state starts on the laptop, then moves into the
# container "bootstrap" (terraform init -migrate-state).
# -----------------------------------------------------------------------------

# Reads the account logged in with "az login" (younes@...). Its ID is used in part 4 to
# give that account the right to read and write the states.
data "azurerm_client_config" "current" {}

locals {
  location = "francecentral"

  # One state storage per team. "7njx" is a random suffix: storage names must be unique
  # in all of Azure.
  state_stores = {
    orion = {
      resource_group  = "orion-np-tfstate-rg"
      storage_account = "oriontfstatenp7njx"
    }
    microcrm = {
      resource_group  = "microcrm-np-tfstate-rg"
      storage_account = "microcrmtfstatenp7njx"
    }
  }

  containers = {
    bootstrap        = "orion"    # folders applied by hand: bootstrap/, foundation/
    platform         = "orion"    # folders applied by the platform pipeline: platform/, cluster-config/
    "microcrm-infra" = "microcrm" # repository microcrm-infra
  }
}

# -----------------------------------------------------------------------------
# 1. Resource groups: one per team, holding nothing but its state.
# -----------------------------------------------------------------------------

# Resource group of each team's state, separate from the resources it describes: deleting
# a resource group of resources never takes the state with it.
resource "azurerm_resource_group" "state" {
  for_each = local.state_stores

  name     = each.value.resource_group
  location = local.location
}

# -----------------------------------------------------------------------------
# 2. Storage accounts: the state files, locked down.
# -----------------------------------------------------------------------------

# Storage account of each team. A state holds secrets in clear, so: no access key (only
# Entra ID identities with a data role), no public blob, firewall open to the admin IP only.
# The runner will reach it through a private endpoint (folder foundation/).
resource "azurerm_storage_account" "state" {
  for_each = local.state_stores

  name                     = each.value.storage_account
  resource_group_name      = azurerm_resource_group.state[each.key].name
  location                 = local.location
  account_tier             = "Standard"
  account_replication_type = "LRS" # one datacenter is enough for a POC, ZRS in a company

  shared_access_key_enabled       = false
  default_to_oauth_authentication = true # the portal also uses Entra ID, not the keys

  # Firewall of the public entry: everyone is refused except the admin IP.
  network_rules {
    default_action = "Deny"
    ip_rules       = [var.admin_ip]
  }

  # A bad apply or a deleted file can be undone: every overwritten state is kept as a
  # version, and deleted blobs or containers can be restored for 7 days.
  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }

    container_delete_retention_policy {
      days = 7
    }
  }

  # terraform destroy refuses to run while this is here (Microsoft recommendation)
  lifecycle {
    prevent_destroy = true
  }
}

# Lock against deletion from outside Terraform (portal, az CLI), which prevent_destroy does
# not cover. Removing it is a deliberate act of an Owner.
resource "azurerm_management_lock" "state" {
  for_each = local.state_stores

  name       = "do-not-delete"
  scope      = azurerm_storage_account.state[each.key].id
  lock_level = "CanNotDelete"
  notes      = "Holds Terraform states: deleting it makes Terraform forget everything it created"
}

# -----------------------------------------------------------------------------
# 3. Containers: one per actor that applies, so that a data right can target it alone.
# -----------------------------------------------------------------------------

# Container (a folder of blobs) for the states of one actor. Private: no anonymous read.
resource "azurerm_storage_container" "state" {
  for_each = local.containers

  name                  = each.key
  storage_account_id    = azurerm_storage_account.state[each.value].id
  container_access_type = "private"
}

# -----------------------------------------------------------------------------
# 4. Data right of the administrator.
# -----------------------------------------------------------------------------

# Owner cannot read blobs: the administrator needs this data role to use the states.
# Given directly, not through a group, so that it does not depend on foundation/.
resource "azurerm_role_assignment" "admin_state" {
  scope                = azurerm_storage_account.state["orion"].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}
