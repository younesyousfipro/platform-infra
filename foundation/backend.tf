# Docs:
#   azurerm backend               https://developer.hashicorp.com/terraform/language/backend/azurerm

# Where the state of this folder lives: in the container "bootstrap", next to the state of
# bootstrap/ (both folders are applied by hand). The storage exists already, so this state
# is born in Azure: no local copy, no migration.
terraform {
  backend "azurerm" {
    storage_account_name = "oriontfstatenp7njx"
    container_name       = "bootstrap"
    key                  = "foundation.tfstate"

    # Same login as the providers (az login), with Entra ID instead of an access key:
    # the storage refuses access keys.
    use_cli          = true
    use_azuread_auth = true
  }
}
