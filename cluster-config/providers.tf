# Docs:
#   azurerm provider settings     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs
#   azurerm_kubernetes_cluster    https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/kubernetes_cluster
#   kubernetes provider settings  https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs
#   kubelogin and AKS             https://learn.microsoft.com/azure/aks/kubelogin-authentication
#   kubelogin get-token           https://azure.github.io/kubelogin/cli/get-token.html

# How Terraform talks to Azure, then to the cluster. As in platform/, nothing about the login
# here: the pipeline brings OIDC, a person brings an "az login" session.
provider "azurerm" {
  features {}
}

# Shared cluster, created by platform/: looked up by name, to get its address.
data "azurerm_kubernetes_cluster" "aks" {
  name                = "orion-np-aks"
  resource_group_name = "orion-np-aks-rg"
}

# How Terraform talks to the cluster: its address, the proof that it is the right one, and a
# token that says who we are.
provider "kubernetes" {
  # Private address: reachable from the runner, or from a laptop through a tunnel (README)
  host = data.azurerm_kubernetes_cluster.aks.kube_config[0].host

  # Certificate of the cluster's own authority: Terraform checks that it talks to the real
  # cluster before sending its token
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.aks.kube_config[0].cluster_ca_certificate)

  # The cluster asks for an Entra ID token, which expires after about an hour: at each run,
  # Terraform launches the kubelogin program, which gets a new one.
  # Same as typing: kubelogin get-token --server-id 6dae42f8-... --use-azurerm-env-vars
  exec {
    api_version = "client.authentication.k8s.io/v1" # format of kubelogin's answer
    command     = "kubelogin"
    args = [
      "get-token",
      "--server-id", "6dae42f8-4368-4678-94ff-3960e28e3630", # the token is for AKS (same ID for every Azure customer)
      "--use-azurerm-env-vars",                              # in the pipeline, log in with the ARM_* variables
    ]
    # How kubelogin logs in is set outside this file, in the variable AAD_LOGIN_METHOD:
    #   azurecli          on a laptop: the "az login" session
    #   workloadidentity  in the pipeline: the OIDC token of GitLab
  }
}
