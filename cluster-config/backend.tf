# Docs:
#   azurerm backend               https://developer.hashicorp.com/terraform/language/backend/azurerm

# Where the state of this folder lives: same container as platform/ (same pipeline), in a
# file of its own, so that a change in the cluster never touches the state of the network.
# The login comes from the environment, as for the providers (providers.tf).
terraform {
  backend "azurerm" {
    storage_account_name = "oriontfstatenp7njx"
    container_name       = "platform"
    key                  = "cluster-config.tfstate"

    # Entra ID instead of an access key: the storage refuses access keys
    use_azuread_auth = true
  }
}
