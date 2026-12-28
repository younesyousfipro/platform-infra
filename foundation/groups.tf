# Docs:
#   azuread_user (data source)             https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/data-sources/user
#   azuread_group                          https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/resources/group
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   Azure built-in roles                   https://learn.microsoft.com/azure/role-based-access-control/built-in-roles

# -----------------------------------------------------------------------------
# Groups: who the people are, and what each team may do.
#
# One group per team in Entra ID (the directory of the tenant), its members, and its rights
# in Azure. A person never receives a right directly: joining a team = one line in members.
# -----------------------------------------------------------------------------

locals {
  # One group per team: rights go to groups, never to a person. Younes wears both hats.
  team_groups = {
    "orion-np-platform-grp"  = "Platform team: shared infrastructure (network, AKS, ELK, state)"
    "microcrm-np-devops-grp" = "MicroCRM team: its infrastructure and its namespaces in AKS"
  }

  # Rights of each team group (people, not pipelines).
  # Problem: a person needs more room than a pipeline (read logs, fix by hand, apply
  #          bootstrap/ and foundation/), but the right must stay with the team, not the person.
  # Answer:  rights given to the groups below; joining a team = one line in members.
  # Writer on the MicroCRM namespaces is given by cluster-config/, which creates them.
  subscription_scope = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"

  team_rights = {
    # Platform team: applies bootstrap/ and foundation/ (resource groups, rights everywhere)
    "platform-owner" = {
      group = "orion-np-platform-grp"
      role  = "Owner"
      scope = local.subscription_scope
    }
    # Owner gives no data right: reading and writing the platform states needs this one
    "platform-state" = {
      group = "orion-np-platform-grp"
      role  = "Storage Blob Data Contributor"
      scope = local.state_storage_account_ids["orion"]
    }
    # Administers the shared cluster (the resource group holds that cluster only)
    "platform-cluster-admin" = {
      group = "orion-np-platform-grp"
      role  = "Azure Kubernetes Service RBAC Cluster Admin"
      scope = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
    }
    # Reads the ELK secrets (SSH key), which Owner does not allow; only the pipeline writes them
    "platform-elk-secrets" = {
      group = "orion-np-platform-grp"
      role  = "Key Vault Secrets User"
      scope = azurerm_resource_group.pipeline["orion-np-monitoring-rg"].id
    }
    # MicroCRM team: sees its infrastructure, the pipeline changes it
    "microcrm-reader" = {
      group = "microcrm-np-devops-grp"
      role  = "Reader"
      scope = azurerm_resource_group.pipeline["microcrm-np-rg"].id
    }
    # Imports the Let's Encrypt certificate into its key vault by hand
    "microcrm-certificates" = {
      group = "microcrm-np-devops-grp"
      role  = "Key Vault Certificates Officer"
      scope = azurerm_resource_group.pipeline["microcrm-np-rg"].id
    }
    # Downloads the connection file of the cluster (kubeconfig). Alone, it opens nothing: the
    # rights inside come with the namespaces (cluster-config/)
    "microcrm-cluster-user" = {
      group = "microcrm-np-devops-grp"
      role  = "Azure Kubernetes Service Cluster User Role"
      scope = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
    }
    # Reads the team's state and releases a stuck state lock by hand
    "microcrm-state" = {
      group = "microcrm-np-devops-grp"
      role  = "Storage Blob Data Contributor"
      scope = local.state_storage_account_ids["microcrm"]
    }
  }
}

# Younes's daily account, found by its alias (the part before the @): the tenant domain
# never appears in the code.
data "azuread_user" "younes" {
  mail_nickname = "younes"
}

# Group of each team. Security group: it holds people and receives Azure rights, no mailbox.
resource "azuread_group" "team" {
  for_each = local.team_groups

  display_name     = each.key
  description      = each.value
  security_enabled = true

  # Entra accepts two groups with the same name: refuse it, so that a lost state cannot
  # silently create a twin.
  prevent_duplicate_names = true

  # Named explicitly: otherwise the owner is whoever runs Terraform.
  owners = [data.azuread_user.younes.object_id]

  # Declared here only, never with azuread_group_member as well: mixing both removes members.
  members = [data.azuread_user.younes.object_id]
}

# Right of each team group, read from team_rights.
resource "azurerm_role_assignment" "team" {
  for_each = local.team_rights

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azuread_group.team[each.value.group].object_id
  principal_type       = "Group"
}
