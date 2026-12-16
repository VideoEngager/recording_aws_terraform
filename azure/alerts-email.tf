# -----------------------------------------------------------------------------
# Emergency email notifications (Azure equivalent of the AWS SNS
# "emergency-issue-topic" subscription). Created only when emergency_email is set.
# -----------------------------------------------------------------------------
locals {
  emergency_email_enabled = trimspace(var.emergency_email) != ""
}

resource "azurerm_monitor_action_group" "emergency_email" {
  count               = local.emergency_email_enabled ? 1 : 0
  name                = "${var.resource_prefix}-ag-emergency-email"
  resource_group_name = azurerm_resource_group.rg.name
  short_name          = "Emergency"

  email_receiver {
    name                    = "emergency-email"
    email_address           = var.emergency_email
    use_common_alert_schema = true
  }
}

# Fires when any App Gateway backend (kurento, processing, archiver, verint,
# transcribe) gets an unhealthy host. The "*" dimension splits the alert per
# "<pool>~<settings>" time series, so each backend fires and resolves on its own.
# auto_mitigate sends a "Resolved" email once the backend is healthy again.
resource "azurerm_monitor_metric_alert" "appgw_unhealthy_notify" {
  count               = local.emergency_email_enabled ? 1 : 0
  name                = "${var.resource_prefix}-alert-appgw-unhealthy-host"
  resource_group_name = azurerm_resource_group.rg.name
  scopes              = [azurerm_application_gateway.recording.id]
  description         = "CSI-${var.infrastructure_purpose}-${var.tenant_id}: an Application Gateway backend (see BackendSettingsPool dimension) has unhealthy hosts."
  severity            = 1
  frequency           = "PT1M"
  window_size         = "PT5M"
  auto_mitigate       = true

  criteria {
    metric_namespace = "Microsoft.Network/applicationGateways"
    metric_name      = "UnhealthyHostCount"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 0

    dimension {
      name     = "BackendSettingsPool"
      operator = "Include"
      values   = ["*"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.emergency_email[0].id
  }
}
