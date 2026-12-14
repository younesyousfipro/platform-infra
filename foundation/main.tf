# Docs:
#   azurerm_resource_group        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/resource_group

# -----------------------------------------------------------------------------
# Foundation: what a pipeline cannot create for itself.
#
# The pipelines run on the GitLab runner and log in to Azure with their own identity. So
# neither the runner nor those identities can come from a pipeline: they are created here,
# by hand, with the administrator's account. Same for the groups of humans, the empty
# resource groups of each pipeline and the rights on them.
#
# Unlike bootstrap/, this folder can be destroyed and rebuilt: nothing in it holds data.
# -----------------------------------------------------------------------------

locals {
  location = "francecentral"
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
