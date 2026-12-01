# ---------------------------------------------------------------------------
# Approval of consumer private endpoints (k8s apps in other subscriptions or
# tenants). Such connections are never auto approved, so only the endpoint IDs
# listed in private_link_approved_endpoint_ids are approved here.
# ---------------------------------------------------------------------------

resource "terraform_data" "approve_private_endpoint" {
  for_each         = var.use_private_link ? toset(var.private_link_approved_endpoint_ids) : toset([])
  triggers_replace = [azurerm_application_gateway.recording.id, each.value]
  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      APPGW_ID = azurerm_application_gateway.recording.id
      PE_ID    = each.value
    }
    command = <<-EOT
      pe_id=$(echo "$PE_ID" | tr '[:upper:]' '[:lower:]')
      for i in $(seq 1 20); do
        while read -r conn_id endpoint_id status; do
          [ "$(echo "$endpoint_id" | tr '[:upper:]' '[:lower:]')" = "$pe_id" ] || continue
          case "$status" in
            Approved) echo "private endpoint connection approved: $PE_ID"; exit 0 ;;
            Rejected) echo "private endpoint connection was rejected: $PE_ID"; exit 1 ;;
            Pending)  az network private-endpoint-connection approve --id "$conn_id" --description "approved by recording terraform" -o none ;;
          esac
        done < <(az network private-endpoint-connection list --id "$APPGW_ID" --query "[].[id, properties.privateEndpoint.id, properties.privateLinkServiceConnectionState.status]" -o tsv | tr -d '\r')
        echo "waiting for private endpoint connection from $PE_ID ..."; sleep 15
      done
      echo "private endpoint connection from $PE_ID not found or not approved"; exit 1
    EOT
  }
}
