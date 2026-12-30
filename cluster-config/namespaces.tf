# Docs:
#   kubernetes_namespace_v1       https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs/resources/namespace_v1
#   kubernetes_resource_quota_v1  https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs/resources/resource_quota_v1
#   Namespaces                    https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/
#   Resource quotas               https://kubernetes.io/docs/concepts/policy/resource-quotas/
#   Pod Security Standards        https://kubernetes.io/docs/concepts/security/pod-security-standards/
#   Pod Security labels           https://kubernetes.io/docs/tasks/configure-pod-container/enforce-standards-namespace-labels/

# -----------------------------------------------------------------------------
# Namespaces: the part of the shared cluster each application receives.
#
# One namespace per application and environment, delivered by the platform. The
# application pipeline deploys inside, and can neither create nor change a namespace.
# -----------------------------------------------------------------------------

locals {
  # Every namespace delivered, with the CPU and memory its pods may reserve in total (the sum of
  # their "requests"). A new application or environment = one more line here, then its rights in
  # rights.tf.
  #
  # Each quota covers the busiest moment, an update: old and new pods run side by side.
  #   dev       needs 0.7 CPU and 1.3 Gi   (1 front, 1 back)
  #   staging   needs 1 CPU and 1.7 Gi     (4 fronts, 1 back)
  # Both quotas together still fit in the single node, next to the pods of AKS itself.
  namespaces = {
    "microcrm-dev"     = { cpu = "1", memory = "2Gi" }
    "microcrm-staging" = { cpu = "1500m", memory = "3Gi" } # 1500m = 1.5 CPU
  }
}

# Creates each namespace of the list above.
# Careful: removing one from the list deletes the namespace and everything running in it.
resource "kubernetes_namespace_v1" "app" {
  for_each = local.namespaces

  metadata {
    name = each.key
    labels = {
      # dev and staging run on the same VM (the node): a pod with admin rights on that VM could
      # reach the other namespaces. With this label, Kubernetes refuses to start such a pod.
      # "restricted" is the strictest level: pods must also run without root and special rights.
      "pod-security.kubernetes.io/enforce" = "restricted"
    }
  }
}

# Keeps dev from taking the place of staging on the node they share: once a namespace has
# reserved its quota, Kubernetes refuses its next pod.
# Careful: with a quota, a pod that does not say what it reserves (requests) is refused too.
resource "kubernetes_resource_quota_v1" "app" {
  for_each = local.namespaces

  metadata {
    name      = "requests"
    namespace = kubernetes_namespace_v1.app[each.key].metadata[0].name
  }

  spec {
    hard = {
      "requests.cpu"    = each.value.cpu
      "requests.memory" = each.value.memory
    }
  }
}
