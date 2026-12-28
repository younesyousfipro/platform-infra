# Docs:
#   azurerm_public_ip                      https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/public_ip
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   Key vault certificates on the gateway  https://learn.microsoft.com/azure/application-gateway/key-vault-certs
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   Traffic the gateway subnet must allow  https://learn.microsoft.com/azure/application-gateway/configuration-infrastructure#network-security-groups

# -----------------------------------------------------------------------------
# Application gateway: the only public entrance, shared by the applications.
#
# It receives the requests from the Internet and passes them to the cluster, through the
# peering between the ingress and aks VNets.
# -----------------------------------------------------------------------------

# Public address of the gateway, with a free name given by Azure, since we own no domain:
# orion-np.francecentral.cloudapp.azure.com
resource "azurerm_public_ip" "appgw" {
  name                = "orion-np-appgw-pip"
  resource_group_name = data.azurerm_resource_group.platform["ingress"].name
  location            = data.azurerm_resource_group.platform["ingress"].location
  allocation_method   = "Static"
  domain_name_label   = "orion-np" # must be unique in the region, all Azure customers included
}

# Identity of the gateway: the account it uses to read the TLS certificate of an application.
# It has no right here: the owner of each key vault grants it access to its own vault.
resource "azurerm_user_assigned_identity" "appgw" {
  name                = "orion-np-appgw-kv-id"
  resource_group_name = data.azurerm_resource_group.platform["ingress"].name
  location            = data.azurerm_resource_group.platform["ingress"].location
}

# Lets visitors in from the Internet, in HTTP. Each new port of the gateway must be added here.
resource "azurerm_network_security_rule" "appgw_allow_http" {
  name                        = "allow-http-from-internet"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "Internet"
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["appgw"].prefix
  destination_port_range      = "80"
}

# Lets Azure manage the gateway: without this rule, Azure refuses to create it. These ports are
# open to the Azure service only (GatewayManager), not to the Internet.
resource "azurerm_network_security_rule" "appgw_allow_gateway_manager" {
  name                        = "allow-gateway-manager"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "GatewayManager"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "65200-65535"
}

# Lets Azure check that the instances of the gateway are alive.
resource "azurerm_network_security_rule" "appgw_allow_load_balancer" {
  name                        = "allow-load-balancer-probes"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 120
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "*"
  source_address_prefix       = "AzureLoadBalancer"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# Refuses everything else, including the peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "appgw_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}
