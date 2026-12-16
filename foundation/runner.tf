# Docs:
#   Module blocks                          https://developer.hashicorp.com/terraform/language/block/module
#   Local paths as module source           https://developer.hashicorp.com/terraform/language/modules/sources#local-paths
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   Output values                          https://developer.hashicorp.com/terraform/language/block/output

# -----------------------------------------------------------------------------
# The GitLab runner VM: it runs every job of the GitLab group, so it must exist before
# any pipeline. Software (Docker, gitlab-runner) comes later, from Ansible.
#
# It is also the admin entry of the platform: SSH from the administrator's IP only, and
# from there to the other VMs (ELK). Known limit: a dedicated jump VM would separate the
# two roles (see notes on the admin access).
# -----------------------------------------------------------------------------

# The VM, its network card and public IP, built by the shared module.
# Same repository: called by local path, no version tag needed.
module "runner" {
  source = "../modules/linux-vm"

  name_prefix          = "orion-np-runner"
  resource_group_name  = azurerm_resource_group.cicd.name
  location             = local.location
  subnet_id            = azurerm_subnet.cicd["runner"].id
  size                 = "Standard_D2as_v6" # 2 vCPU, 8 GB: Gradle, Karma and Docker builds in one job
  admin_ssh_public_key = var.admin_ssh_public_key
}

# SSH into the runner, from the administrator's IP only.
# Checked before the deny-all rule of the subnet (priority 100 < 4000).
resource "azurerm_network_security_rule" "runner_allow_ssh_from_admin" {
  name                        = "allow-ssh-from-admin"
  resource_group_name         = azurerm_resource_group.cicd.name
  network_security_group_name = azurerm_network_security_group.cicd["runner"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = var.admin_ip
  source_port_range           = "*"
  destination_address_prefix  = local.cicd_subnets["runner"].prefix
  destination_port_range      = "22"
}

# Where to connect after apply: terraform output runner_public_ip
output "runner_public_ip" {
  description = "Public IP of the runner (SSH entry)"
  value       = module.runner.public_ip
}
