# Recording Infrastructure Deployment — Azure

## Basic info

This directory deploys the recording infrastructure on **Microsoft Azure**, mirroring the AWS deployment (see the [repo root README](../README.md)) using equivalent Azure services:

| AWS building block                 | Azure equivalent                                            |
| ----------------------------------- | ------------------------------------------------------------ |
| Application Load Balancer (ALB)     | Application Gateway (L7, `Standard_v2`)                      |
| Kurento Worker (EC2)                | `azurerm_linux_virtual_machine` (kurento)                    |
| Processing Worker (EC2)             | `azurerm_linux_virtual_machine` (processing)                 |
| EFS                                 | Azure Files (`azurerm_storage_account` + `azurerm_storage_share`) |
| VPC                                 | Virtual Network (VNet) + Subnets                              |
| NAT Gateway (processing egress)     | Azure NAT Gateway + Standard public IP                        |
| Security Groups                     | Network Security Groups (NSGs)                                |
| CloudWatch Logs / Agent             | Log Analytics Workspace + Azure Monitor Agent (AMA)           |
| AMI                                 | Azure Managed Image (looked up dynamically by tag in a shared image resource group) |

Both the Kurento and Processing VMs are provisioned from pre-baked Azure Managed Images (equivalent of AWS AMIs), stored in a shared image resource group (`image_rg_name`, default `recording-amis`) and selected dynamically by name prefix + `Version` tag.

## Prerequisites

1. **Terraform** installed (`~> 1.x`). [Installation guide](https://learn.hashicorp.com/terraform/getting-started/install.html).
2. **Azure CLI** installed and authenticated against the target subscription:

   ```bash
   az login
   az account set --subscription "<subscription-id-or-name>"
   ```

   The `azurerm` and `azapi` providers use your Azure CLI session for authentication by default.
3. **OpenSSL** installed locally (used only once, to prepare the Application Gateway SSL certificate — see below). It ships by default on macOS/Linux; on Windows it is included with Git Bash, or can be installed separately.
4. Access to the shared image resource group (default `recording-amis`) containing the `kurento-prod-image-*` and `processing-prod-image-*` managed images that this configuration looks up automatically.

## Application Gateway SSL certificate (`appgatewaycert.pfx`)

When `use_ssl_for_app_gateway = true` (the default), the Application Gateway listeners for the `kurento` and `processing` backends terminate TLS using a certificate loaded from a **PFX (PKCS#12)** file named `appgatewaycert.pfx`, expected next to the Terraform files in this directory (see `app-gateway.tf`):

```hcl
dynamic "ssl_certificate" {
  for_each = var.use_ssl_for_app_gateway ? { (local.appgw_cert_name) = true } : {}
  content {
    name     = ssl_certificate.key
    data     = filebase64("${path.module}/appgatewaycert.pfx")
    password = var.app_gateway_cert_password
  }
}
```

Azure Application Gateway requires the certificate in `.pfx` format, whereas certificates issued/exported from AWS (e.g. AWS Certificate Manager exports, or any CA-issued cert bundle) are typically provided as separate PEM files:

* `private_key.txt` — the private key
* `certificate.txt` — the leaf/end-entity certificate
* `certificate_chain.txt` — the intermediate/root CA chain

### Converting the AWS-exported PEM files to a PFX file

Run the following `openssl` command to bundle those three files into the `.pfx` file that Terraform expects:

```bash
openssl pkcs12 -export -out appgatewaycert.pfx -inkey private_key.txt -in certificate.txt -certfile certificate_chain.txt
```

* `-out appgatewaycert.pfx` — the resulting PFX file.
* `-inkey private_key.txt` — the private key that matches the certificate.
* `-in certificate.txt` — the certificate itself.
* `-certfile certificate_chain.txt` — the CA chain, bundled alongside the certificate so Application Gateway can present a complete chain to clients.

When prompted, set an **export password** — this is the password you must put in the `app_gateway_cert_password` Terraform variable (default is the placeholder `1234`; **change this for any real deployment**, ideally passing it via `TF_VAR_app_gateway_cert_password` or a `.tfvars` file that is not committed to git).


> If you don't need HTTPS on the Application Gateway listeners, set `use_ssl_for_app_gateway = false` and the `.pfx` file / password are not required.

## Configuration

Key variables (see `variable.tf` for the full list and defaults):

| Variable | Purpose |
| --- | --- |
| `resource_prefix` | Prefix applied to all created resource names. |
| `location` | Azure region to deploy into (default `germanywestcentral`). |
| `image_rg_name` | Resource group containing the shared Kurento/Processing managed images. |
| `image_tag_version` | `Version` tag used to select the images (also tagged on the created VMs). |
| `kurento_image_resource_id` | Shared Gallery Resource ID of the Kurento image to use. If empty, the latest image with the specified version will be used. |
| `processing_image_resource_id` | Shared Gallery Resource ID of the Processing image to use. If empty, the latest image with the specified version will be used. |
| `kurento_vm_size` | VM SKU for the Kurento instances. |
| `processing_vm_size` | VM SKU for the Processing instances. |
| `kurento_node_count` | Scaling unit for Kurento instances (default `1`). In regions with 2 availability zones, total instances = `kurento_node_count * 2` (odd instance numbers in zone A, even in zone B); otherwise total instances = `kurento_node_count`. |
| `processing_node_count` | Scaling unit for Processing instances (default `1`). In regions with 2 availability zones, total instances = `processing_node_count * 2` (odd instance numbers in zone A, even in zone B); otherwise total instances = `processing_node_count`. |
| `use_ssl_for_app_gateway` | Enables HTTPS listeners on the Application Gateway using `appgatewaycert.pfx`. |
| `app_gateway_cert_password` | Password protecting `appgatewaycert.pfx`. |
| `appgw_allowed_cidrs` | List of source CIDR blocks allowed inbound to the Application Gateway listener ports (kurento, processing, and any enabled add-on services). Defaults to `["0.0.0.0/0"]` (open to the internet) — restrict this to known `/32` client IPs or specific subnet ranges for any real deployment to reduce exposure. |
| `ssh_allowed_cidrs` | List of source IP addresses/CIDR blocks allowed to SSH (TCP/22) into the Kurento and Processing VMs. Defaults to `["*"]` (open to anyone); set to an empty list `[]` to disable SSH access entirely. |
| `use_nat_gw` | If `true`, processing nodes are placed in **private subnets with private IPs only**; outbound internet goes through Azure NAT Gateway(s). In regions with multiple availability zones, one private subnet + zonal NAT Gateway is created per zone and processing VMs stay spread across those zones (same odd/even zone placement as without NAT). If `false` (default), processing nodes stay in the public subnet with public IPs. Kurento nodes always remain in the public subnet with public IPs. |
| `use_archiver_service` / `use_verint_connector_service` / `use_aws_transcribe_service` | Optional processing add-on services. |
| `genesys_webdav_server_url` / `genesys_username` / `genesys_password` | Genesys WebDAV integration settings. |
| `reporter_host` / `reporter_path` | RecAPI endpoint used by the processing service. |
| `tenant_id` / `infrastructure_purpose` | Naming for Log Analytics custom tables (mirrors AWS CloudWatch log group naming). |
| `log_retention_in_days` | Log Analytics retention period. |
| `log_table_plan` | Plan for the custom log tables: `Auxiliary` (default, Data Lake tier, cheapest), `Basic` or `Analytics`. Changing it recreates the tables. |
| `emergency_email` | Email for Application Gateway backend health alerts (unhealthy → "Fired", recovered → "Resolved"). Empty (default) disables them. |
| `use_private_link` | Adds a private frontend IP, a Private Link configuration and plain HTTP private listeners on the Application Gateway (see [Private Link](#private-link-alternative-to-vnet-peering)). |
| `appgw_public_listeners_enabled` | Set to `false` to remove the public listeners and NSG allow rules (private-only access). Requires `use_vnet_peering` or `use_private_link`. |
| `vnet_cidr_block` | Recording VNet address space (default `10.0.0.0/16`). Must be unique per recording, like the AWS `vpc_cidr_block`. |
| `use_vnet_peering` / `controlling_vnet_id` / `controlling_vnet_cidr_block` / `controlling_tenant_id` | VNet peering with the k8s VNet (see [VNet peering](#vnet-peering-private-access-from-k8s-apps-same-as-aws)). |
| `use_nfs_storage` | Premium Azure Files NFS 4.1 share instead of the SMB share (EFS equivalent). Replaces the storage account when changed. |
| `private_link_ip_count` | Number of Private Link IPs (1-8, ~64k concurrent connections each). |
| `private_link_approved_endpoint_ids` | Consumer private endpoint resource IDs to approve. |
| `webm_retention_days` | Delete `*.webm` files older than this many days from the recordings share (default `7`, `0` disables). See [Recording retention](#recording-retention-webm-cleanup). |
| `webm_cleanup_hour_utc` | Hour of day (UTC) when the daily cleanup runs (default `3`). |
| `webm_cleanup_vm_size` | Size of the temporary cleanup VM (default: `processing_vm_size`). |
| `webm_cleanup_timeout_minutes` | Max minutes the runbook waits for the cleanup VM before deleting it and failing the job (default `120`, 10-170). |

Set overrides either via a `*.auto.tfvars` file in this directory or via `TF_VAR_<name>` environment variables (recommended for secrets like `app_gateway_cert_password`, `genesys_password`).

## VNet peering (private access from k8s apps, same as AWS)

Same scheme as the AWS VPC peering (`07-VPC-Peering.tf`) and EFS. One k8s application connects to many recording deployments in any region, subscription or tenant:

| AWS | Azure |
| --- | --- |
| `aws_vpc_peering_connection` (requester) + manual accept + routes | `azurerm_virtual_network_peering` here + the reverse peering created by the k8s side (`recording_vnet_peerings` in k8infrastructure `terraform/azure`). Azure adds the routes |
| `vpc_cidr_block` (unique) / `controlling_vpc_cidr_block` | `vnet_cidr_block` (unique) / `controlling_vnet_cidr_block` |
| internal ALB, `lb_sg` from `controlling_vpc_cidr_block` | Application Gateway private frontend (plain HTTP, same ports), NSG rules `Allow-TCP-<port>-Controlling` |
| EFS + mount targets `x.y.1.100` / `x.y.2.100`, nfs 4.1 | Premium Azure Files NFS 4.1 share (`use_nfs_storage`) + private endpoint with fixed IP `x.y.11.100` (`storage-pe` subnet) |
| k8s mounts the EFS IP | k8s resolves `<account>.file.core.windows.net` to the private endpoint IP through its `privatelink.file.core.windows.net` zone and mounts `azfiles://<account>/<share>` |

- The recording VMs mount the NFS share through the storage service endpoint, so no DNS zone is needed in this VNet.
- `vnet_cidr_block` must not overlap the k8s VNet or any other recording VNet peered with it.
- Peering needs `Microsoft.Network/virtualNetworks/peer/action` on the remote VNet for **both** sides. Grant the k8s deploy service principal that action (plus read) on this VNet, and get the same on the k8s VNet. Cross-tenant, use a service principal that exists in both tenants and set `controlling_tenant_id`; Azure CLI user login can't create cross-tenant peerings.
- The app database stores `http://<appgw_private_frontend_ip>:<port>`.

Flow:

1. Get `controlling_vnet_id`, `controlling_vnet_cidr_block` (and `controlling_tenant_id`) from the k8s owner and agree on a unique `vnet_cidr_block`.
2. Apply with `use_vnet_peering = true` and `use_nfs_storage = true`. Send the outputs `vnet_id`, `vnet_cidr_block`, `appgw_private_frontend_ip`, `appgw_service_ports`, `storage_account_name`, `file_share_name` and `storage_private_endpoint_ip`.
3. The k8s owner adds the recording to `recording_vnet_peerings`. The peering becomes `Connected` and the share is mounted in the apps at `/rec/<name>`.

A complete customer example is in [`examples/customer-vnet-peering.example.tfvars`](examples/customer-vnet-peering.example.tfvars).

## Private Link (alternative to VNet peering)

The Azure equivalent of the AWS VPC endpoint service (`08-PrivateLink.tf`), mutually exclusive with `use_vnet_peering`. The recordings storage is not shared in this mode. The k8s application connects through an **Application Gateway Private Link**: a private endpoint in the application's own VNet (any subscription or tenant, any region) reaches the private frontend of the Application Gateway. The connection is one-way (application -> recording), and VNet address ranges may overlap.

- Private listeners are **plain HTTP** on the same ports as the public ones (kurento `8888`, processing `7002`, optional `7022`/`7005`/`7006`).
- The Application Gateway public IP must stay (Private Link is not supported on private-only gateways). With `appgw_public_listeners_enabled = false` it has no listeners and no NSG allow rules.
- The NSG allows the listener ports only from the `appgw-pl` subnet (`10.0.10.0/24`).
- Private Link has an idle timeout of about 5 minutes. The public frontend already times out after 4 minutes, so clients that work today keep working.
- Kurento media (UDP, Kurento public IPs) is not affected.

Connection flow (the recording owner and the k8s owner may be different tenants):

1. **Recording owner** applies this directory with `use_private_link = true` and sends the outputs `appgw_id`, `appgw_private_link_subresource_name` and `appgw_service_ports`.
2. **k8s owner** adds the recording to `recording_private_links` in the k8infrastructure repo (`terraform/azure`). That creates a private endpoint in the AKS nodes subnet. The k8s owner then sends back the endpoint id (output `recording_private_endpoints.<name>.id`).
3. **Recording owner** adds that ID to `private_link_approved_endpoint_ids` and applies again. Only listed IDs are approved (requires `bash` and the Azure CLI).
4. **k8s owner** stores the urls from `recording_private_endpoints.<name>.urls` (`http://<private-endpoint-ip>:<port>`) in the application database.
5. When migrating an existing deployment, switch it to private-only with `appgw_public_listeners_enabled = false` and `appgw_allowed_cidrs = []`.

A complete customer example is in [`examples/customer-private-link.example.tfvars`](examples/customer-private-link.example.tfvars).

## Step-by-step, first-time deployment

1. Confirm the prerequisites above are satisfied (Terraform, Azure CLI logged in, `appgatewaycert.pfx` present if using SSL).

2. From this (`azure`) directory, initialize Terraform:

   ```bash
   terraform init
   ```

3. Review the deployment plan:

   ```bash
   terraform plan
   ```

4. If the plan looks correct, apply it:

   ```bash
   terraform apply
   ```

5. Once complete, fetch the public entry point:

   ```bash
   terraform output appgw_public_ip
   terraform output appgw_fqdn
   ```

## Outputs

| Output | Description |
| --- | --- |
| `appgw_public_ip` | Public IP of the Application Gateway frontend. |
| `appgw_fqdn` | FQDN of the Application Gateway public IP. |
| `nat_gateway_public_ip` | List of public IPs of the processing NAT Gateway(s) when `use_nat_gw = true` (one per availability zone); otherwise empty. |
| `kurento_public_ips` | Public IP addresses of all kurento VMs. |
| `processing_public_ips` | Public IP addresses of all processing VMs when `use_nat_gw = false`; empty when NAT Gateway is enabled. |
| `log_analytics_workspace_id` / `log_analytics_workspace_name` | Log Analytics workspace collecting instance logs. |
| `kurento_log_table_name` | Custom Log Analytics table with kurento + coturn logs (query via KQL). |
| `processing_log_table_name` | Custom Log Analytics table with recsvc/archiver/verint/transcribe logs (query via KQL). |

## Update procedure

When you need to update an existing deployment:

1. Make sure `terraform.tfstate` (or your configured remote state) is available in this directory.
2. Review and apply changes:

   ```bash
   terraform plan
   terraform apply
   ```

3. To force-replace a specific VM (e.g. to pick up a newer managed image after bumping `image_tag_version`):

   ```bash
   terraform plan -replace=azurerm_linux_virtual_machine.kurento[0]
   terraform apply -replace=azurerm_linux_virtual_machine.kurento[0]
   ```

   Adjust the index (`[0]`, `[1]`, ...) and resource (`kurento` / `processing`) based on `local.kurento_instance_count` / `local.processing_instance_count` (in regions with availability zones, `<role>_node_count * 2`; otherwise `<role>_node_count` instances).

## Recording retention (`*.webm` cleanup)

Azure Files has no lifecycle-management policy, so `fileshare-cleanup.tf` adds an **Azure Automation account** (`aa-fileshare-cleanup`) with a **PowerShell 7.2 runbook** (`Remove-OldWebmRecordings`) that runs once a day at `webm_cleanup_hour_utc`:

1. It creates a **temporary VM** (`<resource_prefix>-webm-cleanup`) from the processing image, in the processing subnet. The VM has **no public IP**, an NSG with no inbound allow rules, and is **not** in any Application Gateway backend pool.
2. The VM's customData (`webm_cleanup_startup.sh.tftpl`) stops the recording services from the image, mounts the recordings share exactly like the processing VMs (SMB or NFS), runs `find <share> -type f -name '*.webm' -mmin +<webm_retention_days * 1440> -delete`, writes `WEBM-CLEANUP-RESULT: OK deleted=<n> ...` (or `FAILED <reason>`) to the serial console and powers off.
3. The runbook waits until the VM is stopped (max `webm_cleanup_timeout_minutes`), reads the result line from the boot-diagnostics serial log into the job output, and **always deletes the VM** (its NIC and OS disk are created with `deleteOption = Delete`). A VM left over from an interrupted run is deleted at the start of the next run.

- **No storage firewall change, no AzCopy:** the VM uses the same subnets as the processing VMs, which are already allowed by the storage firewall. Only `*.webm` files are deleted.
- **Secrets:** the storage key is only in the VM customData, which is kept in the encrypted Automation variable `WebmCleanupCustomData` (not in the runbook text).
- **Permissions** of the Automation managed identity: `Virtual Machine Contributor` on the resource group (the runbook only creates and deletes the VM with that name and tag `role=webm-cleanup`) and `Reader` on the processing image version. The identity running Terraform must be allowed to create that role assignment on the image gallery.
- **Failures:** job logs go to the Log Analytics workspace. When `emergency_email` is set, a failed or suspended job (timeout, mount failure, `find` error, VM not deleted) sends an email.
- **Manual run:** `az automation runbook start -g <resource_prefix>-rg --automation-account-name aa-fileshare-cleanup --name Remove-OldWebmRecordings`.
- Set `webm_retention_days = 0` to remove the cleanup.

## Monitoring

Logs from the Kurento (kurento media server, coturn) and Processing (recsvc, archiver, verint connector, transcribe) services, plus VM syslog, are collected by the **Azure Monitor Agent** and shipped to a **Log Analytics Workspace** via Data Collection Rules — this is the Azure equivalent of the AWS CloudWatch Logs/Agent setup. Query the custom tables (`kurento_<tenant>_<purpose>_CL` and `recsvc_<tenant>_<purpose>_CL`) from the Log Analytics workspace using KQL.

### Health alerts and Kurento auto-recovery

- **Kurento auto-restart** (`monitor-and-recover-unhealthy-instance.tf`): a metric alert on `UnhealthyHostCount`, filtered to the `kurento~kurento-settings` backend, runs an Automation runbook that restarts the unhealthy **Kurento** VMs. The runbook only inspects the `kurento` backend pool, only restarts VMs from the Kurento VM list, and its managed identity has `Virtual Machine Contributor` on the Kurento VMs only — processing VMs are never restarted automatically.
- **Email notifications** (`alerts-email.tf`, when `emergency_email` is set): a metric alert on `UnhealthyHostCount` split per `BackendSettingsPool` (kurento, processing, archiver, verint, transcribe) emails a "Fired" notification when a backend gets an unhealthy host and a "Resolved" notification when it is healthy again. The metric is per backend pool, so the email names the backend, not the individual VM.
