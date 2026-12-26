# Docs:
#   azurerm_resource_group (data)          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/resource_group
#   azurerm_virtual_network                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network
#   azurerm_subnet                         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet
#   azurerm_network_security_group        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_group
#   azurerm_subnet_nsg_association        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet_network_security_group_association
#   moved block                            https://developer.hashicorp.com/terraform/language/block/moved
#   Default outbound access                https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access
#   AKS outbound types                     https://learn.microsoft.com/azure/aks/egress-outboundtype
#   Application Gateway subnet             https://learn.microsoft.com/azure/application-gateway/configuration-infrastructure

# -----------------------------------------------------------------------------
# Networks of the shared platform: one VNet per role, each in the resource group of
# its role, given empty by foundation/ (vending).
#
# Each subnet gets its NSG here, attached but without rules of ours: a rule is written
# with the occupant whose traffic it lets in (cluster, gateway, ELK), next to the
# mandatory rules its documentation requires. An empty subnet has nothing to reach.
# -----------------------------------------------------------------------------

locals {
  # One VNet per role (address plan: one /16 per VNet; 10.12 = cicd, in foundation/).
  vnets = {
    aks        = { resource_group = "orion-np-aks-rg", address_space = "10.10.0.0/16" }        # cluster nodes
    monitoring = { resource_group = "orion-np-monitoring-rg", address_space = "10.13.0.0/16" } # ELK
    ingress    = { resource_group = "orion-np-ingress-rg", address_space = "10.14.0.0/16" }    # application gateway
  }

  # Subnets: short name = VNet, address range, and whether the NSG filters private endpoints
  # (same switch as the private endpoint subnet of the runner, in foundation/network.tf).
  subnets = {
    aks           = { vnet = "aks", prefix = "10.10.0.0/24", private_endpoint_policies = "Disabled" }                           # AKS nodes
    elk           = { vnet = "monitoring", prefix = "10.13.0.0/24", private_endpoint_policies = "Disabled" }                    # ELK VM
    monitoring-pe = { vnet = "monitoring", prefix = "10.13.1.0/24", private_endpoint_policies = "NetworkSecurityGroupEnabled" } # private endpoint of the ELK key vault
    appgw         = { vnet = "ingress", prefix = "10.14.0.0/24", private_endpoint_policies = "Disabled" }                       # gateway, alone: required by Azure, /24 recommended
  }
}

# Resource groups of the platform, created empty by foundation/ (vending).
# Problem: this pipeline may only fill resource groups it was given, never create one.
# Answer:  look them up by name. If foundation/ was not applied, the plan fails right away.
data "azurerm_resource_group" "platform" {
  for_each = local.vnets

  name = each.value.resource_group
}

# The aks VNet was first declared alone, as azurerm_virtual_network.aks.
# Problem: renamed in the code, Terraform would see one VNet to destroy and one to create.
# Answer:  a moved block tells it that it is the same VNet under a new address in the code.
moved {
  from = azurerm_virtual_network.aks
  to   = azurerm_virtual_network.platform["aks"]
}

# Virtual network of each role, alone in its address range.
resource "azurerm_virtual_network" "platform" {
  for_each = local.vnets

  name                = "orion-np-${each.key}-vnet"
  resource_group_name = data.azurerm_resource_group.platform[each.key].name
  location            = data.azurerm_resource_group.platform[each.key].location
  address_space       = [each.value.address_space]
}

# Subnets of the platform.
# default_outbound_access_enabled = false: no hidden Internet exit given by Azure (being
# retired by Microsoft). Each occupant has its own way out: AKS through its load balancer,
# ELK through its public IP. Not set on the gateway subnet: Microsoft says the setting does
# not apply to the subnet of a managed service, which handles its own way out.
resource "azurerm_subnet" "platform" {
  for_each = local.subnets

  name                 = "orion-np-${each.key}-snet"
  resource_group_name  = azurerm_virtual_network.platform[each.value.vnet].resource_group_name
  virtual_network_name = azurerm_virtual_network.platform[each.value.vnet].name
  address_prefixes     = [each.value.prefix]

  default_outbound_access_enabled   = each.key == "appgw" ? null : false
  private_endpoint_network_policies = each.value.private_endpoint_policies
}

# Network security group of each subnet, in the resource group of its VNet.
# Rules are separate resources, never security_rule blocks inside it (same reason as in
# foundation/network.tf: the NSG would own the whole list and erase the rules added later).
resource "azurerm_network_security_group" "platform" {
  for_each = local.subnets

  name                = "orion-np-${each.key}-nsg"
  resource_group_name = azurerm_virtual_network.platform[each.value.vnet].resource_group_name
  location            = azurerm_virtual_network.platform[each.value.vnet].location
}

# Attach each NSG to its subnet.
resource "azurerm_subnet_network_security_group_association" "platform" {
  for_each = local.subnets

  subnet_id                 = azurerm_subnet.platform[each.key].id
  network_security_group_id = azurerm_network_security_group.platform[each.key].id
}
