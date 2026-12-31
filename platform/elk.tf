# Docs:
#   Module blocks                          https://developer.hashicorp.com/terraform/language/block/module
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   NSG on private endpoints               https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy
#   tls_private_key (ephemeral)            https://registry.terraform.io/providers/hashicorp/tls/4.4.2/docs/ephemeral-resources/private_key
#   random_password (ephemeral)            https://registry.terraform.io/providers/hashicorp/random/3.9.1/docs/ephemeral-resources/password
#   Elasticsearch built-in users           https://www.elastic.co/docs/deploy-manage/users-roles/cluster-or-deployment-auth/built-in-users
#   azurerm_key_vault_secret               https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/key_vault_secret
#   azurerm_key_vault_secret (data)        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/key_vault_secret
#   Write-only arguments                   https://developer.hashicorp.com/terraform/language/manage-sensitive-data/write-only

# -----------------------------------------------------------------------------
# ELK: the logs of the platform, on one VM, and the key vault that holds its secrets.
#
# Order in this file: the key vault, who may reach it, the SSH key, the passwords, the VM, who
# may reach it.
# This folder creates an empty VM: Ansible installs Elasticsearch, Logstash and Kibana on it.
# -----------------------------------------------------------------------------

# Key vault of ELK: holds the SSH key of its VM. Closed to the Internet by the module.
module "elk_key_vault" {
  source = "../modules/key-vault"

  name_prefix         = "orion-np-elk"
  name_suffix         = "7njx" # vault names must be unique in all of Azure
  resource_group_name = data.azurerm_resource_group.platform["monitoring"].name
  location            = data.azurerm_resource_group.platform["monitoring"].location
  subnet_id           = azurerm_subnet.platform["monitoring-pe"].id
  private_dns_zone_id = data.azurerm_private_dns_zone.vaultcore.id
}

# Lets the runner reach the key vault, in HTTPS: the pipeline writes and reads the secrets, and
# an administrator reads them through the SSH tunnel.
resource "azurerm_network_security_rule" "monitoring_pe_allow_https_from_runner" {
  name                        = "allow-https-from-runner"
  resource_group_name         = azurerm_network_security_group.platform["monitoring-pe"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["monitoring-pe"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = data.azurerm_subnet.runner.address_prefixes[0]
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["monitoring-pe"].prefix
  destination_port_range      = "443"
}

# Refuses everything else, including the other peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "monitoring_pe_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.platform["monitoring-pe"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["monitoring-pe"].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

locals {
  # To replace the SSH key: add 1, then run the pipeline twice. The first run changes the key in
  # the key vault, the second recreates the VM with it, and its disk is lost.
  elk_ssh_key_version = 1
}

# SSH key pair of the VM, kept in memory only: a normal resource would leave the private key in
# the state, so in every saved plan stored by GitLab.
ephemeral "tls_private_key" "elk" {
  algorithm = "ED25519"
}

# Private key, read by the pipeline to connect to the VM with Ansible.
# value_wo (write-only): sent to the key vault, never written in the state.
resource "azurerm_key_vault_secret" "elk_ssh_private_key" {
  name             = "elk-ssh-private-key"
  key_vault_id     = module.elk_key_vault.id
  value_wo         = ephemeral.tls_private_key.elk.private_key_openssh
  value_wo_version = local.elk_ssh_key_version

  # Without this rule, the runner may be refused by the NSG of the key vault
  depends_on = [azurerm_network_security_rule.monitoring_pe_allow_https_from_runner]
}

# Public key, stored next to the private one: the key pair is forgotten after each run, and the
# VM needs the same public key every time.
resource "azurerm_key_vault_secret" "elk_ssh_public_key" {
  name             = "elk-ssh-public-key"
  key_vault_id     = module.elk_key_vault.id
  value_wo         = ephemeral.tls_private_key.elk.public_key_openssh
  value_wo_version = local.elk_ssh_key_version

  depends_on = [azurerm_network_security_rule.monitoring_pe_allow_https_from_runner]
}

# Reads the public key back from the key vault, to give it to the VM.
data "azurerm_key_vault_secret" "elk_ssh_public_key" {
  name         = azurerm_key_vault_secret.elk_ssh_public_key.name
  version      = azurerm_key_vault_secret.elk_ssh_public_key.version # waits until the secret exists
  key_vault_id = module.elk_key_vault.id
}

locals {
  # Accounts of Elasticsearch, each with its own password.
  elk_accounts = toset([
    "elastic",       # administrator
    "kibana-system", # Kibana, to read what it displays
    "logstash",      # Logstash, to write the logs
  ])

  # To replace the three passwords: add 1, then run the pipeline.
  elk_password_version = 1
}

# One password per account, kept in memory only, like the SSH key above.
# Letters and digits only: these passwords go into configuration files, where a quote or a "$"
# could be misread. With 32 characters, they are still impossible to guess.
ephemeral "random_password" "elk" {
  for_each = local.elk_accounts

  length  = 32
  special = false
}

# Passwords, read by the pipeline to configure the VM with Ansible, and by an administrator to
# open Kibana.
resource "azurerm_key_vault_secret" "elk_password" {
  for_each = local.elk_accounts

  name             = "elk-${each.key}-password"
  key_vault_id     = module.elk_key_vault.id
  value_wo         = ephemeral.random_password.elk[each.key].result
  value_wo_version = local.elk_password_version

  # Without this rule, the runner may be refused by the NSG of the key vault
  depends_on = [azurerm_network_security_rule.monitoring_pe_allow_https_from_runner]
}

# Key that Kibana uses to encrypt its alerts before storing them. Without a fixed key, Kibana
# refuses to create any alert.
ephemeral "random_password" "kibana_encryption_key" {
  length  = 32
  special = false
}

# Encryption key of Kibana, read by the pipeline to configure the VM with Ansible.
# Apart from the passwords, because it must not change with them: Kibana could no longer read
# the alerts encrypted with the old key.
resource "azurerm_key_vault_secret" "kibana_encryption_key" {
  name             = "elk-kibana-encryption-key"
  key_vault_id     = module.elk_key_vault.id
  value_wo         = ephemeral.random_password.kibana_encryption_key.result
  value_wo_version = 1

  # Without this rule, the runner may be refused by the NSG of the key vault
  depends_on = [azurerm_network_security_rule.monitoring_pe_allow_https_from_runner]
}

# The ELK VM. Its public IP has one use: downloading software and updates from the Internet.
# Nobody can connect to the VM through it.
module "elk_vm" {
  source = "../modules/linux-vm"

  name_prefix          = "orion-np-elk"
  resource_group_name  = data.azurerm_resource_group.platform["monitoring"].name
  location             = data.azurerm_resource_group.platform["monitoring"].location
  subnet_id            = azurerm_subnet.platform["elk"].id
  size                 = "Standard_E2as_v6" # 2 vCPU, 16 GB: Elasticsearch needs memory more than CPU
  admin_ssh_public_key = data.azurerm_key_vault_secret.elk_ssh_public_key.value
}

# Lets the runner connect to the VM in SSH: Ansible from the pipeline, and an administrator
# going through the runner.
resource "azurerm_network_security_rule" "elk_allow_ssh_from_runner" {
  name                        = "allow-ssh-from-runner"
  resource_group_name         = azurerm_network_security_group.platform["elk"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["elk"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = data.azurerm_subnet.runner.address_prefixes[0]
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["elk"].prefix
  destination_port_range      = "22"
}

# Lets the cluster send its logs to Logstash. Pods leave the cluster with the address of their
# node, so the rule names the subnet of the nodes, not the addresses of the pods.
resource "azurerm_network_security_rule" "elk_allow_logs_from_aks" {
  name                        = "allow-logs-from-aks"
  resource_group_name         = azurerm_network_security_group.platform["elk"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["elk"].name
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.subnets["aks"].prefix
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["elk"].prefix
  destination_port_range      = "5044"
}

# Lets an administrator open Kibana, through the SSH tunnel of the runner. Kibana is never
# published on the Internet.
resource "azurerm_network_security_rule" "elk_allow_kibana_from_runner" {
  name                        = "allow-kibana-from-runner"
  resource_group_name         = azurerm_network_security_group.platform["elk"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["elk"].name
  priority                    = 120
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = data.azurerm_subnet.runner.address_prefixes[0]
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["elk"].prefix
  destination_port_range      = "5601"
}

# Refuses everything else, including the other peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "elk_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.platform["elk"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["elk"].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}
