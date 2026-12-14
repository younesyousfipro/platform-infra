# Docs:
#   variable block                https://developer.hashicorp.com/terraform/language/block/variable
#   Storage firewall rules        https://learn.microsoft.com/azure/storage/common/storage-network-security

# Public IP of the administrator's machine, the only address allowed through the storage
# firewall. Set in terraform.tfvars (git-ignored: a home IP has no place in a public repo).
variable "admin_ip" {
  description = "Public IPv4 address of the administrator, allowed to reach the state"
  type        = string
}
