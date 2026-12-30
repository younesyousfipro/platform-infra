# Docs:
#   azurerm_role_assignment       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   AKS roles on a namespace      https://learn.microsoft.com/azure/aks/manage-azure-rbac

# -----------------------------------------------------------------------------
# Rights: who may deploy in which namespace.
#
# These rights live in Azure, not in the cluster: at each request, the cluster asks Azure
# whether this identity may do this action in this namespace.
# -----------------------------------------------------------------------------

locals {
  # Who deploys MicroCRM. Written as IDs because this pipeline may not search Entra ID by name;
  # an ID is not a secret. To change if foundation/ is ever recreated:
  #   az identity show -g orion-np-identity-rg -n microcrm-np-deploy-id --query principalId
  #   az ad group show -g microcrm-np-devops-grp --query id
  microcrm_deployers = {
    # Pipeline of the microcrm project (Helm)
    "microcrm-np-deploy-id" = { id = "5a75ec38-683a-455e-987c-3d5627898179", type = "ServicePrincipal" }
    # People of the MicroCRM team, to debug or fix an incident by hand. The lasting fix always
    # goes through the pipeline.
    "microcrm-np-devops-grp" = { id = "02fe2200-77b7-4ea0-b82d-a88c672e4352", type = "Group" }
  }

  # Who may deploy where: one line per right.
  namespace_rights = {
    "microcrm-dev/microcrm-np-deploy-id"      = { namespace = "microcrm-dev", deployer = local.microcrm_deployers["microcrm-np-deploy-id"] }
    "microcrm-dev/microcrm-np-devops-grp"     = { namespace = "microcrm-dev", deployer = local.microcrm_deployers["microcrm-np-devops-grp"] }
    "microcrm-staging/microcrm-np-deploy-id"  = { namespace = "microcrm-staging", deployer = local.microcrm_deployers["microcrm-np-deploy-id"] }
    "microcrm-staging/microcrm-np-devops-grp" = { namespace = "microcrm-staging", deployer = local.microcrm_deployers["microcrm-np-devops-grp"] }
  }
}

# Lets each deployer manage the application inside its namespace (pods, services, secrets), but
# not the rights, the namespace itself, or anything in the rest of the cluster.
resource "azurerm_role_assignment" "namespace_writer" {
  for_each = local.namespace_rights

  # Limited to one namespace: the ID of the cluster, followed by the name of the namespace
  scope                = "${data.azurerm_kubernetes_cluster.aks.id}/namespaces/${kubernetes_namespace_v1.app[each.value.namespace].metadata[0].name}"
  role_definition_name = "Azure Kubernetes Service RBAC Writer"
  principal_id         = each.value.deployer.id
  principal_type       = each.value.deployer.type # required by the condition on this pipeline (foundation/vending.tf)
}
