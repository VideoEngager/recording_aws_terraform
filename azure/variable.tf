variable "resource_prefix" {
  type    = string
  default = "recording-azure-1"
}

variable "location" {
  type    = string
  default = "germanywestcentral"
}

variable "image_rg_name" {
  type    = string
  default = "recording-amis"
}

variable "kurento_image_name_prefix" {
  type    = string
  default = "kurento-prod-image"
}

variable "processing_image_name_prefix" {
  type    = string
  default = "processing-prod-image"
}

variable "image_gallery_name" {
  type    = string
  default = "videoengager_recording"
}

variable "image_tag_version" {
  type    = string
  default = "8.7.5"
}

variable "vm_availability_zones" {
  type        = list(string)
  description = "List of availability zones to deploy VMs into.if empty or contains only one zone, VMs will be deployed without zone support."
  default     = ["1", "2"]
}

variable "min_port" {
  type        = number
  default     = 55002
  description = "Lower bound of the UDP port range for relay endpoints allocation."
}


variable "max_port" {
  type        = number
  default     = 65535
  description = "Upper bound of the UDP port range for relay endpoints allocation."
}



variable "coturn_listener_port" {
  type    = number
  default = 3478
}


variable "coturn_alt_listener_port" {
  type    = number
  default = 55000
}

variable "kurento_listen_port" {
  type    = number
  default = 8888
}

variable "media_input_mount_dir" {
  default = "/rec"
  type    = string
}

variable "media_output_mount_dir" {
  default = "/rec"
  type    = string
}

variable "media_mixer_dir" {
  default = "/outdir"
  type    = string
}

variable "media_file_ready_dir" {
  default = "/s3"
  type    = string
}

variable "recording_service_listen_port" {
  type    = number
  default = 7002
}

variable "archiver_service_listen_port" {
  type    = number
  default = 7022
}

variable "mixer_tool" {
  type        = string
  default     = "ffmpeg"
  description = "ffmpeg for Linux and full path to ffmpeg tool for Windows"
}

variable "genesys_webdav_server_url" {
  type        = string
  description = "WebDAV server URL"
  default     = ""
}


variable "genesys_username" {
  type        = string
  description = "user name if authentication (basic/digest) is required"
  default     = ""
}


variable "genesys_password" {
  type        = string
  description = "password  if authentication (basic/digest) is required"
  default     = ""
}



variable "reporter_host" {
  type        = string
  default     = "https://videome.leadsecure.com"
  description = "rest server address:port for the RecAPI"
}


variable "reporter_path" {
  type        = string
  default     = "/api/recordings"
  description = "rest server path for the RecAPI"
}

variable "use_archiver_service" {
  default     = false
  type        = bool
  description = "if true enables archiver service"
}

variable "use_verint_connector_service" {
  default     = false
  type        = bool
  description = "if true enables verint connector service"
}

variable "verint_connector_listen_port" {
  type    = number
  default = 7005
}

variable "use_aws_transcribe_service" {
  default     = false
  type        = bool
  description = "if true enables AWS transcribe service"
}

variable "aws_transcribe_listen_port" {
  type    = number
  default = 7006
}

variable "appgw_capacity" {
  type        = number
  default     = 1
  description = "Instance count for the Application Gateway (Standard_v2)."
}

variable "appgw_allowed_cidrs" {
  type        = list(string)
  default     = ["0.0.0.0/0"]
  description = "Source CIDR blocks allowed inbound to Application Gateway listener ports. Use specific /32 or subnet ranges to restrict access."
}

variable "use_ssl_for_app_gateway" {
  type        = bool
  default     = true
  description = "If true, the kurento and processing Application Gateway listeners use HTTPS with the certificate from appgatewaycert.pfx (located next to the Terraform files). If false, infrastructure is left as HTTP (current behavior)."
}

variable "app_gateway_cert_password" {
  type        = string
  default     = "1234"
  sensitive   = true
  description = "Password protecting appgatewaycert.pfx. Only used when use_ssl_for_app_gateway is true."
}

variable "kurento_vm_size" {
  type        = string
  default     = "Standard_B1s"
  description = "VM size for kurento instances. Must be available in all deployment availability zones (e.g. Standard_B2ats_v2 when Standard_B1s has capacity restrictions)."
}

variable "processing_vm_size" {
  type        = string
  default     = "Standard_B1s"
  description = "VM size for processing instances. Must be available in all deployment availability zones (e.g. Standard_B2ats_v2 when Standard_B1s has capacity restrictions)."
}

variable "kurento_node_count" {
  type        = number
  default     = 1
  description = "Scaling unit for kurento instances. In regions with 2 availability zones, total instances = kurento_node_count * 2 (one set per zone, e.g. 1 -> 2 instances, 2 -> 4 instances), distributed with odd instance numbers in zone A and even instance numbers in zone B. In regions without availability zones, total instances = kurento_node_count."
  validation {
    condition     = var.kurento_node_count >= 1
    error_message = "kurento_node_count must be >= 1."
  }
}

variable "processing_node_count" {
  type        = number
  default     = 1
  description = "Scaling unit for processing instances. In regions with 2 availability zones, total instances = processing_node_count * 2 (one set per zone, e.g. 1 -> 2 instances, 2 -> 4 instances), distributed with odd instance numbers in zone A and even instance numbers in zone B. In regions without availability zones, total instances = processing_node_count."
  validation {
    condition     = var.processing_node_count >= 1
    error_message = "processing_node_count must be >= 1."
  }
}

variable "ssh_allowed_cidrs" {
  type        = list(string)
  default     = ["*"]
  description = "Source IP addresses/CIDR blocks allowed to SSH (TCP/22) into the kurento and processing VMs. Use \"*\" to allow access from anywhere, or an empty list ([]) to disable SSH access entirely."
}

variable "use_nat_gw" {
  default     = false
  type        = bool
  description = "If true, processing nodes are placed in private subnet(s) with only private IPs and use NAT Gateway(s) for outbound internet. In multi-AZ regions, one zonal NAT Gateway and private subnet is created per availability zone so processing VMs remain spread across zones. If false, processing nodes stay in the public subnet with public IP addresses. Kurento nodes are unaffected."
}

# ---------------------------------------------------------------------------
# Monitoring / Logging (Azure Monitor - equivalent of AWS CloudWatch)
# ---------------------------------------------------------------------------

variable "tenant_id" {
  type        = string
  default     = "customer"
  description = "Tenant identifier, used to name Log Analytics custom tables (mirrors the AWS log group naming)."
}

variable "infrastructure_purpose" {
  type        = string
  default     = "prod"
  description = "Environment purpose (e.g. prod/staging), used to name Log Analytics custom tables and tag resources."
}

variable "log_retention_in_days" {
  type        = number
  default     = 30
  description = "Retention period (days) for collected logs in the Log Analytics workspace. Mirrors the AWS CloudWatch retention_in_days = 30."
}

variable "log_table_plan" {
  type        = string
  default     = "Auxiliary"
  description = "Log Analytics table plan for the custom kurento/recsvc log tables: Auxiliary (Data Lake, cheapest), Basic or Analytics. Changing it recreates the tables (existing log data is lost)."

  validation {
    condition     = contains(["Auxiliary", "Basic", "Analytics"], var.log_table_plan)
    error_message = "log_table_plan must be one of: Auxiliary, Basic, Analytics."
  }
}

variable "kurento_service_log_file_path" {
  type        = string
  default     = "/var/log/kurento-media-server/*.log"
  description = "Kurento media server log file path/glob collected by the Azure Monitor Agent."
}

variable "coturn_service_log_file_path" {
  type        = string
  default     = "/var/log/turnserver/turnserver.log"
  description = "Coturn (TURN server) log file path collected by the Azure Monitor Agent."
}

variable "recsvc_log_file_path" {
  type        = string
  default     = "/var/log/recsvc/logs.log"
  description = "Recording service log file path collected by the Azure Monitor Agent."
}

variable "archiver_log_file_path" {
  type        = string
  default     = "/var/log/archivesvc/logs.log"
  description = "Archiver service log file path collected by the Azure Monitor Agent."
}

variable "verint_connector_log_file_path" {
  type        = string
  default     = "/var/log/verintconnsvc/logs.log"
  description = "Verint connector service log file path collected by the Azure Monitor Agent."
}

variable "aws_transcribe_log_file_path" {
  type        = string
  default     = "/var/log/awstranscr/logs.log"
  description = "Transcribe service log file path collected by the Azure Monitor Agent."
}

variable "fileshare_quota" {
  type        = number
  default     = 50
  description = "File share storage quota in GB"
}

variable "kurento_image_resource_id" {
  type        = string
  default     = ""
  description = "Shared Gallery Resource ID of the Kurento image to use. If empty, the latest image with the specified version will be used."
}

variable "processing_image_resource_id" {
  type        = string
  default     = ""
  description = "Shared Gallery Resource ID of the Processing image to use. If empty, the latest image with the specified version will be used."
}

# ---------------------------------------------------------------------------
# Private Link (Application Gateway) - equivalent of the AWS VPC endpoint
# service. Consumers (k8s apps) reach the recording services through a private
# endpoint in their own VNet, in any subscription/tenant.
# ---------------------------------------------------------------------------

variable "use_private_link" {
  type        = bool
  default     = false
  description = "If true, adds a private frontend IP with a Private Link configuration and plain HTTP private listeners on the Application Gateway."
}

variable "appgw_public_listeners_enabled" {
  type        = bool
  default     = true
  description = "If false, removes the public listeners and NSG allow rules so the recording services are reachable only through Private Link. The public IP itself stays (required by Application Gateway v2 with Private Link) but exposes nothing."
  validation {
    condition     = var.appgw_public_listeners_enabled || var.use_private_link || var.use_vnet_peering
    error_message = "appgw_public_listeners_enabled can be false only when use_private_link or use_vnet_peering is true (Application Gateway needs at least one listener)."
  }
}

variable "private_link_ip_count" {
  type        = number
  default     = 1
  description = "Number of Private Link IP configurations. Each IP supports ~64k concurrent connections through Private Link (max 8)."
  validation {
    condition     = var.private_link_ip_count >= 1 && var.private_link_ip_count <= 8
    error_message = "private_link_ip_count must be between 1 and 8."
  }
}

variable "private_link_approved_endpoint_ids" {
  type        = list(string)
  default     = []
  description = "Resource IDs of consumer private endpoints whose pending connections to the Application Gateway are approved. Cross-tenant/cross-subscription connections are never auto approved."
}

# ---------------------------------------------------------------------------
# VNet peering with the controlling k8s VNet - equivalent of the AWS VPC
# peering (07-VPC-Peering.tf). k8s apps reach the recording services on the
# Application Gateway private frontend and mount the NFS storage through it.
# ---------------------------------------------------------------------------

variable "vnet_cidr_block" {
  type        = string
  default     = "10.0.0.0/16"
  description = "Recording VNet address space (equivalent of AWS vpc_cidr_block). Must not overlap the controlling k8s VNet or any other recording VNet peered with it."
}

variable "use_vnet_peering" {
  type        = bool
  default     = false
  description = "If true, peers the recording VNet with the controlling k8s VNet and exposes the recording services on the Application Gateway private frontend (plain HTTP)."
  validation {
    condition     = !(var.use_vnet_peering && var.use_private_link)
    error_message = "use_vnet_peering and use_private_link are mutually exclusive."
  }
}

variable "controlling_vnet_id" {
  type        = string
  default     = ""
  description = "Resource ID of the controlling k8s (AKS) VNet (equivalent of AWS csi_vpc_id + csi_account + region)."
  validation {
    condition     = !var.use_vnet_peering || length(var.controlling_vnet_id) > 0
    error_message = "controlling_vnet_id is required when use_vnet_peering is true."
  }
}

variable "controlling_vnet_cidr_block" {
  type        = string
  default     = ""
  description = "Address space of the controlling k8s VNet (equivalent of AWS controlling_vpc_cidr_block), allowed to the recording service ports."
  validation {
    condition     = !var.use_vnet_peering || can(cidrhost(var.controlling_vnet_cidr_block, 0))
    error_message = "controlling_vnet_cidr_block must be a valid CIDR when use_vnet_peering is true."
  }
}

variable "controlling_tenant_id" {
  type        = string
  default     = null
  description = "Microsoft Entra tenant of the controlling VNet when it differs from the recording tenant. Added to the provider auxiliary tenants (requires a service principal present in both tenants)."
}

variable "use_nfs_storage" {
  type        = bool
  default     = false
  description = "If true, recordings are stored on a Premium Azure Files NFS 4.1 share (equivalent of AWS EFS) mounted by the VMs and, over VNet peering, by the k8s apps. Changing it on an existing deployment replaces the storage account (migrate the data first)."
}

variable "emergency_email" {
  type        = string
  default     = ""
  description = "Email address to send emergency notifications to (App Gateway backend healthy <-> unhealthy transitions). Empty disables the notifications."
}

variable "webm_retention_days" {
  type        = number
  default     = 7
  description = "Delete *.webm files older than this many days from the recordings file share (daily temporary VM, see fileshare-cleanup.tf). 0 disables the cleanup."

  validation {
    condition     = var.webm_retention_days >= 0 && floor(var.webm_retention_days) == var.webm_retention_days
    error_message = "webm_retention_days must be a whole number >= 0 (0 disables the cleanup)."
  }
}

variable "webm_cleanup_hour_utc" {
  type        = number
  default     = 3
  description = "Hour of the day (UTC, 0-23) when the daily *.webm cleanup runs."

  validation {
    condition     = var.webm_cleanup_hour_utc >= 0 && var.webm_cleanup_hour_utc <= 23 && floor(var.webm_cleanup_hour_utc) == var.webm_cleanup_hour_utc
    error_message = "webm_cleanup_hour_utc must be a whole number between 0 and 23."
  }
}

variable "webm_cleanup_vm_size" {
  type        = string
  default     = ""
  description = "VM size of the temporary *.webm cleanup VM. Empty uses processing_vm_size."
}

variable "webm_cleanup_timeout_minutes" {
  type        = number
  default     = 120
  description = "How long the cleanup runbook waits for the temporary VM to finish before it deletes the VM and fails the job. Must stay below the 3 hour Azure Automation fair-share limit."

  validation {
    condition     = var.webm_cleanup_timeout_minutes >= 10 && var.webm_cleanup_timeout_minutes <= 170
    error_message = "webm_cleanup_timeout_minutes must be between 10 and 170."
  }
}
