# ---------------------------------------------------------------------------
# Dynamic "Latest" Image Lookup
# ---------------------------------------------------------------------------

data "azurerm_shared_image_version" "kurento_version" {
  count               = var.kurento_image_resource_id == "" ? 1 : 0
  name                = var.image_tag_version
  image_name          = var.kurento_image_name_prefix
  gallery_name        = var.image_gallery_name
  resource_group_name = var.image_rg_name
}


# ---------------------------------------------------------------------------
#  Kurento Public IP Address
# ---------------------------------------------------------------------------

resource "azurerm_public_ip" "kurento_pip" {
  count               = local.kurento_instance_count
  name                = "${var.resource_prefix}-kurento-pip-${count.index + 1}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = local.location_supports_zones ? [var.vm_availability_zones[count.index % length(var.vm_availability_zones)]] : null
}

resource "azurerm_network_interface" "kurento_nic" {
  count               = local.kurento_instance_count
  name                = "${var.resource_prefix}-kurento-nic-${count.index + 1}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.subnet.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.kurento_pip[count.index].id
  }
}

# ---------------------------------------------------------------------------
# Virtual Machine
# ---------------------------------------------------------------------------

resource "azurerm_linux_virtual_machine" "kurento" {
  count               = local.kurento_instance_count
  name                = "${var.resource_prefix}-kurento-${count.index + 1}"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  size                = var.kurento_vm_size
  admin_username      = "ubuntu"
  zone                = local.location_supports_zones ? var.vm_availability_zones[count.index % length(var.vm_availability_zones)] : null

  network_interface_ids = [
    azurerm_network_interface.kurento_nic[count.index].id,
  ]

  identity {
    type = "SystemAssigned"
  }

  tags = {
    Version = var.image_tag_version
  }

  admin_ssh_key {
    username   = "ubuntu"
    public_key = tls_private_key.throwaway.public_key_openssh
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_id = var.kurento_image_resource_id != "" ? var.kurento_image_resource_id : data.azurerm_shared_image_version.kurento_version.0.id

  user_data = base64encode(templatefile("${path.module}/kurento_startup.sh.tftpl", {
    storage_account_name = azurerm_storage_account.sa.name
    storage_account_key  = azurerm_storage_account.sa.primary_access_key
    file_share_name      = azurerm_storage_share.fs.name
    storage_protocol     = var.use_nfs_storage ? "nfs" : "smb"

    coturn_listener_port     = var.coturn_listener_port
    coturn_alt_listener_port = var.coturn_alt_listener_port
    internal_ip              = "127.0.0.1"
    turn_server_username     = random_string.random_username.result
    turn_server_password     = random_password.password.result
    turn_server_min_port     = var.min_port
    turn_server_max_port     = var.max_port
    turn_internal_ip         = "127.0.0.1"

    media_output_dir = var.media_input_mount_dir
  }))
}

moved {
  from = azurerm_public_ip.kurento_pip
  to   = azurerm_public_ip.kurento_pip[0]
}

moved {
  from = azurerm_network_interface.kurento_nic
  to   = azurerm_network_interface.kurento_nic[0]
}

moved {
  from = azurerm_linux_virtual_machine.kurento
  to   = azurerm_linux_virtual_machine.kurento[0]
}
