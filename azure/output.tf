output "appgw_public_ip" {
  description = "Public IP address of the Application Gateway frontend."
  value       = azurerm_public_ip.appgw_pip.ip_address
}

output "nat_gateway_public_ip" {
  description = "Public IP address(es) of the processing NAT Gateway(s). One per availability zone when zones are enabled; empty when use_nat_gw is false. Use these addresses to allowlist processing egress."
  value       = azurerm_public_ip.nat_pip[*].ip_address
}

output "kurento_public_ips" {
  description = "Public IP addresses of the kurento VMs."
  value       = azurerm_public_ip.kurento_pip[*].ip_address
}

output "processing_public_ips" {
  description = "Public IP addresses of the processing VMs. Empty when use_nat_gw is true (processing nodes have private IPs only)."
  value       = azurerm_public_ip.processing_pip[*].ip_address
}

output "appgw_fqdn" {
  description = "FQDN of the Application Gateway frontend public IP."
  value       = azurerm_public_ip.appgw_pip.fqdn
}

output "log_analytics_workspace_id" {
  description = "Resource ID of the Log Analytics workspace collecting instance logs."
  value       = azurerm_log_analytics_workspace.law.id
}

output "log_analytics_workspace_name" {
  description = "Name of the Log Analytics workspace collecting instance logs."
  value       = azurerm_log_analytics_workspace.law.name
}

output "kurento_log_table_name" {
  description = "Log Analytics custom table holding kurento + coturn logs (query with KQL)."
  value       = local.kurento_table_name
}

output "processing_log_table_name" {
  description = "Log Analytics custom table holding recsvc/archiver/verint/transcribe logs (query with KQL)."
  value       = local.recsvc_table_name
}

# ---------------------------------------------------------------------------
# Hand-off values for the controlling k8s apps (VNet peering or Private Link)
# ---------------------------------------------------------------------------

output "appgw_id" {
  description = "Resource ID of the Application Gateway. Consumers use it as the private endpoint target (cross-tenant endpoints must use the resource ID)."
  value       = azurerm_application_gateway.recording.id
}

output "appgw_private_link_subresource_name" {
  description = "Target sub-resource (frontend IP configuration name) for consumer private endpoints. Null when use_private_link is false."
  value       = var.use_private_link ? local.appgw_private_frontend_name : null
}

output "appgw_private_frontend_ip" {
  description = "Private frontend IP of the Application Gateway inside the recording VNet (apps use http://<ip>:<port> over VNet peering). Null without use_private_link / use_vnet_peering."
  value       = local.appgw_private_frontend_enabled ? local.appgw_private_ip : null
}

output "appgw_service_ports" {
  description = "Recording service ports exposed by the Application Gateway (plain HTTP on the private listeners)."
  value       = { for key, svc in local.appgw_services_map : key => svc.port }
}

output "appgw_private_endpoint_connections" {
  description = "Private endpoint connections on the Application Gateway."
  value       = azurerm_application_gateway.recording.private_endpoint_connection
}

output "storage_account_name" {
  value = azurerm_storage_account.sa.name
}

output "file_share_name" {
  value = azurerm_storage_share.fs.name
}

output "vnet_id" {
  description = "Recording VNet resource ID; the controlling k8s side peers with it (recording_vnet_peerings.vnet_id)."
  value       = azurerm_virtual_network.vnet.id
}

output "vnet_cidr_block" {
  value = var.vnet_cidr_block
}

output "vnet_peering_id" {
  value = azurerm_virtual_network_peering.controlling[*].id
}

output "storage_private_endpoint_ip" {
  description = "Fixed IP of the NFS share private endpoint (equivalent of the AWS EFS mount target IP). Null without use_nfs_storage + use_vnet_peering."
  value       = local.storage_private_endpoint_ip
}

output "nfs_mount_target" {
  description = "Mount target for the k8s apps (MOUNT_POINTS). Null without use_nfs_storage."
  value       = var.use_nfs_storage ? "azfiles://${azurerm_storage_account.sa.name}/${azurerm_storage_share.fs.name}" : null
}
