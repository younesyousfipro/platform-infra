# Docs:
#   Module blocks                          https://developer.hashicorp.com/terraform/language/block/module
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   NSG on private endpoints               https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy

# -----------------------------------------------------------------------------
# ELK: the logs of the platform, on one VM, and the key vault that holds its secrets.
# -----------------------------------------------------------------------------

# Key vault of ELK: holds the SSH key of its VM. Closed to the Internet by the module.
module "elk_key_vault" {
  source = "../modules/key-vault"

  name_prefix         = "orion-np-elk"
  name_suffix         = "7njx" # vault names must be unique in all of Azure
  resource_group_name = data.azurerm_resource_group.platform["monitoring"].name
  location            = data.azurerm_resource_group.platform["monitoring"].location
  subnet_id           = azurerm_subnet.platform["monitoring-pe"].id
  private_dns_zone_id = data.azurerm_private_dns_zone.vaultcore.id
}

# Lets the runner reach the key vault, in HTTPS: the pipeline writes and reads the secrets, and
# an administrator reads them through the SSH tunnel.
resource "azurerm_network_security_rule" "monitoring_pe_allow_https_from_runner" {
  name                        = "allow-https-from-runner"
  resource_group_name         = azurerm_network_security_group.platform["monitoring-pe"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["monitoring-pe"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = data.azurerm_subnet.runner.address_prefixes[0]
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["monitoring-pe"].prefix
  destination_port_range      = "443"
}

# Refuses everything else, including the other peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "monitoring_pe_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.platform["monitoring-pe"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["monitoring-pe"].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}
