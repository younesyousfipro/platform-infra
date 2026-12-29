# Docs:
#   azurerm_resource_group (data)          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/resource_group
#   azurerm_virtual_network                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network
#   azurerm_subnet                         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet
#   azurerm_network_security_group        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_group
#   azurerm_subnet_nsg_association        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet_network_security_group_association
#   azurerm_virtual_network (data)         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/virtual_network
#   azurerm_virtual_network_peering        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network_peering
#   Virtual network peering                https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   VNet peering permissions               https://learn.microsoft.com/azure/virtual-network/virtual-network-manage-peering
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
    aks           = { vnet = "aks", prefix = "10.10.0.0/24", private_endpoint_policies = "NetworkSecurityGroupEnabled" }        # AKS nodes and private endpoint of the cluster API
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

# -----------------------------------------------------------------------------
# Peerings: one per flow between two VNets, nothing more.
#
# A peering is not transitive: with cicd-aks and aks-monitoring, the runner still cannot
# reach ELK. Without a firewall to route between VNets, each flow gets its own peering.
# A peering exists on both sides: one resource in each VNet, both needed for traffic to pass.
# Defaults kept: the two VNets see each other; no forwarded traffic, no gateway transit
# (only a hub with a firewall or a VPN gateway would need them).
# -----------------------------------------------------------------------------

# Network of the runner, created by foundation/, read by name.
# This pipeline may add a peering to it (Network Contributor on this VNet only).
data "azurerm_virtual_network" "cicd" {
  name                = "orion-np-cicd-vnet"
  resource_group_name = "orion-np-cicd-rg"
}

locals {
  # Every VNet a peering may use, by short name: the three of this folder and the runner's.
  peerable_vnets = merge(azurerm_virtual_network.platform, { cicd = data.azurerm_virtual_network.cicd })

  # One entry per flow: a and b are the two VNets, the comment says who talks to whom.
  peerings = {
    cicd-aks        = { a = "cicd", b = "aks" }        # runner -> cluster API (deployments)
    ingress-aks     = { a = "ingress", b = "aks" }     # gateway -> internal load balancer of the cluster
    aks-monitoring  = { a = "aks", b = "monitoring" }  # logs -> ELK; log shipper -> ELK key vault
    cicd-monitoring = { a = "cicd", b = "monitoring" } # Ansible -> ELK; runner -> ELK key vault
  }
}

# Side a of each peering: from VNet a to VNet b.
resource "azurerm_virtual_network_peering" "a_to_b" {
  for_each = local.peerings

  name                      = "orion-np-${each.value.a}-to-orion-np-${each.value.b}"
  resource_group_name       = local.peerable_vnets[each.value.a].resource_group_name
  virtual_network_name      = local.peerable_vnets[each.value.a].name
  remote_virtual_network_id = local.peerable_vnets[each.value.b].id
}

# Side b of each peering: from VNet b back to VNet a.
resource "azurerm_virtual_network_peering" "b_to_a" {
  for_each = local.peerings

  name                      = "orion-np-${each.value.b}-to-orion-np-${each.value.a}"
  resource_group_name       = local.peerable_vnets[each.value.b].resource_group_name
  virtual_network_name      = local.peerable_vnets[each.value.b].name
  remote_virtual_network_id = local.peerable_vnets[each.value.a].id
}

# Lets the MicroCRM pipeline connect its own VNet to the ingress VNet, so that the gateway can
# read the TLS certificate in the MicroCRM key vault. The peering itself is created by the
# repository microcrm-infra, because a peering needs both VNets and the MicroCRM one comes last.
resource "azurerm_role_assignment" "microcrm_ingress_peering" {
  scope                = azurerm_virtual_network.platform["ingress"].id
  role_definition_name = "Network Contributor"
  # Identity microcrm-np-infra-id, written as an ID because this pipeline may not read the
  # resource group of the identities; an ID is not a secret. To change if foundation/ is recreated:
  #   az identity show -g orion-np-identity-rg -n microcrm-np-infra-id --query principalId
  principal_id   = "828e71f8-a45b-4396-b859-a4d577faca57"
  principal_type = "ServicePrincipal" # required by the condition on this pipeline (foundation/vending.tf)
}
