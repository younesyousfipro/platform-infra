# Docs:
#   kubernetes_daemon_set_v1   https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs/resources/daemon_set_v1
#   kubernetes_config_map_v1   https://registry.terraform.io/providers/hashicorp/kubernetes/3.6.0/docs/resources/config_map_v1
#   DaemonSet                  https://kubernetes.io/docs/concepts/workloads/controllers/daemonset/
#   hostPath volumes           https://kubernetes.io/docs/concepts/storage/volumes/#hostpath
#   Filebeat on Kubernetes     https://www.elastic.co/docs/reference/beats/filebeat/running-on-kubernetes

# -----------------------------------------------------------------------------
# Filebeat: carries the logs of MicroCRM from the cluster to the ELK VM.
#
# Kubernetes writes the logs of each pod on the disk of its node, and deletes them with the pod.
# Filebeat reads these files as they grow and sends each new line to Logstash.
#
# Order in this file: its namespace, its configuration, its pods.
# -----------------------------------------------------------------------------

# Namespace of Filebeat, apart from the applications: reading the disk of the node is forbidden
resource "kubernetes_namespace_v1" "logging" {
  metadata {
    name = "logging"
    labels = {
      # The only level that lets a pod read the disk of the node. Only the platform can deploy
      # here: the MicroCRM pipeline has no right on this namespace.
      "pod-security.kubernetes.io/enforce" = "privileged"
    }
  }
}

# Gives files/filebeat.yml to the pods.
resource "kubernetes_config_map_v1" "filebeat" {
  metadata {
    name      = "filebeat"
    namespace = kubernetes_namespace_v1.logging.metadata[0].name
  }

  data = {
    "filebeat.yml" = file("${path.module}/files/filebeat.yml")
  }
}

# Runs one Filebeat on each node: a DaemonSet follows the nodes, a new one gets its own.
resource "kubernetes_daemon_set_v1" "filebeat" {
  metadata {
    name      = "filebeat"
    namespace = kubernetes_namespace_v1.logging.metadata[0].name
  }

  spec {
    # The pods this DaemonSet manages: those carrying this label
    selector {
      match_labels = { app = "filebeat" }
    }

    template {
      metadata {
        labels = { app = "filebeat" }
        annotations = {
          # Filebeat reads its configuration only when it starts. This fingerprint changes with
          # the file, so Kubernetes replaces the pods.
          "config-fingerprint" = filesha256("${path.module}/files/filebeat.yml")
        }
      }

      spec {
        # Filebeat never calls the Kubernetes API: no token, so nobody can use it either
        automount_service_account_token = false

        container {
          name  = "filebeat"
          image = "docker.elastic.co/beats/filebeat:9.5.9" # same version as ELK (ansible/elk.yml)
          args  = ["-e", "-c", "/etc/filebeat.yml"]        # -e: writes its own messages in the pod logs

          # Root, because the log files belong to root. Everything else is taken away: no special
          # right of Linux, a read-only disk.
          security_context {
            run_as_user                = 0
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
            seccomp_profile {
              type = "RuntimeDefault"
            }
          }

          # CPU and memory: share reserved, and ceiling for the memory
          resources {
            requests = { cpu = "100m", memory = "100Mi" }
            limits   = { memory = "300Mi" }
          }

          volume_mount {
            name       = "config"
            mount_path = "/etc/filebeat.yml"
            sub_path   = "filebeat.yml"
            read_only  = true
          }
          volume_mount {
            name       = "pod-logs"
            mount_path = "/var/log/pods"
            read_only  = true
          }
          volume_mount {
            name       = "position"
            mount_path = "/usr/share/filebeat/data"
          }
        }

        # The configuration above
        volume {
          name = "config"
          config_map {
            name         = kubernetes_config_map_v1.filebeat.metadata[0].name
            default_mode = "0640" # Filebeat refuses a configuration that others can write
          }
        }

        # Logs of the pods, on the disk of the node
        volume {
          name = "pod-logs"
          host_path {
            path = "/var/log/pods"
          }
        }

        # Where Filebeat notes the last line it sent. On the disk of the node, not in the pod: a new
        # pod starts again from there, instead of sending everything twice.
        volume {
          name = "position"
          host_path {
            path = "/var/lib/filebeat"
            type = "DirectoryOrCreate"
          }
        }
      }
    }
  }
}
