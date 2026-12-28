# Docs:
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   azurerm_private_dns_zone (data)        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/private_dns_zone
#   azurerm_kubernetes_cluster             https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/kubernetes_cluster
#   AKS private cluster, custom DNS zone   https://learn.microsoft.com/azure/aks/private-clusters
#   Azure CNI Overlay                      https://learn.microsoft.com/azure/aks/azure-cni-overlay
#   Entra ID and Azure RBAC in AKS         https://learn.microsoft.com/azure/aks/manage-azure-rbac
#   Node image automatic upgrade           https://learn.microsoft.com/azure/aks/auto-upgrade-node-os-image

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

# Reads the ID of our Entra ID tenant from the current login (pipeline or user).
data "azurerm_client_config" "current" {}

# Shared cluster: runs the applications of every team: one namespace per application and environment.
resource "azurerm_kubernetes_cluster" "aks" {
  name                = "orion-np-aks"
  resource_group_name = data.azurerm_resource_group.platform["aks"].name
  location            = data.azurerm_resource_group.platform["aks"].location
  node_resource_group = "orion-np-aks-nodes-rg" # created and managed by AKS: nodes, disks, load balancers
  sku_tier            = "Free"                  # control plane free of charge, without uptime guarantee

  # Kubernetes version. Upgrading is never automatic.
  kubernetes_version = "1.36"

  # The API has a private address only under the name orion-np-aks.<our DNS zone>.
  private_cluster_enabled    = true
  private_dns_zone_id        = data.azurerm_private_dns_zone.azmk8s.id
  dns_prefix_private_cluster = "orion-np-aks"
  run_command_enabled        = false # would run kubectl through the public Azure API around the private network

  # People and pipelines log in with Entra ID, and their Azure roles say what they may do.
  local_account_disabled = true # no shared admin account that would bypass those roles
  azure_active_directory_role_based_access_control {
    tenant_id          = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled = true
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  # One node for both system pods and applications.
  default_node_pool {
    name           = "system"
    vm_size        = "Standard_D4as_v6" # 4 vCPU: the minimum AKS accepts for a system pool
    node_count     = 1
    vnet_subnet_id = azurerm_subnet.platform["aks"].id

    upgrade_settings {
      max_surge = "10%" # AKS default, rounded up: one temporary node during an upgrade
    }
  }

  # Manual: we choose the number of nodes (node_count above). In Auto, AKS would add nodes when
  # pods lack room, and Azure would not let us stop the cluster to save money.
  node_provisioning_profile {
    mode = "Manual"
  }

  # Cilium is a CNI whose role is to carry the traffic of pods and enforce network policies (and give pods their addresses).
  # In AKS, Cilium is only used as the engine inside Azure CNI, which gives pods their addresses.
  # Azure CNI uses Overlay: pods and Services get addresses from their own ranges (pod_cidr,
  # service_cidr), not from the VNet. These ranges must not overlap our VNets, which would
  # break routing. The VNet is used only for the nodes, not for the pods.
  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "10.0.0.0/16"
    dns_service_ip      = "10.0.0.10" # CoreDNS, inside service_cidr
  }

  # Both rights must exist first: the cluster uses them while it is being created. The NSG
  # must be attached first too, so that the nodes never run without it.
  depends_on = [
    azurerm_role_assignment.aks_network,
    azurerm_role_assignment.aks_dns,
    azurerm_subnet_network_security_group_association.platform,
  ]
}
