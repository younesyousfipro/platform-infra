# Docs:
#   azurerm_private_dns_zone (data)        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/private_dns_zone
#   azurerm_private_dns_zone_vnet_link     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/private_dns_zone_virtual_network_link
#   Private endpoint DNS zone names        https://learn.microsoft.com/azure/private-link/private-endpoint-dns
#   Private DNS zone fallback to Internet  https://learn.microsoft.com/azure/dns/private-dns-fallback

# -----------------------------------------------------------------------------
# Private DNS: link the platform VNets to the zones whose names they look up.
#
# The zones are created by foundation/ (shared by every VNet and every team); this folder
# only adds its links. A VNet is linked only if something in it looks the name up.
# -----------------------------------------------------------------------------

# Zone of the key vaults, created by foundation/, read by name.
# This pipeline may add links to it (Private DNS Zone Contributor on this zone only).
data "azurerm_private_dns_zone" "vaultcore" {
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = "orion-np-dns-rg"
}

locals {
  # VNets that look up key vault names
  vaultcore_links = toset([
    "ingress", # the gateway reads the TLS certificate of each application
    "aks",     # pods read a key vault (the log shipper reads the ELK key vault)
  ])
}

# Link of the key vault zone to each VNet above: a key vault name resolves to the address
# of its private endpoint, reached through the peerings.
# NxDomainRedirect: a key vault of someone else, absent from our zone, falls back to public
# DNS instead of "name not found" (same reason as the runner's links in foundation/dns.tf).
resource "azurerm_private_dns_zone_virtual_network_link" "vaultcore" {
  for_each = local.vaultcore_links

  name                 = "orion-np-${each.key}-link"
  private_dns_zone_id  = data.azurerm_private_dns_zone.vaultcore.id
  virtual_network_id   = azurerm_virtual_network.platform[each.key].id
  registration_enabled = false # do not write the VMs of this VNet into the zone
  resolution_policy    = "NxDomainRedirect"
}
