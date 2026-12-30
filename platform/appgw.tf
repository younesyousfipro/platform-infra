# Docs:
#   azurerm_public_ip                      https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/public_ip
#   azurerm_user_assigned_identity         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/user_assigned_identity
#   Key vault certificates on the gateway  https://learn.microsoft.com/azure/application-gateway/key-vault-certs
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   azurerm_application_gateway            https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/application_gateway
#   Components of a gateway                https://learn.microsoft.com/azure/application-gateway/application-gateway-components
#   Redirect HTTP to HTTPS                 https://learn.microsoft.com/azure/application-gateway/redirect-overview
#   Routing by path                        https://learn.microsoft.com/azure/application-gateway/url-route-overview
#   Health probes                          https://learn.microsoft.com/azure/application-gateway/application-gateway-probe-overview
#   Traffic the gateway subnet must allow  https://learn.microsoft.com/azure/application-gateway/configuration-infrastructure#network-security-groups

# -----------------------------------------------------------------------------
# Application gateway: the only public entrance, shared by the applications.
#
# It receives the requests from the Internet and passes them to the cluster, through the
# peering between the ingress and aks VNets.
# Ideally, it should be a WAF V2 gateway, but the Basic SKU is cheaper and enough for now.
# A WAF V2 is able to read the content of each request and block known web attacks (SQL
# injection, XSS). The NSG cannot: it only checks where a request comes from and its port.
# -----------------------------------------------------------------------------

# Public address of the gateway, with a free name given by Azure, since we own no domain:
# orion-np.francecentral.cloudapp.azure.com
resource "azurerm_public_ip" "appgw" {
  name                = "orion-np-appgw-pip"
  resource_group_name = data.azurerm_resource_group.platform["ingress"].name
  location            = data.azurerm_resource_group.platform["ingress"].location
  allocation_method   = "Static"
  domain_name_label   = "orion-np" # must be unique in the region, all Azure customers included
}

# Identity of the gateway: the account it uses to read the TLS certificate of an application.
# It has no right here: the owner of each key vault grants it access to its own vault.
resource "azurerm_user_assigned_identity" "appgw" {
  name                = "orion-np-appgw-kv-id"
  resource_group_name = data.azurerm_resource_group.platform["ingress"].name
  location            = data.azurerm_resource_group.platform["ingress"].location
}

# Lets visitors in from the Internet. Each new port of the gateway must be added here.
resource "azurerm_network_security_rule" "appgw_allow_http" {
  name                        = "allow-http-from-internet"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "Internet"
  source_port_range           = "*"
  destination_address_prefix  = local.subnets["appgw"].prefix
  destination_port_ranges     = ["80", "443", "8443"] # redirect to HTTPS, staging, dev
}

# Lets Azure manage the gateway: without this rule, Azure refuses to create it. These ports are
# open to the Azure service only (GatewayManager), not to the Internet.
resource "azurerm_network_security_rule" "appgw_allow_gateway_manager" {
  name                        = "allow-gateway-manager"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "GatewayManager"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "65200-65535"
}

# Lets Azure check that the instances of the gateway are alive.
resource "azurerm_network_security_rule" "appgw_allow_load_balancer" {
  name                        = "allow-load-balancer-probes"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 120
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "*"
  source_address_prefix       = "AzureLoadBalancer"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# Refuses everything else, including the peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "appgw_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.platform["appgw"].resource_group_name
  network_security_group_name = azurerm_network_security_group.platform["appgw"].name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# The gateway. A request goes through its parts in this order, the same as the blocks of each
# environment below:
#   public address + port -> listener -> routing rule -> path map -> backend pool
# MicroCRM has one public port per environment, because the gateway has a single public name:
#   port 443  -> staging
#   port 8443 -> dev
#   port 80   -> redirected to 443
# On 443 and 8443, /api goes to the back and everything else goes to the front.
resource "azurerm_application_gateway" "appgw" {
  name                = "orion-np-appgw"
  resource_group_name = data.azurerm_resource_group.platform["ingress"].name
  location            = data.azurerm_resource_group.platform["ingress"].location

  # Basic: the cheapest, still in preview. At most 5 listeners, 5 pools and 5 rules, no firewall
  # for web attacks (WAF).
  sku {
    name     = "Basic"
    tier     = "Basic"
    capacity = 1 # one instance, no spare
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.appgw.id]
  }

  # Subnet where Azure places the instances of the gateway.
  gateway_ip_configuration {
    name      = "appgw-subnet"
    subnet_id = azurerm_subnet.platform["appgw"].id
  }

  # Where the requests arrive: the public address.
  frontend_ip_configuration {
    name                 = "public"
    public_ip_address_id = azurerm_public_ip.appgw.id
  }

  # ---------------------------------------------------------------------------
  # MicroCRM: shared by staging and dev
  # ---------------------------------------------------------------------------

  # HTTPS certificate, shown to visitors on both ports: it covers the public name, whatever
  # the port. The gateway reads it in the MicroCRM key vault with its own identity (identity
  # block above).
  # The address has no version at the end on purpose: the gateway checks the vault every
  # 4 hours and takes the new certificate by itself after a renewal.
  ssl_certificate {
    name                = "microcrm-tls"
    key_vault_secret_id = "https://microcrm-np-kv-7njx.vault.azure.net/secrets/microcrm-tls"
  }

  # The gateway receives the request of the visitor, then sends a request of its own to AKS.
  # That makes two connections, each with its own port:
  #   visitor -> gateway   frontend_port, in each environment below: where visitors enter
  #   gateway -> AKS       backend_http_settings, here: how the gateway calls the front or the back
  #
  # A backend pool only says who to call (an address), these settings say how. The path map of
  # each environment puts the two together.

  # How the gateway calls the front.
  backend_http_settings {
    name                  = "microcrm-front"
    port                  = 80         # port of the Service in AKS, not the one visitors use
    protocol              = "Http"     # not encrypted between the gateway and AKS
    cookie_based_affinity = "Disabled" # any pod may answer any request
  }

  # How the gateway calls the back: same as the front, with its own health probe.
  backend_http_settings {
    name                  = "microcrm-back"
    port                  = 80
    protocol              = "Http"
    cookie_based_affinity = "Disabled"
    probe_name            = "microcrm-back"
  }

  # Health probe of the back: asks for /api every 30 seconds, and stops sending requests after 3
  # failures. The front has none here: the probe that Azure adds by default asks for /, which the
  # front answers but the back does not.
  probe {
    name                = "microcrm-back"
    protocol            = "Http"
    host                = "127.0.0.1" # name put in the request, as in the default probe of Azure
    path                = "/api"
    interval            = 30
    timeout             = 30
    unhealthy_threshold = 3
  }

  # ---------------------------------------------------------------------------
  # MicroCRM staging: port 443
  # ---------------------------------------------------------------------------

  # Port where visitors enter.
  frontend_port {
    name = "microcrm-staging"
    port = 443
  }

  # Listener: waits for requests on the public address and this port.
  http_listener {
    name                           = "microcrm-staging"
    frontend_ip_configuration_name = "public"
    frontend_port_name             = "microcrm-staging"
    protocol                       = "Https"
    ssl_certificate_name           = "microcrm-tls"
  }

  # Routing rule: sends what the listener receives to the path map below.
  request_routing_rule {
    name               = "microcrm-staging"
    priority           = 100
    rule_type          = "PathBasedRouting"
    http_listener_name = "microcrm-staging"
    url_path_map_name  = "microcrm-staging"
  }

  # Path map: chooses the pool from the path of the request.
  url_path_map {
    name = "microcrm-staging"

    # Everything that no path_rule matches goes to the front
    default_backend_address_pool_name  = "microcrm-staging-front" # who to call
    default_backend_http_settings_name = "microcrm-front"         # how to call it

    path_rule {
      name                       = "api"
      paths                      = ["/api", "/api/*"]
      backend_address_pool_name  = "microcrm-staging-back" # who to call
      backend_http_settings_name = "microcrm-back"         # how to call it
    }
  }

  # Backend pools: the private addresses of the front and the back. They are chosen in the
  # microcrm repository (helm/microcrm/values-staging.yaml): changing one there means changing
  # it here too.
  backend_address_pool {
    name         = "microcrm-staging-front"
    ip_addresses = ["10.10.0.210"]
  }

  backend_address_pool {
    name         = "microcrm-staging-back"
    ip_addresses = ["10.10.0.211"]
  }

  # ---------------------------------------------------------------------------
  # MicroCRM dev: port 8443
  # ---------------------------------------------------------------------------

  # Port where visitors enter.
  frontend_port {
    name = "microcrm-dev"
    port = 8443
  }

  # Listener: waits for requests on the public address and this port.
  http_listener {
    name                           = "microcrm-dev"
    frontend_ip_configuration_name = "public"
    frontend_port_name             = "microcrm-dev"
    protocol                       = "Https"
    ssl_certificate_name           = "microcrm-tls"
  }

  # Routing rule: sends what the listener receives to the path map below.
  request_routing_rule {
    name               = "microcrm-dev"
    priority           = 110
    rule_type          = "PathBasedRouting"
    http_listener_name = "microcrm-dev"
    url_path_map_name  = "microcrm-dev"
  }

  # Path map: chooses the pool from the path of the request.
  url_path_map {
    name = "microcrm-dev"

    # Everything that no path_rule matches goes to the front
    default_backend_address_pool_name  = "microcrm-dev-front" # who to call
    default_backend_http_settings_name = "microcrm-front"     # how to call it

    path_rule {
      name                       = "api"
      paths                      = ["/api", "/api/*"]
      backend_address_pool_name  = "microcrm-dev-back" # who to call
      backend_http_settings_name = "microcrm-back"     # how to call it
    }
  }

  # Backend pools: the private addresses of the front and the back. They are chosen in the
  # microcrm repository (helm/microcrm/values-dev.yaml): changing one there means changing
  # it here too.
  backend_address_pool {
    name         = "microcrm-dev-front"
    ip_addresses = ["10.10.0.200"]
  }

  backend_address_pool {
    name         = "microcrm-dev-back"
    ip_addresses = ["10.10.0.201"]
  }

  # ---------------------------------------------------------------------------
  # Port 80: sends every visitor to HTTPS (staging)
  # ---------------------------------------------------------------------------
  # Must stay open: Let's Encrypt always calls port 80 to renew the certificate. It follows
  # the redirect and gets its answer from the front of staging.

  # Port where visitors enter when they type the address without https.
  frontend_port {
    name = "http-to-https"
    port = 80
  }

  # Listener: waits for requests on the public address and this port.
  http_listener {
    name                           = "http-to-https"
    frontend_ip_configuration_name = "public"
    frontend_port_name             = "http-to-https"
    protocol                       = "Http"
  }

  # Routing rule: no path map and no pool here, the gateway answers by itself with a redirect.
  request_routing_rule {
    name                        = "http-to-https"
    priority                    = 120
    rule_type                   = "Basic"
    http_listener_name          = "http-to-https"
    redirect_configuration_name = "http-to-https"
  }

  # Redirect: tells the browser to ask again in HTTPS, for the same page.
  redirect_configuration {
    name                 = "http-to-https"
    redirect_type        = "Permanent"
    target_listener_name = "microcrm-staging"
    include_path         = true
    include_query_string = true
  }

  # The NSG and its rules come first: Azure checks them when it creates the gateway.
  depends_on = [
    azurerm_subnet_network_security_group_association.platform,
    azurerm_network_security_rule.appgw_allow_http,
    azurerm_network_security_rule.appgw_allow_gateway_manager,
    azurerm_network_security_rule.appgw_allow_load_balancer,
    azurerm_network_security_rule.appgw_deny_all_inbound,
  ]
}
