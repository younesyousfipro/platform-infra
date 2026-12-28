# Docs:
#   azurerm_public_ip                      https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/public_ip
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   Key vault certificates on the gateway  https://learn.microsoft.com/azure/application-gateway/key-vault-certs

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
