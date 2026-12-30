# Docs:
#   azurerm_key_vault             https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/key_vault
#   azurerm_private_endpoint      https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/private_endpoint
#   azurerm_client_config (data)  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/client_config
#   Key vault network security    https://learn.microsoft.com/azure/key-vault/general/network-security
#   Soft delete, purge protection https://learn.microsoft.com/azure/key-vault/general/soft-delete-overview
#   time_sleep                    https://registry.terraform.io/providers/hashicorp/time/0.14.2/docs/resources/sleep
#   Key vault roles               https://learn.microsoft.com/azure/key-vault/general/rbac-guide

# -----------------------------------------------------------------------------
# A key vault built the same way every time: the vault and its private endpoint.
# Used by ELK (platform/) and MicroCRM (repository microcrm-infra).
#
# The standard it enforces, whoever calls it:
# - closed to the Internet: the private endpoint is the only way in, except for the services
#   trusted by Microsoft when the caller asks for it (allow_trusted_services);
# - access by Azure roles only;
# - a deleted vault or secret can be restored for 7 days, and nobody can shorten that.
# No role and no NSG rule here: the owner of the vault decides who reads it and from where.
# -----------------------------------------------------------------------------

# Tenant whose identities the vault trusts, read from the current login (pipeline or user).
data "azurerm_client_config" "current" {}

# The vault, where secrets are stored encrypted.
resource "azurerm_key_vault" "this" {
  name                = "${var.name_prefix}-kv-${var.name_suffix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"

  # Azure roles, not access policies: with a policy, any Contributor could let itself in.
  rbac_authorization_enabled = true

  # Closing public access still lets in the services Microsoft trusts: bypass = None closes
  # that door too. AzureServices opens it, for a caller that needs one of these services.
  public_network_access_enabled = false
  network_acls {
    default_action = "Deny"
    bypass         = var.allow_trusted_services ? "AzureServices" : "None"
  }

  # Both are final for this vault: the retention cannot change after creation, and purge
  # protection keeps the name taken for 7 days after a destroy (see name_suffix).
  soft_delete_retention_days = 7
  purge_protection_enabled   = true
}

# Private entry of the vault: an address in the caller's subnet, written in the shared DNS
# zone so that the usual name of the vault leads to it.
resource "azurerm_private_endpoint" "this" {
  name                          = "${var.name_prefix}-kv-pe"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  subnet_id                     = var.subnet_id
  custom_network_interface_name = "${var.name_prefix}-kv-pe-nic" # Azure default: a random suffix

  private_service_connection {
    name                           = "${var.name_prefix}-kv-psc"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"] # the only service of a key vault
    is_manual_connection           = false     # approved at once: same owner on both sides
  }

  private_dns_zone_group {
    name                 = "vaultcore"
    private_dns_zone_ids = [var.private_dns_zone_id]
  }
}

# Waits before the first secret is written: a machine that already looked up the name of the vault
# keeps its public address for up to 60 seconds, and the vault refuses whoever comes that way.
resource "time_sleep" "private_endpoint_ready" {
  create_duration = "90s"

  depends_on = [azurerm_private_endpoint.this]
}
