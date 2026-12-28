# Docs:
#   kubernetes_namespace_v1       https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs/resources/namespace_v1
#   Namespaces                    https://kubernetes.io/docs/concepts/overview/working-with-objects/namespaces/
#   Pod Security Standards        https://kubernetes.io/docs/concepts/security/pod-security-standards/
#   Pod Security labels           https://kubernetes.io/docs/tasks/configure-pod-container/enforce-standards-namespace-labels/

# -----------------------------------------------------------------------------
# Namespaces: the part of the shared cluster each application receives.
#
# One namespace per application and environment, delivered by the platform. The
# application pipeline deploys inside, and can neither create nor change a namespace.
# -----------------------------------------------------------------------------

locals {
  # Every namespace delivered. A new application or environment = one more line.
  namespaces = toset([
    "microcrm-dev",
    "microcrm-staging",
  ])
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
      "pod-security.kubernetes.io/enforce" = "baseline"
    }
  }
}
