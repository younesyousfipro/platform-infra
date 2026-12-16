# Docs:
#   azurerm_resource_group                 https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/resource_group
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   azurerm_storage_container (data)       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/storage_container
#   azurerm_role_definition (data)         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/role_definition
#   Delegate role assignments (conditions) https://learn.microsoft.com/azure/role-based-access-control/delegate-role-assignments-examples
#   Azure built-in roles                   https://learn.microsoft.com/azure/role-based-access-control/built-in-roles
#   AKS roles at resource group scope      https://learn.microsoft.com/azure/aks/concepts-identity
#   Subscription vending (CAF)             https://learn.microsoft.com/azure/cloud-adoption-framework/ready/landing-zone/design-area/subscription-vending
#   VNet peering permissions               https://learn.microsoft.com/azure/virtual-network/virtual-network-manage-peering
#   moved block                            https://developer.hashicorp.com/terraform/language/moved

# -----------------------------------------------------------------------------
# Vending: what each pipeline receives before its first job.
#
# An empty resource group and the rights to fill it, a right on its own state, the rights
# to connect its VNets to the shared network, and the few roles it may grant itself.
# The platform sets the limits, the pipeline is free inside them.
# Example: the MicroCRM pipeline creates its key vault in microcrm-np-rg, and cannot touch
# the cluster. Rights on the namespaces wait for the cluster: cluster-config/ gives them.
# -----------------------------------------------------------------------------

locals {
  # Resource groups handed to each pipeline.
  # Each line reads: name of the resource group = identity of the pipeline that fills it.
  # Problem: without a written list, who fills which resource group is only found by reading
  #          the rights one by one.
  # Answer:  one table, used both to create the resource groups and to give the rights.
  # No orion-np-aks-nodes-rg here: the AKS service creates it with the cluster (it refuses an
  # existing one) and deletes it with the cluster. Nobody else manages it.
  pipeline_resource_groups = {
    "orion-np-ingress-rg"    = "orion-np-infra-id"    # application gateway
    "orion-np-aks-rg"        = "orion-np-infra-id"    # shared cluster
    "orion-np-monitoring-rg" = "orion-np-infra-id"    # ELK
    "microcrm-np-rg"         = "microcrm-np-infra-id" # MicroCRM key vault, private endpoint
  }

  # State container of each infra pipeline, created by bootstrap/.
  # Each entry reads: identity of the pipeline = where its state lives.
  # Problem: each pipeline must find its own state, and only its own.
  # Answer:  one container per pipeline, in the storage account of its team (locals.tf).
  pipeline_state_containers = {
    "orion-np-infra-id"    = { team = "orion", container = "platform" }
    "microcrm-np-infra-id" = { team = "microcrm", container = "microcrm-infra" }
  }

  # Rights of each infra pipeline on the shared network of foundation/.
  # Each entry reads: name = which pipeline, which role, on what.
  # Problem: a pipeline connects the VNets it creates to the runner (a peering is written on
  #          both VNets) and registers private addresses in the shared DNS zones. The runner
  #          VNet and the zones belong to foundation/.
  # Answer:  a role on each shared resource it connects to, and on nothing else.
  # Limit: Network Contributor allows more than a peering (deleting a subnet of the runner
  # VNet, for example). A custom role limited to peering actions would close it.
  pipeline_network_rights = {
    # Peerings of the aks and monitoring VNets with the runner VNet
    "platform-cicd-vnet" = {
      identity = "orion-np-infra-id"
      role     = "Network Contributor"
      scope    = azurerm_virtual_network.cicd.id
    }
    # Links of the aks, ingress and monitoring VNets; key vault and storage private endpoints;
    # AKS API (the AKS documentation creates the link of the cluster VNet in its example)
    "platform-dns-vaultcore" = {
      identity = "orion-np-infra-id"
      role     = "Private DNS Zone Contributor"
      scope    = azurerm_private_dns_zone.private["vaultcore"].id
    }
    "platform-dns-blob" = {
      identity = "orion-np-infra-id"
      role     = "Private DNS Zone Contributor"
      scope    = azurerm_private_dns_zone.private["blob"].id
    }
    "platform-dns-azmk8s" = {
      identity = "orion-np-infra-id"
      role     = "Private DNS Zone Contributor"
      scope    = azurerm_private_dns_zone.private["azmk8s"].id
    }
    # Peering of the MicroCRM VNet with the runner VNet
    "microcrm-cicd-vnet" = {
      identity = "microcrm-np-infra-id"
      role     = "Network Contributor"
      scope    = azurerm_virtual_network.cicd.id
    }
    # Address of the MicroCRM key vault private endpoint
    "microcrm-dns-vaultcore" = {
      identity = "microcrm-np-infra-id"
      role     = "Private DNS Zone Contributor"
      scope    = azurerm_private_dns_zone.private["vaultcore"].id
    }
  }

  # Roles each infra pipeline may grant, where, and to whom.
  # Each entry reads: name = which pipeline, on what, which roles, to which principal types.
  # Problem: some rights target resources the pipeline creates itself, later (the gateway
  #          reads the MicroCRM key vault). Granting them here is impossible: no target yet.
  # Answer:  the pipeline grants them, but only the roles and principal types listed here.
  #          No person: rights go to identities and groups, never to a user.
  pipeline_role_delegations = {
    "platform-aks-rg" = {
      identity = "orion-np-infra-id"
      scope    = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
      roles = [
        "Network Contributor",                  # AKS identity on the AKS VNet
        "Azure Kubernetes Service RBAC Writer", # deployment identity and MicroCRM team on their namespaces
      ]
      # Group: the MicroCRM team receives its namespaces from this pipeline (cluster-config/)
      principal_types = ["ServicePrincipal", "Group"]
    }
    "platform-ingress-rg" = {
      identity = "orion-np-infra-id"
      scope    = azurerm_resource_group.pipeline["orion-np-ingress-rg"].id
      roles = [
        "Network Contributor", # MicroCRM pipeline on the ingress VNet, for its peering
      ]
      principal_types = ["ServicePrincipal"]
    }
    # On the zone itself: it lives in orion-np-dns-rg, not in the AKS resource group
    "platform-azmk8s-zone" = {
      identity = "orion-np-infra-id"
      scope    = azurerm_private_dns_zone.private["azmk8s"].id
      roles = [
        "Private DNS Zone Contributor", # AKS identity writes the address of its API
      ]
      principal_types = ["ServicePrincipal"]
    }
    "microcrm-rg" = {
      identity = "microcrm-np-infra-id"
      scope    = azurerm_resource_group.pipeline["microcrm-np-rg"].id
      roles = [
        "Key Vault Secrets User", # gateway reads the TLS certificate in the MicroCRM key vault
      ]
      principal_types = ["ServicePrincipal"]
    }
  }

  # The same lists, written the way the condition expects them: role GUIDs, quoted types.
  delegation_condition_values = {
    for identity, delegation in local.pipeline_role_delegations : identity => {
      role_ids        = join(", ", [for role in delegation.roles : basename(data.azurerm_role_definition.delegable[role].role_definition_id)])
      principal_types = join(", ", [for type in delegation.principal_types : "'${type}'"])
    }
  }
}

# Empty resource group of each pipeline.
# Problem: a right is given on a resource group, so the group must exist before the right.
#          And a pipeline that created its own resource group would draw its own limits.
# Answer:  foundation/ creates them empty, and the pipeline fills them (vending).
# Consequence: destroying foundation/ fails while a pipeline still has resources in its group,
# so pipelines are destroyed first.
resource "azurerm_resource_group" "pipeline" {
  for_each = local.pipeline_resource_groups

  name     = each.key
  location = local.location
}

# Right of each pipeline on its own resource groups.
# Problem: the pipeline must create, change and delete anything in its resource groups,
#          and nothing anywhere else.
# Answer:  Contributor on its resource groups only. Contributor cannot grant rights: that
#          needs a separate role, limited by a condition.
resource "azurerm_role_assignment" "pipeline_contributor" {
  for_each = local.pipeline_resource_groups

  scope                = azurerm_resource_group.pipeline[each.key].id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline[each.value].principal_id
  principal_type       = "ServicePrincipal" # a managed identity is a service principal in Entra ID
}

# State container of each infra pipeline, looked up by name.
# Problem: we need the container's ID, and to know it exists; but looking up the storage
#          account would copy its access keys into this state.
# Answer:  look up the container alone. If it is missing, the plan fails right away.
data "azurerm_storage_container" "pipeline_state" {
  for_each = local.pipeline_state_containers

  name               = each.value.container
  storage_account_id = local.state_storage_account_ids[each.value.team]
}

# Right of each infra pipeline on its own state.
# Problem: a role on the whole storage account gives access to its keys, so to every state
#          in it: the MicroCRM pipeline could read the platform state.
# Answer:  a data right on its own container only.
resource "azurerm_role_assignment" "pipeline_state" {
  for_each = local.pipeline_state_containers

  scope                = data.azurerm_storage_container.pipeline_state[each.key].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# Right of each infra pipeline on the shared network, read from pipeline_network_rights.
resource "azurerm_role_assignment" "pipeline_network" {
  for_each = local.pipeline_network_rights

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.pipeline[each.value.identity].principal_id
  principal_type       = "ServicePrincipal"
}

# Right of the platform pipeline to administer the cluster.
# Problem: the platform pipeline creates the namespaces and their rights (cluster-config/),
#          but the cluster does not exist yet. Letting the pipeline grant this role itself
#          would let any merge request give Cluster Admin to anyone.
# Answer:  given here, by a person, on the resource group, which holds that cluster only
#          (same effect). A rare and powerful role is never granted by a pipeline.
resource "azurerm_role_assignment" "platform_cluster_admin" {
  scope                = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = azurerm_user_assigned_identity.pipeline["orion-np-infra-id"].principal_id
  principal_type       = "ServicePrincipal"
}

# Right of the MicroCRM deployment pipeline to connect to the cluster.
# Problem: to deploy with Helm, the pipeline needs the cluster's connection file (kubeconfig).
# Answer:  Cluster User on the resource group of the cluster. Alone, it opens nothing: what
#          the pipeline may do inside comes with its namespaces (cluster-config/).
resource "azurerm_role_assignment" "deploy_cluster_user" {
  scope                = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
  role_definition_name = "Azure Kubernetes Service Cluster User Role"
  principal_id         = azurerm_user_assigned_identity.pipeline["microcrm-np-deploy-id"].principal_id
  principal_type       = "ServicePrincipal"
}

# Built-in roles a pipeline may grant, looked up by name.
# Problem: the condition below names roles by GUID, unreadable in the code.
# Answer:  write the names, let Azure give the GUIDs.
data "azurerm_role_definition" "delegable" {
  for_each = toset(flatten([for delegation in local.pipeline_role_delegations : delegation.roles]))

  name = each.key
}

# Right of each infra pipeline to grant a few roles, where pipeline_role_delegations says.
# Problem: Role Based Access Control Administrator alone grants any role (Owner included),
#          to anyone, so a merge request could open the whole resource group.
# Answer:  a condition, checked by Azure on every grant and every removal: only the roles
#          and principal types listed in pipeline_role_delegations. Anything else is refused.
# The pipeline must set principal_type on each role assignment it creates, or Azure cannot
# check the type and refuses.
resource "azurerm_role_assignment" "pipeline_role_delegation" {
  for_each = local.pipeline_role_delegations

  scope                = each.value.scope
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.pipeline[each.value.identity].principal_id
  principal_type       = "ServicePrincipal"

  # Microsoft example "Constrain roles and principal types". Two blocks:
  #   - write (grant):   allowed only if the requested role and type are in the lists;
  #   - delete (remove): allowed only if the existing assignment is in the lists.
  condition_version = "2.0"
  condition         = <<-EOT
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
     )
     OR
     (
      @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.delegation_condition_values[each.key].role_ids}}
      AND
      @Request[Microsoft.Authorization/roleAssignments:PrincipalType] ForAnyOfAnyValues:StringEqualsIgnoreCase {${local.delegation_condition_values[each.key].principal_types}}
     )
    )
    AND
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
     )
     OR
     (
      @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.delegation_condition_values[each.key].role_ids}}
      AND
      @Resource[Microsoft.Authorization/roleAssignments:PrincipalType] ForAnyOfAnyValues:StringEqualsIgnoreCase {${local.delegation_condition_values[each.key].principal_types}}
     )
    )
  EOT
}

# The two delegations above were first keyed by identity, before a pipeline could delegate
# in several places. moved renames them in the state: without it, Terraform would delete
# and recreate them, and Azure may refuse the new one while the old one still exists.
moved {
  from = azurerm_role_assignment.pipeline_role_delegation["orion-np-infra-id"]
  to   = azurerm_role_assignment.pipeline_role_delegation["platform-aks-rg"]
}

moved {
  from = azurerm_role_assignment.pipeline_role_delegation["microcrm-np-infra-id"]
  to   = azurerm_role_assignment.pipeline_role_delegation["microcrm-rg"]
}
