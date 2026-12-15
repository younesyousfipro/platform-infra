# Docs:
#   azurerm_resource_group                 https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/resource_group
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   azurerm_federated_identity_credential  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/federated_identity_credential
#   GitLab OIDC to Azure                   https://docs.gitlab.com/ci/cloud_services/azure/
#   Managed identity trusting an IdP       https://learn.microsoft.com/entra/workload-id/workload-identity-federation-create-trust-user-assigned-managed-identity

# -----------------------------------------------------------------------------
# Identities: who the pipelines are.
#
# One identity per GitLab project, and the rule that lets a job of that project borrow it
# (OIDC: no password, branch main only). Their rights come in vending.tf.
# -----------------------------------------------------------------------------

locals {
  # One identity per GitLab project: the OIDC token of a job names its project, not its
  # pipeline. Identity name = GitLab project it trusts.
  pipeline_identities = {
    "orion-np-infra-id"     = "younesyousfipro-group/orion/platform-infra" # shared infra
    "microcrm-np-infra-id"  = "younesyousfipro-group/orion/microcrm-infra" # MicroCRM infra
    "microcrm-np-deploy-id" = "younesyousfipro-group/orion/microcrm"       # Helm deployment
  }
}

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
