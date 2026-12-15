# Docs:
#   Local values (style guide)             https://developer.hashicorp.com/terraform/language/style

# Values used by several files of this folder. A value used by one file only is defined at
# the top of that file (HashiCorp style guide).
locals {
  # Region of every resource of this folder (West Europe refused for this new tenant)
  location = "francecentral"
}
