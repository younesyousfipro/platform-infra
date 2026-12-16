# Docs:
#   azurerm_virtual_network                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network
#   azurerm_subnet                         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet
#   azurerm_network_security_group        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_group
#   azurerm_network_security_rule         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   azurerm_subnet_nsg_association        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet_network_security_group_association
#   NSG default rules                     https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview
#   Network policies for private endpoints https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy
#   Default outbound access               https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access
#   azurerm_private_endpoint              https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/private_endpoint
#   Storage private endpoints             https://learn.microsoft.com/azure/storage/common/storage-private-endpoints

# -----------------------------------------------------------------------------
# Network of the runner: where the GitLab runner VM lives and the private endpoints
# through which it reaches the Terraform states.
#
# One VNet per role: this one holds the runner and nothing else. The other VNets (cluster,
# ELK, gateway) are peered to it later by the pipelines, one peering per flow.
# Nothing enters by default: every allowed flow is a rule written below (or in runner.tf).
# -----------------------------------------------------------------------------

locals {
  # Address plan of the runner network (one /16 per VNet, see the address plan: 10.12 = cicd).
  # Each subnet reads: short name = address range, and whether the NSG filters private endpoints.
  # Problem: by default, a private endpoint ignores the NSG of its subnet: even with a
  #          deny rule, a peered VNet (the cluster) could reach the states.
  # Answer:  private_endpoint_network_policies is the switch that makes the NSG apply to
  #          private endpoints too.
  cicd_address_space = "10.12.0.0/16"
  cicd_subnets = {
    runner = { prefix = "10.12.0.0/24", private_endpoint_policies = "Disabled" }                    # runner VM
    pe     = { prefix = "10.12.1.0/24", private_endpoint_policies = "NetworkSecurityGroupEnabled" } # state private endpoints
  }
}

# Resource group of the runner and its network.
# Created here, not by a pipeline: a pipeline cannot create the runner it runs on.
resource "azurerm_resource_group" "cicd" {
  name     = "orion-np-cicd-rg"
  location = local.location
}

# Virtual network of the runner, alone in its address range.
resource "azurerm_virtual_network" "cicd" {
  name                = "orion-np-cicd-vnet"
  resource_group_name = azurerm_resource_group.cicd.name
  location            = local.location
  address_space       = [local.cicd_address_space]
}

# Subnets: one for the runner VM, one for the private endpoints.
# default_outbound_access_enabled = false: no hidden Internet exit given by Azure (being
# retired by Microsoft). The runner goes out through its own public IP (runner.tf).
resource "azurerm_subnet" "cicd" {
  for_each = local.cicd_subnets

  name                 = "orion-np-${each.key}-snet"
  resource_group_name  = azurerm_resource_group.cicd.name
  virtual_network_name = azurerm_virtual_network.cicd.name
  address_prefixes     = [each.value.prefix]

  default_outbound_access_enabled   = false
  private_endpoint_network_policies = each.value.private_endpoint_policies
}

# Network security group of each subnet: the list of rules that filter its traffic
# (IP, port, protocol). Created empty here; its rules are separate resources below,
# never security_rule blocks inside it: those make the NSG own the whole list, so the
# SSH rule added by runner.tf would be erased at each apply.
resource "azurerm_network_security_group" "cicd" {
  for_each = local.cicd_subnets

  name                = "orion-np-${each.key}-nsg"
  resource_group_name = azurerm_resource_group.cicd.name
  location            = local.location
}

# Attach each firewall to its subnet.
resource "azurerm_subnet_network_security_group_association" "cicd" {
  for_each = local.cicd_subnets

  subnet_id                 = azurerm_subnet.cicd[each.key].id
  network_security_group_id = azurerm_network_security_group.cicd[each.key].id
}

# Last inbound rule of each subnet: refuse everything not allowed above it.
# Problem: the default rule AllowVnetInBound lets in all traffic from peered VNets: a
#          compromised pod of the cluster could try SSH on the runner.
# Answer:  an explicit deny, evaluated before the default rules (priority 4000 < 65000).
#          Allowed flows get a lower number, so they are checked first.
resource "azurerm_network_security_rule" "cicd_deny_all_inbound" {
  for_each = local.cicd_subnets

  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_resource_group.cicd.name
  network_security_group_name = azurerm_network_security_group.cicd[each.key].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# The runner reaches the states through their private endpoints, in HTTPS.
# Only the runner subnet: the cluster or ELK, once peered, cannot reach the states.
resource "azurerm_network_security_rule" "pe_allow_https_from_runner" {
  name                        = "allow-https-from-runner"
  resource_group_name         = azurerm_resource_group.cicd.name
  network_security_group_name = azurerm_network_security_group.cicd["pe"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.cicd_subnets["runner"].prefix
  source_port_range           = "*"
  destination_address_prefix  = local.cicd_subnets["pe"].prefix
  destination_port_range      = "443"
}

# Private endpoint of each team's state storage, in the runner's network.
# Problem: the state storages refuse the Internet (firewall open to the admin IP only), and
#          the runner must read and lock the states of the pipelines it runs.
# Answer:  a private endpoint: a network card with an address of this subnet (10.12.1.x)
#          that stands for the storage account (blob service only). The traffic never leaves
#          Azure's network and does not go through the storage firewall.
# The private endpoint writes its own address in the blob zone (dns.tf): the runner resolves
# the usual name of the storage account, nothing to change in the Terraform backends.
resource "azurerm_private_endpoint" "state" {
  for_each = local.state_storage_account_ids

  name                          = "${each.key}-np-tfstate-st-pe"
  resource_group_name           = azurerm_resource_group.cicd.name
  location                      = local.location
  subnet_id                     = azurerm_subnet.cicd["pe"].id
  custom_network_interface_name = "${each.key}-np-tfstate-st-pe-nic" # Azure default: a random suffix

  private_service_connection {
    name                           = "${each.key}-np-tfstate-st-psc"
    private_connection_resource_id = each.value
    subresource_names              = ["blob"] # the blob service only, where the states are
    is_manual_connection           = false    # approved at once: same owner on both sides
  }

  private_dns_zone_group {
    name                 = "blob"
    private_dns_zone_ids = [azurerm_private_dns_zone.private["blob"].id]
  }
}
