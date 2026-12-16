# Docs:
#   Output values                 https://developer.hashicorp.com/terraform/language/block/output

# What the caller needs after creation: where to connect (SSH, Ansible inventory) and the VM
# ID (role assignments).

output "vm_id" {
  description = "ID of the VM"
  value       = azurerm_linux_virtual_machine.this.id
}

output "private_ip" {
  description = "Private IP of the VM in its subnet"
  value       = azurerm_network_interface.this.private_ip_address
}

output "public_ip" {
  description = "Public IP of the VM (SSH entry for the runner)"
  value       = azurerm_public_ip.this.ip_address
}
