# =============================================================================
# Recording infrastructure on Azure - customer example (Private Link edition,
# alternative to VNet peering: examples/customer-vnet-peering.example.tfvars)
#
# The recording services are reachable ONLY through Azure Private Link. The
# VideoEngager k8s application (in VideoEngager's own tenant) connects with a
# private endpoint; nothing is exposed on the Internet except Kurento media.
#
# Run (from the azure/ directory):
#   cp examples/customer-private-link.example.tfvars var_files/<customer>.tfvars
#   az login --tenant <your-tenant-id>
#   az account set --subscription <your-subscription-id>
#   terraform init
#   terraform apply -var-file=var_files/<customer>.tfvars
#
# Exchange with VideoEngager
#   You RECEIVE before step 1      -> put into this file
#     reporter_host                 -> reporter_host
#     image IDs + version           -> *_image_resource_id, image_tag_version
#     support SSH source IPs        -> ssh_allowed_cidrs
#   You SEND after step 1          -> from `terraform output`
#     appgw_id, appgw_private_link_subresource_name, appgw_service_ports,
#     plus your Azure tenant ID, subscription ID and region
#   You RECEIVE for step 2         -> private endpoint resource ID
#     add it to private_link_approved_endpoint_ids and apply again; it is
#     approved only if listed here (check that the subscription inside the ID
#     is the one VideoEngager told you)
# =============================================================================

# --- General -----------------------------------------------------------------
location               = "<azure-region>"       # e.g. westeurope, uaenorth
resource_prefix        = "recording-<customer>" # keep short: "<prefix>-appgw" + "recording-pl" <= 70 chars
tenant_id              = "<customer>"           # label for logs/tables, NOT the Azure tenant GUID
infrastructure_purpose = "prod"
log_retention_in_days  = 30
emergency_email        = "<ops@customer.example>" # App GW backend unhealthy/recovered alerts; "" disables

# --- Compute -------------------------------------------------------------------
vm_availability_zones = ["1", "2"] # [] or one zone for regions without zones
kurento_node_count    = 1          # per zone
processing_node_count = 1          # per zone
kurento_vm_size       = "Standard_D2als_v7"
processing_vm_size    = "Standard_B2ats_v2"
use_nat_gw            = true # processing VMs without public IPs
fileshare_quota       = 200  # GB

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

# --- Private Link: private-only recording endpoint ----------------------------
use_private_link               = true
appgw_public_listeners_enabled = false # no public listeners
appgw_allowed_cidrs            = []    # nothing allowed from the Internet
use_ssl_for_app_gateway        = false # private path is plain HTTP, no appgatewaycert.pfx needed
private_link_ip_count          = 1     # 1 IP ~ 64k concurrent connections (max 8)

# Step 1: leave empty. Step 2: add the private endpoint ID from VideoEngager.
private_link_approved_endpoint_ids = [
  # "/subscriptions/<videoengager-subscription-id>/resourceGroups/<rg>/providers/Microsoft.Network/privateEndpoints/pe-recording-<customer>-<environment>",
]
