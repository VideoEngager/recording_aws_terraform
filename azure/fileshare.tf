resource "random_string" "sa_suffix" {
  length  = 6
  special = false
  upper   = false
}

# use_nfs_storage: Premium FileStorage with an NFS 4.1 share (equivalent of AWS
# EFS, no keys, access by network rules / private endpoint), otherwise SMB share
resource "azurerm_storage_account" "sa" {
  name                     = "shareddata${random_string.sa_suffix.result}"
  resource_group_name      = azurerm_resource_group.rg.name
  location                 = azurerm_resource_group.rg.location
  account_kind             = var.use_nfs_storage ? "FileStorage" : "StorageV2"
  account_tier             = var.use_nfs_storage ? "Premium" : "Standard"
  account_replication_type = "LRS"
  # plain NFS clients can't use TLS
  https_traffic_only_enabled = !var.use_nfs_storage
}

resource "azurerm_storage_share" "fs" {
  name               = "recordings-storage"
  storage_account_id = azurerm_storage_account.sa.id
  enabled_protocol   = var.use_nfs_storage ? "NFS" : "SMB"
  # premium shares are provisioned with min 100 GB
  quota = var.use_nfs_storage ? max(var.fileshare_quota, 100) : var.fileshare_quota
}

resource "azurerm_storage_account_network_rules" "sa_rules" {
  storage_account_id         = azurerm_storage_account.sa.id
  default_action             = "Deny"
  virtual_network_subnet_ids = concat(
    [azurerm_subnet.subnet.id],
    azurerm_subnet.processing_private[*].id
  )
  bypass                     = ["AzureServices", "Metrics", "Logging"]
  # Allow the public IP of the machine running Terraform!
  ip_rules = [chomp(data.http.my_public_ip.response_body)]

  depends_on = [
    azurerm_storage_share.fs
  ]
}

data "http" "my_public_ip" {
  url = "https://ipv4.icanhazip.com"
}

# ---------------------------------------------------------------------------
# NFS share private endpoint with a fixed IP (equivalent of the AWS EFS mount
# targets x.y.1.100 / x.y.2.100), reached by the k8s apps over VNet peering.
# The VMs keep using the service endpoint (no private DNS zone in this VNet).
# ---------------------------------------------------------------------------
locals {
  use_storage_private_endpoint = var.use_nfs_storage && var.use_vnet_peering
  storage_private_endpoint_ip  = local.use_storage_private_endpoint ? cidrhost(azurerm_subnet.storage_pe[0].address_prefixes[0], 100) : null
}

resource "azurerm_subnet" "storage_pe" {
  count                = local.use_storage_private_endpoint ? 1 : 0
  name                 = "storage-pe"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [cidrsubnet(var.vnet_cidr_block, 8, 11)]
}

resource "azurerm_private_endpoint" "storage" {
  count               = local.use_storage_private_endpoint ? 1 : 0
  name                = "${var.resource_prefix}-storage-pe"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  subnet_id           = azurerm_subnet.storage_pe[0].id

  private_service_connection {
    name                           = "${var.resource_prefix}-storage-file"
    private_connection_resource_id = azurerm_storage_account.sa.id
    subresource_names              = ["file"]
    is_manual_connection           = false
  }

  ip_configuration {
    name               = "storage-file"
    private_ip_address = local.storage_private_endpoint_ip
    subresource_name   = "file"
    member_name        = "file"
  }
}
