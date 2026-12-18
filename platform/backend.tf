# Docs:
#   azurerm backend               https://developer.hashicorp.com/terraform/language/backend/azurerm

# Where the state of this folder lives: in the container "platform", the only one the
# platform pipeline may write (foundation/vending.tf).
# The login comes from the environment, as for the provider (providers.tf).
# The runner reaches this storage through its private endpoint: the storage refuses
# public access except from the admin IP.
terraform {
  backend "azurerm" {
    storage_account_name = "oriontfstatenp7njx"
    container_name       = "platform"
    key                  = "platform.tfstate"

    # Entra ID instead of an access key: the storage refuses access keys
    use_azuread_auth = true
  }
}
