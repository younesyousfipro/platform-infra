# Docs:
#   azurerm provider settings     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs
#   azurerm with OIDC             https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/guides/service_principal_oidc

# How Terraform talks to Azure. Nothing about the login here: whoever runs this folder
# brings it, through environment variables.
#   - the pipeline (the normal way): OIDC as orion-np-infra-id, see .gitlab-ci.yml;
#   - a person (break glass): the "az login" session, the provider's default.
# Same code in both cases, so what the pipeline applies is what a person would read.
# Nothing to register: bootstrap/ already registered every resource provider.
provider "azurerm" {
  features {}
}
