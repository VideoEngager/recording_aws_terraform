# ---------------------------------------------------------------------------
# Application Gateway (L7) - mirrors AWS ALB listeners for kurento & processing
# ---------------------------------------------------------------------------

locals {
  appgw_cert_name = "appgw-cert"

  appgw_services = concat(
    [
      {
        key        = "kurento"
        port       = var.kurento_listen_port
        pool       = "kurento"
        probe_path = "/"
        match      = ["426"]
        protocol   = var.use_ssl_for_app_gateway ? "Https" : "Http"
      },
      {
        key        = "processing"
        port       = var.recording_service_listen_port
        pool       = "processing"
        probe_path = "/health"
        match      = ["200"]
        protocol   = var.use_ssl_for_app_gateway ? "Https" : "Http"
      },
    ],
    var.use_archiver_service ? [{
      key        = "archiver"
      port       = var.archiver_service_listen_port
      pool       = "processing"
      probe_path = "/health"
      match      = ["200"]
      protocol   = var.use_ssl_for_app_gateway ? "Https" : "Http"
    }] : [],
    var.use_verint_connector_service ? [{
      key        = "verint"
      port       = var.verint_connector_listen_port
      pool       = "processing"
      probe_path = "/health"
      match      = ["200"]
      protocol   = var.use_ssl_for_app_gateway ? "Https" : "Http"
    }] : [],
    var.use_aws_transcribe_service ? [{
      key        = "transcribe"
      port       = var.aws_transcribe_listen_port
      pool       = "processing"
      probe_path = "/health"
      match      = ["200"]
      protocol   = var.use_ssl_for_app_gateway ? "Https" : "Http"
    }] : [],
  )

  appgw_services_map = {
    for idx, svc in local.appgw_services : svc.key => merge(svc, {
      priority = 100 + idx * 10
    })
  }

  appgw_public_frontend_name  = "frontend-ip-config"
  appgw_private_frontend_name = "private-frontend-ip-config"
  appgw_pl_config_name        = "recording-pl"
  # Top of the Application Gateway subnet, as recommended for static private frontends.
  appgw_private_ip = cidrhost(azurerm_subnet.appgw_subnet.address_prefixes[0], 254)
  # private frontend: reached through Private Link or over VNet peering
  appgw_private_frontend_enabled = var.use_private_link || var.use_vnet_peering

  # Public listeners keep their original names; private listeners are plain HTTP
  # on the same frontend ports and are reached through Private Link or peering.
  appgw_listeners = merge(
    var.appgw_public_listeners_enabled ? {
      for key, svc in local.appgw_services_map : "${key}-listener" => {
        service  = key
        rule     = "${key}-rule"
        frontend = local.appgw_public_frontend_name
        protocol = svc.protocol
        pool     = svc.pool
        priority = svc.priority
      }
    } : {},
    local.appgw_private_frontend_enabled ? {
      for key, svc in local.appgw_services_map : "${key}-private-listener" => {
        service  = key
        rule     = "${key}-private-rule"
        frontend = local.appgw_private_frontend_name
        protocol = "Http"
        pool     = svc.pool
        priority = svc.priority + 400
      }
    } : {},
  )

  appgw_inbound_ports = distinct(concat(
    [var.kurento_listen_port, var.recording_service_listen_port],
    var.use_archiver_service ? [var.archiver_service_listen_port] : [],
    var.use_verint_connector_service ? [var.verint_connector_listen_port] : [],
    var.use_aws_transcribe_service ? [var.aws_transcribe_listen_port] : [],
  ))
}

resource "azurerm_public_ip" "appgw_pip" {
  name                = "${var.resource_prefix}-appgw-pip"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = local.location_supports_zones ? var.vm_availability_zones : null
}

resource "azurerm_application_gateway" "recording" {
  name                = "${var.resource_prefix}-appgw"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  zones               = local.location_supports_zones ? var.vm_availability_zones : null

  sku {
    name     = "Standard_v2"
    tier     = "Standard_v2"
    capacity = var.appgw_capacity
  }

  gateway_ip_configuration {
    name      = "gateway-ip-config"
    subnet_id = azurerm_subnet.appgw_subnet.id
  }

  frontend_ip_configuration {
    name                 = local.appgw_public_frontend_name
    public_ip_address_id = azurerm_public_ip.appgw_pip.id
  }

  dynamic "frontend_ip_configuration" {
    for_each = local.appgw_private_frontend_enabled ? [1] : []
    content {
      name                            = local.appgw_private_frontend_name
      subnet_id                       = azurerm_subnet.appgw_subnet.id
      private_ip_address_allocation   = "Static"
      private_ip_address              = local.appgw_private_ip
      private_link_configuration_name = var.use_private_link ? local.appgw_pl_config_name : null
    }
  }

  dynamic "private_link_configuration" {
    for_each = var.use_private_link ? [1] : []
    content {
      name = local.appgw_pl_config_name

      dynamic "ip_configuration" {
        for_each = range(var.private_link_ip_count)
        content {
          name                          = "pl-ip-config-${ip_configuration.value + 1}"
          subnet_id                     = azurerm_subnet.appgw_pl_subnet[0].id
          private_ip_address_allocation = "Dynamic"
          primary                       = ip_configuration.value == 0
        }
      }
    }
  }

  backend_address_pool {
    name         = "kurento"
    ip_addresses = [for nic in azurerm_network_interface.kurento_nic : nic.private_ip_address]
  }

  backend_address_pool {
    name         = "processing"
    ip_addresses = [for nic in azurerm_network_interface.processing_nic : nic.private_ip_address]
  }

  dynamic "frontend_port" {
    for_each = local.appgw_services_map
    content {
      name = "${frontend_port.value.key}-port"
      port = frontend_port.value.port
    }
  }

  dynamic "probe" {
    for_each = local.appgw_services_map
    content {
      name                                      = "${probe.value.key}-probe"
      protocol                                  = "Http"
      path                                      = probe.value.probe_path
      interval                                  = 30
      timeout                                   = 30
      unhealthy_threshold                       = 3
      pick_host_name_from_backend_http_settings = true

      match {
        status_code = probe.value.match
      }
    }
  }

  dynamic "backend_http_settings" {
    for_each = local.appgw_services_map
    content {
      name                                = "${backend_http_settings.value.key}-settings"
      cookie_based_affinity               = "Enabled"
      port                                = backend_http_settings.value.port
      protocol                            = "Http"
      request_timeout                     = 900
      probe_name                          = "${backend_http_settings.value.key}-probe"
      pick_host_name_from_backend_address = true
    }
  }

  dynamic "ssl_certificate" {
    for_each = var.use_ssl_for_app_gateway && var.appgw_public_listeners_enabled ? { (local.appgw_cert_name) = true } : {}
    content {
      name     = ssl_certificate.key
      data     = filebase64("${path.module}/appgatewaycert.pfx")
      password = var.app_gateway_cert_password
    }
  }

  dynamic "http_listener" {
    for_each = local.appgw_listeners
    content {
      name                           = http_listener.key
      frontend_ip_configuration_name = http_listener.value.frontend
      frontend_port_name             = "${http_listener.value.service}-port"
      protocol                       = http_listener.value.protocol
      ssl_certificate_name           = http_listener.value.protocol == "Https" ? local.appgw_cert_name : null
    }
  }

  dynamic "request_routing_rule" {
    for_each = local.appgw_listeners
    content {
      name                       = request_routing_rule.value.rule
      rule_type                  = "Basic"
      http_listener_name         = request_routing_rule.key
      backend_address_pool_name  = request_routing_rule.value.pool
      backend_http_settings_name = "${request_routing_rule.value.service}-settings"
      priority                   = request_routing_rule.value.priority
    }
  }
}
