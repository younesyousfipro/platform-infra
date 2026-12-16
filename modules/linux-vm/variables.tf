# Docs:
#   Input variables               https://developer.hashicorp.com/terraform/language/block/variable

# What the caller decides. Everything else (image, login by key only, no identity) is fixed
# by the module: that is the standard it enforces.

variable "name_prefix" {
  description = "Prefix of every resource name, e.g. orion-np-runner (gives orion-np-runner-vm, -nic, -pip, -osdisk)"
  type        = string
}

variable "resource_group_name" {
  description = "Resource group of the VM and its parts"
  type        = string
}

variable "location" {
  description = "Azure region"
  type        = string
}

variable "subnet_id" {
  description = "Subnet of the network card. Inbound rules come from the NSG of this subnet, not from the module"
  type        = string
}

variable "size" {
  description = "VM size, e.g. Standard_D2as_v6 (must accept NVMe disks: v6 sizes and later)"
  type        = string
}

variable "os_disk_size_gb" {
  description = "Size of the system disk, in GB (room for Docker images and build caches)"
  type        = number
  default     = 64
}

variable "admin_username" {
  description = "Linux account created for SSH access"
  type        = string
  default     = "azureuser"
}

variable "admin_ssh_public_key" {
  description = "Public SSH key of the administrator (ssh-ed25519 or ssh-rsa of 2048 bits or more)"
  type        = string
}
