# Docs:
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   azurerm_private_dns_zone (data)        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/private_dns_zone
#   AKS private cluster, custom DNS zone   https://learn.microsoft.com/azure/aks/private-clusters

# -----------------------------------------------------------------------------
# AKS: the Kubernetes cluster shared by the applications.
#
# Two halves:
#   - the control plane (Kubernetes API, scheduler, etcd): run by Microsoft, outside our VNet;
#   - the nodes (the VMs where the pods run): in our VNet, subnet aks.
#
# Order in this file: an identity for the cluster, its two rights, then the cluster.
# -----------------------------------------------------------------------------

# Identity of the cluster: the account AKS uses to change our network and our DNS zone.
# Created separately (user-assigned) because it needs its rights before the cluster exists.
resource "azurerm_user_assigned_identity" "aks" {
  name                = "orion-np-aks-id"
  resource_group_name = data.azurerm_resource_group.platform["aks"].name
  location            = data.azurerm_resource_group.platform["aks"].location
}

# Lets AKS create what it needs in our VNet (internal load balancer, private endpoint of its
# API, DNS link), and nothing in the other VNets.
resource "azurerm_role_assignment" "aks_network" {
  scope                = azurerm_virtual_network.platform["aks"].id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
  principal_type       = "ServicePrincipal" # required by the condition on this pipeline (foundation/vending.tf)
}

# Private DNS zone that will hold the address of the cluster API.
# Already exists, created by foundation/dns.tf, which an admin applies
# from their own machine (not this pipeline). This block only looks it up by name.
data "azurerm_private_dns_zone" "azmk8s" {
  name                = "privatelink.${data.azurerm_resource_group.platform["aks"].location}.azmk8s.io"
  resource_group_name = "orion-np-dns-rg"
}

# Lets AKS write the address of its API in our DNS zone, at creation and each time it changes,
# so that the runner always reaches the API by the same name.
resource "azurerm_role_assignment" "aks_dns" {
  scope                = data.azurerm_private_dns_zone.azmk8s.id
  role_definition_name = "Private DNS Zone Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
  principal_type       = "ServicePrincipal"
}
