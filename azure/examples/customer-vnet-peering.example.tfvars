# =============================================================================
# Recording infrastructure on Azure - customer example (VNet peering edition,
# same scheme as AWS: VPC peering + EFS mounted over NFS)
#
# The recording VNet is peered with the VideoEngager k8s (AKS) VNet. The k8s
# app calls the recording services on the Application Gateway private frontend
# (plain HTTP) and mounts the recordings NFS share (Premium Azure Files, the
# EFS equivalent) through its private endpoint. Nothing is exposed on the
# Internet except Kurento media.
#
# Prerequisites
#   - vnet_cidr_block must not overlap the k8s VNet or any other recording VNet
#     peered with it (agree it with VideoEngager, like the AWS vpc_cidr_block)
#   - VNet peering needs permission on BOTH VNets: grant the VideoEngager
#     deploy service principal Microsoft.Network/virtualNetworks/peer/action
#     (+ read) on your recording VNet; VideoEngager grants yours the same on
#     the k8s VNet. Cross-tenant: run Terraform with a service principal that
#     exists in both tenants (ARM_CLIENT_ID/ARM_CLIENT_SECRET) and set
#     controlling_tenant_id (Azure CLI user login can't do cross-tenant peering)
#
# Run (from the azure/ directory):
#   cp examples/customer-vnet-peering.example.tfvars var_files/<customer>.tfvars
#   terraform init
#   terraform apply -var-file=var_files/<customer>.tfvars
#
# Exchange with VideoEngager
#   You RECEIVE before apply       -> put into this file
#     k8s VNet ID + CIDR + tenant   -> controlling_vnet_id, controlling_vnet_cidr_block, controlling_tenant_id
#     reporter_host                 -> reporter_host
#     image IDs + version           -> *_image_resource_id, image_tag_version
#     support SSH source IPs        -> ssh_allowed_cidrs
#   You SEND after apply           -> from `terraform output`
#     vnet_id, vnet_cidr_block, appgw_private_frontend_ip, appgw_service_ports,
#     storage_account_name, file_share_name, storage_private_endpoint_ip,
#     plus your tenant ID and deploy service principal ID
#   The peering is "Connected" once VideoEngager also creates its side.
# =============================================================================

# --- General -----------------------------------------------------------------
location               = "<azure-region>" # e.g. westeurope, uaenorth
resource_prefix        = "recording-<customer>"
tenant_id              = "<customer>" # label for logs/tables, NOT the Azure tenant GUID
infrastructure_purpose = "prod"
log_retention_in_days  = 30
emergency_email        = "<ops@customer.example>" # App GW backend unhealthy/recovered alerts; "" disables

# --- Network (unique per recording, like AWS vpc_cidr_block) -----------------
vnet_cidr_block = "10.<n>.0.0/16"

# --- VNet peering with the k8s VNet (provided by VideoEngager) ----------------
use_vnet_peering            = true
controlling_vnet_id         = "/subscriptions/<videoengager-subscription-id>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<aks-vnet>"
controlling_vnet_cidr_block = "<aks-vnet-cidr>"
controlling_tenant_id       = "<videoengager-tenant-id>" # omit when it is your own tenant

# --- Recording service endpoint: private only -----------------------------------
appgw_public_listeners_enabled = false # no public listeners
appgw_allowed_cidrs            = []    # nothing allowed from the Internet
use_ssl_for_app_gateway        = false # private path is plain HTTP, no appgatewaycert.pfx needed

# --- Storage: NFS 4.1 share (EFS equivalent) ----------------------------------
use_nfs_storage = true
fileshare_quota = 200 # GB, premium shares are min 100

# --- Compute -------------------------------------------------------------------
vm_availability_zones = ["1", "2"] # [] or one zone for regions without zones
kurento_node_count    = 1          # per zone
processing_node_count = 1          # per zone
kurento_vm_size       = "Standard_D2als_v7"
processing_vm_size    = "Standard_B2ats_v2"
use_nat_gw            = true # processing VMs without public IPs

# --- Images (provided by VideoEngager) ----------------------------------------
image_tag_version            = "8.7.5"
kurento_image_resource_id    = "<provided by VideoEngager>"
processing_image_resource_id = "<provided by VideoEngager>"

# --- Application callback (provided by VideoEngager) --------------------------
reporter_host = "https://<app-domain>"

# --- Optional services -----------------------------------------------------------
use_archiver_service         = false # port 7022
use_verint_connector_service = false # port 7005
use_aws_transcribe_service   = false # port 7006

# --- Admin access ------------------------------------------------------------------
ssh_allowed_cidrs = ["<support-ip>/32"] # [] disables SSH
