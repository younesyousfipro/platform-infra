# Docs:
#   variable block                https://developer.hashicorp.com/terraform/language/block/variable

# Values that depend on the administrator's machine. Set in terraform.tfvars (git-ignored:
# a home IP has no place in a public repo).

# Public IP of the administrator, the only source allowed to SSH into the runner.
# Changes with the home connection: update it here, then apply.
variable "admin_ip" {
  description = "Public IPv4 address of the administrator, allowed to SSH into the runner"
  type        = string
}

# Public half of the SSH key dedicated to the runner (the private half stays on the
# administrator's machine). Not a secret, kept out of git with the IP for simplicity.
variable "admin_ssh_public_key" {
  description = "Public SSH key of the administrator for the runner VM (ssh-ed25519 ...)"
  type        = string
}
