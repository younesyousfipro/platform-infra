# Docs:
#   azurerm_resource_group                 https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/resource_group
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   azurerm_federated_identity_credential  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/federated_identity_credential
#   GitLab OIDC to Azure                   https://docs.gitlab.com/ci/cloud_services/azure/
#   Managed identity trusting an IdP       https://learn.microsoft.com/entra/workload-id/workload-identity-federation-create-trust-user-assigned-managed-identity
#   azuread_user (data source)             https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/data-sources/user
#   azuread_group                          https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/resources/group
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   azurerm_storage_container (data)       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/storage_container
#   azurerm_role_definition (data)         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/role_definition
#   Delegate role assignments (conditions) https://learn.microsoft.com/azure/role-based-access-control/delegate-role-assignments-examples
#   Azure built-in roles                   https://learn.microsoft.com/azure/role-based-access-control/built-in-roles
#   AKS roles at resource group scope      https://learn.microsoft.com/azure/aks/concepts-identity
#   Subscription vending (CAF)             https://learn.microsoft.com/azure/cloud-adoption-framework/ready/landing-zone/design-area/subscription-vending

# -----------------------------------------------------------------------------
# Foundation: everything a pipeline must find ready before its first job.
#
# GitLab decides which jobs to run; our runner (a VM in Azure) executes them. To reach
# Azure, a job borrows the identity of its GitLab project (OIDC: no password), and only
# if it runs on main and asks GitLab for a token. So a pipeline can never create:
#   - the runner it runs on, nor the identity it logs in with: both must exist first;
#   - its own rights: a pipeline that grants itself rights sets its own limits. A right
#     is given on a resource group, so each pipeline's resource group is created here,
#     empty, with the right on it; the pipeline then fills it, and nothing else;
#   - the team groups in Entra ID (platform team, MicroCRM team), which hold the people
#     and their rights: deciding who joins which team is not a pipeline's job.
#
# All of it is applied by hand, with the administrator's account (az login).
# Unlike bootstrap/, this folder can be destroyed and rebuilt: nothing in it holds data.
# -----------------------------------------------------------------------------

locals {
  location = "francecentral"

  # One identity per GitLab project: the OIDC token of a job names its project, not its
  # pipeline. Identity name = GitLab project it trusts.
  pipeline_identities = {
    "orion-np-infra-id"     = "younesyousfipro-group/orion/platform-infra" # shared infra
    "microcrm-np-infra-id"  = "younesyousfipro-group/orion/microcrm-infra" # MicroCRM infra
    "microcrm-np-deploy-id" = "younesyousfipro-group/orion/microcrm"       # Helm deployment
  }

  # One group per team: rights go to groups, never to a person. Younes wears both hats.
  team_groups = {
    "orion-np-platform-grp"  = "Platform team: shared infrastructure (network, AKS, ELK, state)"
    "microcrm-np-devops-grp" = "MicroCRM team: its infrastructure and its namespaces in AKS"
  }

  # Resource groups handed to each pipeline (section 3).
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
  # Answer:  one container per pipeline, in the storage account of its team.
  pipeline_state_containers = {
    "orion-np-infra-id" = {
      resource_group  = "orion-np-tfstate-rg"
      storage_account = "oriontfstatenp7njx"
      container       = "platform"
    }
    "microcrm-np-infra-id" = {
      resource_group  = "microcrm-np-tfstate-rg"
      storage_account = "microcrmtfstatenp7njx"
      container       = "microcrm-infra"
    }
  }

  # Roles each infra pipeline may grant, and to whom.
  # Each entry reads: identity of the pipeline = where it may grant, which roles, to whom.
  # Problem: some rights target resources the pipeline creates itself, later (the gateway
  #          reads the MicroCRM key vault). Granting them here is impossible: no target yet.
  # Answer:  the pipeline grants them, but only the roles and principal types listed here.
  #          No person: rights go to identities and groups, never to a user.
  pipeline_role_delegations = {
    "orion-np-infra-id" = {
      resource_group = "orion-np-aks-rg"
      roles = [
        "Network Contributor",                  # AKS identity on the AKS VNet
        "Azure Kubernetes Service RBAC Writer", # deployment identity and MicroCRM team on their namespaces
      ]
      # Group: the MicroCRM team receives its namespaces from this pipeline (cluster-config/)
      principal_types = ["ServicePrincipal", "Group"]
    }
    "microcrm-np-infra-id" = {
      resource_group = "microcrm-np-rg"
      roles = [
        "Key Vault Secrets User", # gateway reads the TLS certificate in the MicroCRM key vault
      ]
      principal_types = ["ServicePrincipal"]
    }
  }
  # Private DNS Zone Contributor for AKS on the azmk8s zone: delegated in step 2e, on the zone
  # itself (it lives in orion-np-dns-rg, not in the AKS resource group).

  # Rights of each team group (people, not pipelines).
  # Problem: a person needs more room than a pipeline (read logs, fix by hand, apply
  #          bootstrap/ and foundation/), but the right must stay with the team, not the person.
  # Answer:  rights given to the groups of section 2; joining a team = one line in members.
  # Writer on the MicroCRM namespaces comes with cluster-config/ (the namespaces do not exist yet).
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
      scope = "${local.subscription_scope}/resourceGroups/orion-np-tfstate-rg/providers/Microsoft.Storage/storageAccounts/oriontfstatenp7njx"
    }
    # Administers the shared cluster (the resource group holds that cluster only)
    "platform-cluster-admin" = {
      group = "orion-np-platform-grp"
      role  = "Azure Kubernetes Service RBAC Cluster Admin"
      scope = azurerm_resource_group.pipeline["orion-np-aks-rg"].id
    }
    # MicroCRM team: sees its infrastructure, the pipeline changes it
    "microcrm-reader" = {
      group = "microcrm-np-devops-grp"
      role  = "Reader"
      scope = azurerm_resource_group.pipeline["microcrm-np-rg"].id
    }
    # Imports the Let's Encrypt certificate into its key vault by hand (piece 8)
    "microcrm-certificates" = {
      group = "microcrm-np-devops-grp"
      role  = "Key Vault Certificates Officer"
      scope = azurerm_resource_group.pipeline["microcrm-np-rg"].id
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

# -----------------------------------------------------------------------------
# 1. Pipeline identities.
# -----------------------------------------------------------------------------

# Resource group of the pipeline identities. No pipeline gets any right on it: otherwise a
# pipeline could add a trust rule to its own identity and open Azure to any branch.
resource "azurerm_resource_group" "identity" {
  name     = "orion-np-identity-rg"
  location = local.location
}

# Identity of each pipeline, an account for a program rather than a person. It has no
# password or key: a job borrows it with the token GitLab signs for it (rule below).
# User-assigned, so that it lives on its own, outside the resources the pipeline creates.
resource "azurerm_user_assigned_identity" "pipeline" {
  for_each = local.pipeline_identities

  name                = each.key
  resource_group_name = azurerm_resource_group.identity.name
  location            = local.location
}

# Trust rule of each identity: Azure hands the identity over to a job only if its GitLab
# token matches all three fields exactly. Branch "main" only, no wildcard: a job on any
# other branch is refused, so only reviewed and merged code reaches Azure.
resource "azurerm_federated_identity_credential" "gitlab_main" {
  for_each = local.pipeline_identities

  name                      = "gitlab-main"
  user_assigned_identity_id = azurerm_user_assigned_identity.pipeline[each.key].id

  # Who signs the token: GitLab.com
  issuer = "https://gitlab.com"

  # Which job: this project, branch main
  subject = "project_path:${each.value}:ref_type:branch:ref:main"

  # For whom the token is meant: Microsoft's default value. The job must request the same
  # one (id_tokens: aud).
  audience = ["api://AzureADTokenExchange"]
}

# -----------------------------------------------------------------------------
# 2. Team groups in Entra ID (who belongs to which team; their rights come with step 2d).
# -----------------------------------------------------------------------------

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

# -----------------------------------------------------------------------------
# 3. Vending: each pipeline receives an empty resource group and the rights to fill it.
#
# The platform sets the limits, the pipeline is free inside them. Example: the MicroCRM
# pipeline creates its key vault in microcrm-np-rg, and cannot touch the cluster.
# Rights that need a target created later wait for it (network: step 2e; namespaces:
# cluster-config/).
# -----------------------------------------------------------------------------

# Subscription of the az login session.
# Problem: to target a container, we need the full ID of its storage account, which contains
#          the subscription ID.
# Answer:  read it from the session instead of writing it in the code.
data "azurerm_client_config" "current" {}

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
  storage_account_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}/resourceGroups/${each.value.resource_group}/providers/Microsoft.Storage/storageAccounts/${each.value.storage_account}"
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

# Right of each infra pipeline to grant a few roles on its own resource group.
# Problem: Role Based Access Control Administrator alone grants any role (Owner included),
#          to anyone, so a merge request could open the whole resource group.
# Answer:  a condition, checked by Azure on every grant and every removal: only the roles
#          and principal types listed in pipeline_role_delegations. Anything else is refused.
# The pipeline must set principal_type on each role assignment it creates, or Azure cannot
# check the type and refuses.
resource "azurerm_role_assignment" "pipeline_role_delegation" {
  for_each = local.pipeline_role_delegations

  scope                = azurerm_resource_group.pipeline[each.value.resource_group].id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.pipeline[each.key].principal_id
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

# -----------------------------------------------------------------------------
# 4. Rights of the team groups.
# -----------------------------------------------------------------------------

# Right of each team group, read from team_rights.
resource "azurerm_role_assignment" "team" {
  for_each = local.team_rights

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azuread_group.team[each.value.group].object_id
  principal_type       = "Group"
}
