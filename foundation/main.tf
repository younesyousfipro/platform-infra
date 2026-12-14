# Docs:
#   azurerm_resource_group                 https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/resource_group
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   azurerm_federated_identity_credential  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/federated_identity_credential
#   GitLab OIDC to Azure                   https://docs.gitlab.com/ci/cloud_services/azure/
#   Managed identity trusting an IdP       https://learn.microsoft.com/entra/workload-id/workload-identity-federation-create-trust-user-assigned-managed-identity
#   azuread_user (data source)             https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/data-sources/user
#   azuread_group                          https://registry.terraform.io/providers/hashicorp/azuread/3.10.0/docs/resources/group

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
