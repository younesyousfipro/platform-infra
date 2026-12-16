# Docs:
#   azurerm_client_config (data)           https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/client_config
#   Style guide, file names                https://developer.hashicorp.com/terraform/language/style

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
#
# Files of this folder (Terraform reads them all as one; the split is for people):
#   identities.tf  who the pipelines are: identities and their trust rules (OIDC)
#   groups.tf      who the people are: team groups, members and rights
#   vending.tf     what each pipeline receives: resource group, rights, roles it may grant
#   network.tf     where the runner lives: its network, subnets, NSGs, state private endpoints
#   dns.tf         private DNS zones, and their links to the runner's network
#   runner.tf      the runner VM (shared linux-vm module) and its SSH rule
#   variables.tf   values of the administrator's machine: IP, SSH public key
#   locals.tf      values used by several files: region, state storage accounts
#   main.tf        this map, and the current subscription (used by several files)
# -----------------------------------------------------------------------------

# Subscription of the az login session.
# Problem: the full ID of a storage account or of the subscription itself contains the
#          subscription ID (locals.tf, groups.tf).
# Answer:  read it from the session instead of writing it in the code.
data "azurerm_client_config" "current" {}
