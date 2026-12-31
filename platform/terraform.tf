# Docs:
#   terraform block               https://developer.hashicorp.com/terraform/language/block/terraform
#   Version constraints           https://developer.hashicorp.com/terraform/language/expressions/version-constraints
#   Dependency lock file          https://developer.hashicorp.com/terraform/language/files/dependency-lock

# Settings for Terraform itself: which versions may run this folder. Same versions as
# foundation/. The exact provider version is pinned in .terraform.lock.hcl, which is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Azure resources only: this folder creates no group and no user in Entra ID
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # Creates the SSH key pair of the ELK VM
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }

    # Creates the passwords of Elasticsearch, Kibana and Logstash
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
