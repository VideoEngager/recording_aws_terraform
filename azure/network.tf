resource "azurerm_resource_group" "rg" {
  name     = "${var.resource_prefix}-rg"
  location = var.location
}

resource "azurerm_virtual_network" "vnet" {
  name                = "${var.resource_prefix}-vnet"
  address_space       = [var.vnet_cidr_block]
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_subnet" "subnet" {
  name                 = "internal"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [cidrsubnet(var.vnet_cidr_block, 8, 1)]

  # Enable the Storage Service Endpoint to lock down storage account
  service_endpoints = ["Microsoft.Storage"]
}

resource "azurerm_subnet" "appgw_subnet" {
  name                 = "appgw"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [cidrsubnet(var.vnet_cidr_block, 8, 2)]
}

# Dedicated subnet for the Application Gateway Private Link IP configurations
# (must not be the Application Gateway subnet).
resource "azurerm_subnet" "appgw_pl_subnet" {
  count                = var.use_private_link ? 1 : 0
  name                 = "appgw-pl"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [cidrsubnet(one(azurerm_virtual_network.vnet.address_space), 8, 10)]

  private_link_service_network_policies_enabled = false
}

# ---------------------------------------------------------------------------
# Processing private subnets + NAT Gateways (when use_nat_gw = true)
# One zonal NAT Gateway + private subnet per availability zone so processing
# VMs keep multi-AZ placement. Each NAT public IP is the only public address
# for that zone; processing NICs stay private-only.
# ---------------------------------------------------------------------------

resource "azurerm_subnet" "processing_private" {
  count                = local.nat_gw_count
  name                 = local.location_supports_zones ? "processing-private-${var.vm_availability_zones[count.index]}" : "processing-private"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [cidrsubnet(one(azurerm_virtual_network.vnet.address_space), 8, 3 + count.index)]
  service_endpoints    = ["Microsoft.Storage"]

  # Outbound goes through the NAT Gateway, not Azure default outbound access.
  default_outbound_access_enabled = false
}

resource "azurerm_public_ip" "nat_pip" {
  count               = local.nat_gw_count
  name                = local.location_supports_zones ? "${var.resource_prefix}-nat-pip-${var.vm_availability_zones[count.index]}" : "${var.resource_prefix}-nat-pip"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = local.location_supports_zones ? [var.vm_availability_zones[count.index]] : null
}

resource "azurerm_nat_gateway" "processing" {
  count                   = local.nat_gw_count
  name                    = local.location_supports_zones ? "${var.resource_prefix}-processing-nat-${var.vm_availability_zones[count.index]}" : "${var.resource_prefix}-processing-nat"
  location                = azurerm_resource_group.rg.location
  resource_group_name     = azurerm_resource_group.rg.name
  sku_name                = "Standard"
  idle_timeout_in_minutes = 10
  zones                   = local.location_supports_zones ? [var.vm_availability_zones[count.index]] : null
}

resource "azurerm_nat_gateway_public_ip_association" "processing" {
  count                = local.nat_gw_count
  nat_gateway_id       = azurerm_nat_gateway.processing[count.index].id
  public_ip_address_id = azurerm_public_ip.nat_pip[count.index].id
}

resource "azurerm_subnet_nat_gateway_association" "processing_private" {
  count          = local.nat_gw_count
  subnet_id      = azurerm_subnet.processing_private[count.index].id
  nat_gateway_id = azurerm_nat_gateway.processing[count.index].id
}

# ---------------------------------------------------------------------------
# VNet peering with the controlling k8s VNet (equivalent of AWS 07-VPC-Peering.tf).
# The controlling side creates the reverse peering; Azure adds the routes.
# ---------------------------------------------------------------------------
resource "azurerm_virtual_network_peering" "controlling" {
  count                        = var.use_vnet_peering ? 1 : 0
  name                         = "${var.resource_prefix}-to-controlling"
  resource_group_name          = azurerm_resource_group.rg.name
  virtual_network_name         = azurerm_virtual_network.vnet.name
  remote_virtual_network_id    = var.controlling_vnet_id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = false
}
