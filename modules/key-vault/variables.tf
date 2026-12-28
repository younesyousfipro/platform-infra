# Docs:
#   Input variables               https://developer.hashicorp.com/terraform/language/block/variable

# The caller chooses only the name of the vault and where it goes.
# The security settings (no Internet access, Azure roles, 7-day recovery) are not variables:
# they are written in main.tf, so every vault built with this module has them.

variable "name_prefix" {
  description = "Prefix of every resource name, e.g. orion-np-elk (gives orion-np-elk-kv-<suffix>, orion-np-elk-kv-pe)"
  type        = string
}

variable "name_suffix" {
  description = "Random characters at the end of the vault name, unique in all of Azure. Change it to recreate a vault deleted less than 7 days ago"
  type        = string
}

variable "resource_group_name" {
  description = "Resource group of the vault and its private endpoint"
  type        = string
}

variable "location" {
  description = "Azure region"
  type        = string
}

variable "subnet_id" {
  description = "Subnet of the private endpoint. Who may reach the vault comes from the NSG of this subnet, not from the module"
  type        = string
}

variable "private_dns_zone_id" {
  description = "ID of the shared zone privatelink.vaultcore.azure.net, where the private endpoint writes its address"
  type        = string
}
