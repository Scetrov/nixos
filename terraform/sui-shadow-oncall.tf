variable "sui_shadow_discord_webhook" {
  type      = string
  sensitive = true

  validation {
    condition     = can(regex("^https://discord(app)?\\.com/api(/v[0-9]+)?/webhooks/[0-9]+/[A-Za-z0-9_-]+/?$", var.sui_shadow_discord_webhook))
    error_message = "Set the Discord webhook in Ansible Vault before provisioning the Sui shadow route."
  }
}

# Select the engine's single OSS organization without an X-Grafana-URL header.
# Grafana's public address and the engine's private Grafana callback differ.
provider "grafana" {
  alias               = "habiki_oncall"
  oncall_access_token = var.grafana_token
  oncall_url          = "http://127.0.0.1:11808"
}

resource "grafana_oncall_escalation_chain" "sui_shadow" {
  provider = grafana.habiki_oncall
  name     = "Habiki Sui shadow to Scetrov"
}

resource "grafana_oncall_integration" "sui_shadow" {
  provider = grafana.habiki_oncall
  name     = "Habiki Sui shadow"
  # The branded integration auto-provisions Grafana receivers using legacy
  # permissions. Keep receiver management in OpenTofu and use the same payload contract.
  type = "webhook"

  default_route {
    escalation_chain_id = grafana_oncall_escalation_chain.sui_shadow.id
  }

  templates {
    grouping_key   = "{{ payload.groupKey }}"
    resolve_signal = "{{ payload.status == 'resolved' }}"
    web {
      title = "Habiki Sui shadow{% if payload.groupLabels.get('drill') == 'true' %} [DRILL]{% endif %}"
    }
  }
}

# The pinned provider always serializes `preset`, even when empty. OSS 1.16.11
# rejects any preset in writes. Reconcile using the same public API without it.
resource "terraform_data" "sui_shadow_webhooks" {
  triggers_replace = {
    integration = grafana_oncall_integration.sui_shadow.id
    destination = sha256(var.sui_shadow_discord_webhook)
    reconciler  = filesha256("${path.module}/../scripts/reconcile_sui_shadow_oncall.py")
  }

  provisioner "local-exec" {
    interpreter = ["python3"]
    command     = "${path.module}/../scripts/reconcile_sui_shadow_oncall.py"
    quiet       = true
    environment = {
      SUI_ONCALL_INTEGRATION = grafana_oncall_integration.sui_shadow.id
    }
  }

}

data "grafana_oncall_outgoing_webhook" "sui_shadow_firing" {
  provider   = grafana.habiki_oncall
  name       = "Sui shadow firing to Scetrov Discord"
  depends_on = [terraform_data.sui_shadow_webhooks]
}

resource "grafana_oncall_escalation" "sui_shadow" {
  provider            = grafana.habiki_oncall
  escalation_chain_id = grafana_oncall_escalation_chain.sui_shadow.id
  type                = "trigger_webhook"
  position            = 0
  action_to_trigger   = data.grafana_oncall_outgoing_webhook.sui_shadow_firing.id
}

resource "grafana_contact_point" "sui_shadow_oncall" {
  name = "Habiki local OnCall - Sui shadow"

  webhook {
    # Grafana and the engine share Habiki. Do not traverse ingress or expose the token.
    url                     = sensitive("http://127.0.0.1:18080/integrations/${split("/integrations/", grafana_oncall_integration.sui_shadow.link)[1]}")
    http_method             = "POST"
    disable_resolve_message = false
  }

}

resource "grafana_rule_group" "sui_shadow" {
  name             = "Habiki Sui shadow"
  folder_uid       = grafana_folder.operations_services.uid
  interval_seconds = 60

  rule {
    name           = "SuiShadowValidationFailed"
    uid            = "habiki-sui-shadow-validation-failed"
    condition      = "B"
    for            = "1m"
    no_data_state  = "OK"
    exec_err_state = "KeepLast"

    labels = { service = "sui-maintenance-shadow" }
    annotations = {
      summary = "Habiki's testnet shadow validator reported a blocked or transient result."
    }

    data {
      ref_id         = "A"
      datasource_uid = "mimir"
      relative_time_range {
        from = 300
        to   = 0
      }
      model = jsonencode({
        refId         = "A"
        instant       = true
        range         = false
        intervalMs    = 1000
        maxDataPoints = 43200
        # Preserve a healthy 0 for the same label set, so recovery is explicit.
        # The drill adds a single distinct series via the existing shadow scrape.
        expr = <<-PROMQL
          (
            max by (drill) ({__name__=~"sui_shadow_canary_(lane_info|prerelease_info)",lane="testnet",outcome=~"blocked|transient"})
            or
            (0 * max by (drill) ({__name__=~"sui_shadow_canary_(lane_info|prerelease_info)",lane="testnet"}))
          )
          unless on (drill)
          (max by (drill) (sui_shadow_canary_drill_valid_until_seconds{drill="true"}) <= time())
        PROMQL
      })
    }

    data {
      ref_id         = "B"
      datasource_uid = "__expr__"
      relative_time_range {
        from = 0
        to   = 0
      }
      model = jsonencode({
        refId      = "B"
        type       = "math"
        expression = "$A > 0"
      })
    }

    notification_settings {
      contact_point  = grafana_contact_point.sui_shadow_oncall.name
      group_by       = ["alertname", "grafana_folder", "drill"]
      group_wait     = "10s"
      group_interval = "30s"
    }
  }

  depends_on = [grafana_oncall_escalation.sui_shadow]
}
