# Docs:
#   Output values                 https://developer.hashicorp.com/terraform/language/block/output

# Values given back once the vault is created, for the code that comes next.

# Used to store a secret in the vault.
# depends_on: wait until the private endpoint works, because the vault cannot be reached without it.
output "id" {
  description = "ID of the vault"
  value       = azurerm_key_vault.this.id
  depends_on  = [time_sleep.private_endpoint_ready]
}

# Used to read a secret from the vault (az keyvault secret show).
output "name" {
  description = "Name of the vault"
  value       = azurerm_key_vault.this.name
}
