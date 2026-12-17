# -----------------------------------------------------------------------------
# Daily cleanup of old *.webm recordings on the recordings file share.
#
# Azure Files has no lifecycle management policy. Once a day an Azure
# Automation runbook creates a temporary VM from the processing image inside
# the VNet (no public IP, no inbound traffic, not in any App Gateway pool).
# The VM mounts the share exactly like the processing VMs (SMB or NFS), runs
#   find <share> -name '*.webm' -mmin +<retention> -delete
# writes a result line to its serial console and powers off. The runbook reads
# the result from the boot diagnostics serial log and deletes the VM together
# with its NIC and OS disk. The storage firewall is never changed: the VM
# subnets are already allowed in azurerm_storage_account_network_rules.sa_rules.
# -----------------------------------------------------------------------------
locals {
  webm_cleanup_count   = var.webm_retention_days > 0 ? 1 : 0
  webm_cleanup_vm_name = "${var.resource_prefix}-webm-cleanup"
  webm_cleanup_vm_size = var.webm_cleanup_vm_size != "" ? var.webm_cleanup_vm_size : var.processing_vm_size

  # Same subnets as the processing VMs: Storage service endpoint + allowed by the storage firewall
  webm_cleanup_subnet_id = var.use_nat_gw ? azurerm_subnet.processing_private[0].id : azurerm_subnet.subnet.id

  # Same image as the processing VMs
  webm_cleanup_image_id = var.processing_image_resource_id != "" ? var.processing_image_resource_id : data.azurerm_shared_image_version.processing_version[0].id

  # first run: tomorrow (schedule start_time must be in the future); ignored after creation
  webm_cleanup_start_date = formatdate("YYYY-MM-DD", timeadd(timestamp(), "24h"))
}

data "azurerm_client_config" "current" {}

# Recreates the schedule when the run hour changes (start_time is ignore_changes).
resource "terraform_data" "webm_cleanup_hour" {
  count = local.webm_cleanup_count
  input = var.webm_cleanup_hour_utc
}

# -----------------------------------------------------------------------------
# 1. Automation Account & Managed Identity
# -----------------------------------------------------------------------------
resource "azurerm_automation_account" "fileshare_cleanup" {
  count               = local.webm_cleanup_count
  name                = "aa-fileshare-cleanup"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  sku_name            = "Basic"

  identity {
    type = "SystemAssigned"
  }
}

# -----------------------------------------------------------------------------
# 2. RBAC
# -----------------------------------------------------------------------------
# Create/delete the temporary VM, its NIC and OS disk; join the subnet and NSG.
# The runbook only touches the VM named local.webm_cleanup_vm_name tagged role=webm-cleanup.
resource "azurerm_role_assignment" "fileshare_cleanup_vm" {
  count                = local.webm_cleanup_count
  scope                = azurerm_resource_group.rg.id
  role_definition_name = "Virtual Machine Contributor"
  principal_id         = azurerm_automation_account.fileshare_cleanup[0].identity[0].principal_id
}

# Read the processing image version (image gallery in another resource group).
# Not possible / not needed for direct shared or community gallery images.
resource "azurerm_role_assignment" "fileshare_cleanup_image" {
  count                = local.webm_cleanup_count == 1 && startswith(lower(local.webm_cleanup_image_id), "/subscriptions/") ? 1 : 0
  scope                = local.webm_cleanup_image_id
  role_definition_name = "Reader"
  principal_id         = azurerm_automation_account.fileshare_cleanup[0].identity[0].principal_id
}

# -----------------------------------------------------------------------------
# 3. Network: no inbound allow rules (default deny), no public IP
# -----------------------------------------------------------------------------
resource "azurerm_network_security_group" "webm_cleanup" {
  count               = local.webm_cleanup_count
  name                = "${var.resource_prefix}-webm-cleanup-nsg"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

# -----------------------------------------------------------------------------
# 4. VM bootstrap script (customData). Holds the storage key, so it is kept in
#    an encrypted Automation variable and never appears in the runbook text.
# -----------------------------------------------------------------------------
resource "azurerm_automation_variable_string" "webm_cleanup_custom_data" {
  count                   = local.webm_cleanup_count
  name                    = "WebmCleanupCustomData"
  resource_group_name     = azurerm_resource_group.rg.name
  automation_account_name = azurerm_automation_account.fileshare_cleanup[0].name
  description             = "base64 customData of the temporary *.webm cleanup VM"
  encrypted               = true

  # CRs stripped: the template may be checked out with CRLF line endings
  value = base64encode(replace(templatefile("${path.module}/webm_cleanup_startup.sh.tftpl", {
    storage_account_name = azurerm_storage_account.sa.name
    storage_account_key  = azurerm_storage_account.sa.primary_access_key
    file_share_name      = azurerm_storage_share.fs.name
    storage_protocol     = var.use_nfs_storage ? "nfs" : "smb"
    retention_days       = var.webm_retention_days
  }), "\r", ""))
}

# -----------------------------------------------------------------------------
# 5. Runbook (PowerShell 7.2, ARM REST calls - independent of the sandbox Az.Compute version)
# -----------------------------------------------------------------------------
resource "azurerm_automation_runbook" "webm_cleanup" {
  count                   = local.webm_cleanup_count
  name                    = "Remove-OldWebmRecordings"
  location                = azurerm_resource_group.rg.location
  resource_group_name     = azurerm_resource_group.rg.name
  automation_account_name = azurerm_automation_account.fileshare_cleanup[0].name
  log_verbose             = false
  log_progress            = false
  description             = "Creates a temporary VM from the processing image that deletes *.webm files older than ${var.webm_retention_days} days from the recordings share, then deletes the VM."
  runbook_type            = "PowerShell72"

  content = <<-EOT
<#
.SYNOPSIS
Deletes old *.webm recordings from the recordings file share with a temporary VM.

.DESCRIPTION
1. Deletes a leftover cleanup VM from an interrupted run.
2. Creates the cleanup VM (processing image, no public IP, NIC and OS disk are
   deleted together with the VM). Its customData mounts the share, deletes
   *.webm files older than the retention, writes "WEBM-CLEANUP-RESULT: ..." to
   the serial console and powers the VM off.
3. Waits until the VM is stopped, reads the result from the serial log.
4. Always deletes the VM. Fails the job when the cleanup did not report OK.
#>
$ErrorActionPreference = 'Stop'

# Injected by Terraform
$subscriptionId     = '${data.azurerm_client_config.current.subscription_id}'
$resourceGroup      = '${azurerm_resource_group.rg.name}'
$location           = '${azurerm_resource_group.rg.location}'
$vmName             = '${local.webm_cleanup_vm_name}'
$vmSize             = '${local.webm_cleanup_vm_size}'
$imageId            = '${local.webm_cleanup_image_id}'
$subnetId           = '${local.webm_cleanup_subnet_id}'
$nsgId              = '${azurerm_network_security_group.webm_cleanup[0].id}'
$sshPublicKey       = '${trimspace(tls_private_key.throwaway.public_key_openssh)}'
$customDataVariable = '${azurerm_automation_variable_string.webm_cleanup_custom_data[0].name}'
$timeoutMinutes     = ${var.webm_cleanup_timeout_minutes}

$apiVersion = '2024-07-01'
$vmPath     = "/subscriptions/$subscriptionId/resourceGroups/$resourceGroup/providers/Microsoft.Compute/virtualMachines/$vmName"

function Invoke-Arm {
    param([string]$Method, [string]$Path, [string]$Payload)
    $resp = $null
    for ($i = 1; $i -le 6; $i++) {
        $req = @{ Method = $Method; Path = $Path }
        if ($Payload) { $req.Payload = $Payload }
        $resp = Invoke-AzRestMethod @req
        if ($resp.StatusCode -ne 429 -and $resp.StatusCode -lt 500) { return $resp }
        Write-Warning "$Method $Path returned HTTP $($resp.StatusCode) (attempt $i), retrying..."
        Start-Sleep -Seconds (10 * $i)
    }
    return $resp
}

function Assert-Success($Response, [string]$What) {
    if ($Response.StatusCode -lt 200 -or $Response.StatusCode -ge 300) {
        throw "$What failed: HTTP $($Response.StatusCode) $($Response.Content)"
    }
}

function Get-CleanupVm {
    $r = Invoke-Arm -Method GET -Path "$($vmPath)?api-version=$apiVersion"
    if ($r.StatusCode -eq 404) { return $null }
    Assert-Success $r "Reading VM $vmName"
    return ($r.Content | ConvertFrom-Json)
}

function Remove-CleanupVm {
    $vm = Get-CleanupVm
    if (-not $vm) { return }
    if ($vm.tags.role -ne 'webm-cleanup') {
        throw "VM $vmName exists but is not tagged role=webm-cleanup - refusing to delete it."
    }
    Write-Output "Deleting VM $vmName (its NIC and OS disk are deleted with it)..."
    $r = Invoke-Arm -Method DELETE -Path "$($vmPath)?api-version=$apiVersion"
    if ($r.StatusCode -ne 404) { Assert-Success $r "Deleting VM $vmName" }
    $deadline = (Get-Date).AddMinutes(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 15
        if (-not (Get-CleanupVm)) {
            Write-Output "VM $vmName deleted."
            return
        }
    }
    throw "VM $vmName was not deleted within 20 minutes - delete it manually."
}

function Get-CleanupResult {
    # The serial log can lag a little behind the power off
    for ($i = 1; $i -le 6; $i++) {
        $r = Invoke-Arm -Method POST -Path "$($vmPath)/retrieveBootDiagnosticsData?api-version=$apiVersion&sasUriExpirationTimeInMinutes=30"
        if ($r.StatusCode -eq 200) {
            $uri = ($r.Content | ConvertFrom-Json).serialConsoleLogBlobUri
            if ($uri) {
                try {
                    $log = (Invoke-WebRequest -Uri $uri -UseBasicParsing).Content
                    if ($log -is [byte[]]) { $log = [System.Text.Encoding]::UTF8.GetString($log) }
                    $found = [regex]::Matches($log, 'WEBM-CLEANUP-RESULT: ([^\r\n]*)')
                    if ($found.Count -gt 0) { return $found[$found.Count - 1].Groups[1].Value.Trim() }
                } catch {
                    Write-Warning "Could not download the serial log: $($_.Exception.Message)"
                }
            }
        } else {
            Write-Warning "retrieveBootDiagnosticsData returned HTTP $($r.StatusCode)."
        }
        Start-Sleep -Seconds 20
    }
    return $null
}

# 1. Authenticate
Disable-AzContextAutosave -Scope Process | Out-Null
Connect-AzAccount -Identity | Out-Null
Set-AzContext -Subscription $subscriptionId | Out-Null
Write-Output "Authenticated with the managed identity."

# 2. Leftover from an interrupted run
Remove-CleanupVm

# 3. Create the cleanup VM
if ($imageId -like '/SharedGalleries/*') {
    $imageReference = @{ sharedGalleryImageId = $imageId }
} elseif ($imageId -like '/CommunityGalleries/*') {
    $imageReference = @{ communityGalleryImageId = $imageId }
} else {
    $imageReference = @{ id = $imageId }
}

$body = @{
    location   = $location
    tags       = @{ role = 'webm-cleanup' }
    properties = @{
        hardwareProfile = @{ vmSize = $vmSize }
        storageProfile  = @{
            imageReference     = $imageReference
            diskControllerType = 'NVMe'
            osDisk             = @{
                createOption = 'FromImage'
                caching      = 'ReadWrite'
                deleteOption = 'Delete'
                managedDisk  = @{ storageAccountType = 'StandardSSD_LRS' }
            }
        }
        osProfile = @{
            computerName       = $vmName
            adminUsername      = 'ubuntu'
            customData         = (Get-AutomationVariable -Name $customDataVariable)
            linuxConfiguration = @{
                disablePasswordAuthentication = $true
                ssh = @{ publicKeys = @(@{ path = '/home/ubuntu/.ssh/authorized_keys'; keyData = $sshPublicKey }) }
            }
        }
        networkProfile = @{
            networkApiVersion              = '2020-11-01'
            networkInterfaceConfigurations = @(@{
                name       = "$vmName-nic-$((Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss'))"
                properties = @{
                    primary              = $true
                    deleteOption         = 'Delete'
                    networkSecurityGroup = @{ id = $nsgId }
                    ipConfigurations     = @(@{
                        name       = 'ipconfig1'
                        properties = @{ primary = $true; subnet = @{ id = $subnetId } }
                    })
                }
            })
        }
        diagnosticsProfile = @{ bootDiagnostics = @{ enabled = $true } }
    }
}

$stopped     = $false
$result      = $null
$deleteError = $null
try {
    Write-Output "Creating VM $vmName ($vmSize) from $imageId..."
    $r = Invoke-Arm -Method PUT -Path "$($vmPath)?api-version=$apiVersion" -Payload ($body | ConvertTo-Json -Depth 20)
    Assert-Success $r "Creating VM $vmName"

    # 4. Wait until the cleanup script has powered the VM off
    $deadline = (Get-Date).AddMinutes($timeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 30
        $r = Invoke-Arm -Method GET -Path "$($vmPath)/instanceView?api-version=$apiVersion"
        if ($r.StatusCode -ne 200) {
            Write-Warning "instanceView returned HTTP $($r.StatusCode)."
            continue
        }
        $codes = @(($r.Content | ConvertFrom-Json).statuses.code)
        $power = $codes | Where-Object { $_ -like 'PowerState/*' } | Select-Object -First 1
        $prov  = $codes | Where-Object { $_ -like 'ProvisioningState/*' } | Select-Object -First 1
        if ($power -eq 'PowerState/stopped' -and $prov -notlike 'ProvisioningState/creating*' -and $prov -notlike 'ProvisioningState/updating*') {
            $stopped = $true
            break
        }
        if ($prov -like 'ProvisioningState/failed*' -and $power -ne 'PowerState/running' -and $power -ne 'PowerState/starting') {
            Write-Warning "VM provisioning failed: $prov ($power)."
            break
        }
    }

    # 5. Result from the serial console log
    $result = Get-CleanupResult
    if ($result) { Write-Output "Cleanup VM reported: $result" }
} finally {
    # 6. Always delete the VM (NIC and OS disk go with it)
    try {
        Remove-CleanupVm
    } catch {
        $deleteError = $_.Exception.Message
    }
}

if ($deleteError) { throw "Could not delete the cleanup VM: $deleteError" }
if (-not $result -and -not $stopped) { throw "The cleanup VM did not finish within $timeoutMinutes minutes." }
if (-not $result) { throw "The cleanup VM stopped without reporting a result (check its boot diagnostics / provisioning)." }
if ($result -notlike 'OK*') { throw "The cleanup failed: $result" }
Write-Output "Cleanup finished."
EOT
}

# -----------------------------------------------------------------------------
# 6. Daily schedule
# -----------------------------------------------------------------------------
resource "azurerm_automation_schedule" "webm_cleanup_daily" {
  count                   = local.webm_cleanup_count
  name                    = "webm-cleanup-daily"
  resource_group_name     = azurerm_resource_group.rg.name
  automation_account_name = azurerm_automation_account.fileshare_cleanup[0].name
  frequency               = "Day"
  interval                = 1
  timezone                = "Etc/UTC"
  start_time              = "${local.webm_cleanup_start_date}T${format("%02d", var.webm_cleanup_hour_utc)}:00:00Z"
  description             = "Deletes *.webm files older than ${var.webm_retention_days} days from the recordings share (temporary VM)."

  lifecycle {
    ignore_changes       = [start_time]
    replace_triggered_by = [terraform_data.webm_cleanup_hour]
  }
}

resource "azurerm_automation_job_schedule" "webm_cleanup_daily" {
  count                   = local.webm_cleanup_count
  resource_group_name     = azurerm_resource_group.rg.name
  automation_account_name = azurerm_automation_account.fileshare_cleanup[0].name
  schedule_name           = azurerm_automation_schedule.webm_cleanup_daily[0].name
  runbook_name            = azurerm_automation_runbook.webm_cleanup[0].name

  lifecycle {
    replace_triggered_by = [azurerm_automation_schedule.webm_cleanup_daily]
  }

  depends_on = [
    azurerm_role_assignment.fileshare_cleanup_vm,
    azurerm_role_assignment.fileshare_cleanup_image,
    azurerm_automation_variable_string.webm_cleanup_custom_data,
  ]
}

# -----------------------------------------------------------------------------
# 7. Job logs to Log Analytics + email on failed jobs
# -----------------------------------------------------------------------------
resource "azurerm_monitor_diagnostic_setting" "fileshare_cleanup" {
  count                      = local.webm_cleanup_count
  name                       = "fileshare-cleanup-to-law"
  target_resource_id         = azurerm_automation_account.fileshare_cleanup[0].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.law.id

  enabled_log {
    category = "JobLogs"
  }

  enabled_log {
    category = "JobStreams"
  }
}

resource "azurerm_monitor_metric_alert" "fileshare_cleanup_failed" {
  count               = local.webm_cleanup_count == 1 && local.emergency_email_enabled ? 1 : 0
  name                = "${var.resource_prefix}-alert-webm-cleanup-failed"
  resource_group_name = azurerm_resource_group.rg.name
  scopes              = [azurerm_automation_account.fileshare_cleanup[0].id]
  description         = "CSI-${var.infrastructure_purpose}-${var.tenant_id}: the *.webm file share cleanup runbook failed. Check the job output and that the VM ${local.webm_cleanup_vm_name} was deleted."
  severity            = 2
  frequency           = "PT15M"
  window_size         = "PT1H"
  auto_mitigate       = false

  criteria {
    metric_namespace = "Microsoft.Automation/automationAccounts"
    metric_name      = "TotalJob"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 0

    dimension {
      name     = "Status"
      operator = "Include"
      values   = ["Failed", "Suspended"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.emergency_email[0].id
  }
}
