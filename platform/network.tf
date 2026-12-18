# Docs:
#   azurerm_resource_group (data)          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/resource_group
#   azurerm_virtual_network                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network

# -----------------------------------------------------------------------------
# Network of the shared cluster.
#
# One VNet per role: this one will hold the AKS nodes and nothing else. Subnets, NSG and
# the peering with the runner VNet come with the cluster.
# -----------------------------------------------------------------------------

# Resource group of the cluster, created empty by foundation/ (vending).
# Problem: this pipeline may only fill resource groups it was given, never create one.
# Answer:  look it up by name. If foundation/ was not applied, the plan fails right away.
data "azurerm_resource_group" "aks" {
  name = "orion-np-aks-rg"
}

# Virtual network of the cluster, alone in its address range (address plan: 10.10 = aks).
resource "azurerm_virtual_network" "aks" {
  name                = "orion-np-aks-vnet"
  resource_group_name = data.azurerm_resource_group.aks.name
  location            = data.azurerm_resource_group.aks.location
  address_space       = ["10.10.0.0/16"]
}
