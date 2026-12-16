# Docs:
#   azurerm backend               https://developer.hashicorp.com/terraform/language/backend/azurerm
#   Moving an existing state      https://developer.hashicorp.com/terraform/cli/commands/init#backend-initialization

# Terraform first needs to keep the state locally before the existence of the Azure storage.
# After creation of the storage resources, "terraform init -migrate-state" copies the state
# into it. Then the local copy is removed.
terraform {
  backend "azurerm" {
    storage_account_name = "oriontfstatenp7njx"
    container_name       = "bootstrap"
    key                  = "bootstrap.tfstate"

    # Same login as the provider (az login), with Entra ID instead of an access key:
    # the storage refuses access keys.
    use_cli          = true
    use_azuread_auth = true
  }
}
