# Docs:
#   azurerm_private_dns_zone               https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/private_dns_zone
#   azurerm_private_dns_zone_vnet_link     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/private_dns_zone_virtual_network_link
#   Private endpoint DNS zone names        https://learn.microsoft.com/azure/private-link/private-endpoint-dns
#   Private DNS zone fallback to Internet  https://learn.microsoft.com/azure/dns/private-dns-fallback
#   AKS private cluster, custom DNS zone   https://learn.microsoft.com/azure/aks/private-clusters

# -----------------------------------------------------------------------------
# Private DNS: the phone book that turns the name of a service into its private address.
#
# Example: the runner asks for oriontfstatenp7njx.blob.core.windows.net. Public DNS answers
# with an alias, oriontfstatenp7njx.privatelink.blob.core.windows.net. If the runner's
# VNet is linked to the zone privatelink.blob.core.windows.net, that alias resolves to the
# private endpoint (10.12.1.x); otherwise to the public address, refused by the firewall.
#
# One zone per kind of service, shared by every VNet: zone names are imposed by Azure.
# A VNet is linked to a zone only if something in it looks the name up (here: the runner).
# The other VNets (cluster, gateway, ELK) are linked by the platform pipeline.
# -----------------------------------------------------------------------------

locals {
  # Kind of service = zone name imposed by Azure.
  private_dns_zones = {
    vaultcore = "privatelink.vaultcore.azure.net"         # key vaults
    blob      = "privatelink.blob.core.windows.net"       # storage accounts (Terraform states)
    azmk8s    = "privatelink.${local.location}.azmk8s.io" # API of the private AKS cluster
  }
}

# Resource group of the zones, shared by every VNet and every team.
resource "azurerm_resource_group" "dns" {
  name     = "orion-np-dns-rg"
  location = local.location
}

# One private zone per kind of service. Records are written by the private endpoints
# themselves (blob, vaultcore) or by AKS (azmk8s), never by hand.
resource "azurerm_private_dns_zone" "private" {
  for_each = local.private_dns_zones

  name                = each.value
  resource_group_name = azurerm_resource_group.dns.name
}

# Link of each zone to the runner's VNet: the runner resolves states, key vaults and the
# cluster API to their private addresses.
# Problem: once linked, every name ending in privatelink.blob.core.windows.net is looked up
#          in our zone only. A storage account of someone else, with a private endpoint in
#          another company, has no record here: the runner would get "name not found"
#          (example: a tool download hosted on Azure blob storage).
# Answer:  NxDomainRedirect: a name missing from our zone falls back to public DNS.
resource "azurerm_private_dns_zone_virtual_network_link" "cicd" {
  for_each = local.private_dns_zones

  name                 = "orion-np-cicd-link"
  private_dns_zone_id  = azurerm_private_dns_zone.private[each.key].id
  virtual_network_id   = azurerm_virtual_network.cicd.id
  registration_enabled = false # do not write the VMs of this VNet into the zone
  resolution_policy    = "NxDomainRedirect"
}
