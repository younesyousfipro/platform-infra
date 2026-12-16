# Docs:
#   Module structure                https://developer.hashicorp.com/terraform/language/modules/develop/structure
#   azurerm_public_ip               https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/public_ip
#   azurerm_network_interface       https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_interface
#   azurerm_linux_virtual_machine   https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/linux_virtual_machine
#   NVMe disk controller            https://learn.microsoft.com/azure/virtual-machines/nvme-overview
#   Trusted Launch                  https://learn.microsoft.com/azure/virtual-machines/trusted-launch

# -----------------------------------------------------------------------------
# A Linux VM built the same way every time: public IP, network card, VM.
# Used by the GitLab runner (foundation/) and the ELK VM (platform/).
#
# The standard it enforces, whoever calls it:
# - login by SSH key only, no password;
# - no managed identity: any job or process on the VM could use it (the runner would
#   bypass the per-pipeline OIDC identities);
# - Ubuntu 24.04 LTS, Trusted Launch on.
# No NSG and no inbound rule here: the NSG belongs to the subnet, and each VM opens SSH to a
# different source (runner: the admin IP; ELK: the runner subnet).
# -----------------------------------------------------------------------------

# Public IP of the VM: its exit to the Internet (packages, gitlab.com) and, for the runner,
# the admin entry. Nothing comes in unless the subnet NSG allows it.
# Standard SKU, static: the only kind Azure still creates (Basic retired).
resource "azurerm_public_ip" "this" {
  name                = "${var.name_prefix}-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "Standard"
  allocation_method   = "Static"
}

# Network card: plugs the VM into its subnet (private IP given by Azure) and carries the
# public IP.
resource "azurerm_network_interface" "this" {
  name                = "${var.name_prefix}-nic"
  resource_group_name = var.resource_group_name
  location            = var.location

  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.this.id
  }
}

# The virtual machine itself, with its system disk.
resource "azurerm_linux_virtual_machine" "this" {
  name                  = "${var.name_prefix}-vm"
  resource_group_name   = var.resource_group_name
  location              = var.location
  size                  = var.size
  network_interface_ids = [azurerm_network_interface.this.id]

  # SSH key only: no password can be set, so none can be guessed.
  admin_username                  = var.admin_username
  disable_password_authentication = true
  admin_ssh_key {
    username   = var.admin_username
    public_key = var.admin_ssh_public_key
  }

  # v6 sizes and later attach disks through an NVMe controller only (older sizes: SCSI).
  # Azure assumes SCSI unless told otherwise, and refuses these sizes with it.
  disk_controller_type = "NVMe"

  # Trusted Launch (free): Secure Boot refuses unsigned boot code (rootkits), the virtual
  # TPM records each boot step. On by default in the portal and the CLI, not in Terraform.
  secure_boot_enabled = true
  vtpm_enabled        = true

  os_disk {
    name                 = "${var.name_prefix}-osdisk"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = var.os_disk_size_gb
  }

  # Ubuntu 24.04 LTS, Gen2 image (required by NVMe), latest patch level at creation.
  # "latest" is read only at creation: a newer image later does not replace the VM.
  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
}
