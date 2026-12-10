# Tailnet access is deliberately tied to the reviewed immutable Authentik UUID,
# not to a reusable username. The numeric PK only locates the directory entry.
data "authentik_user" "tailnet_owner" {
  pk = 9

  lifecycle {
    postcondition {
      condition     = self.uuid == "c719e38e-de05-413d-a3fd-5f0c346c4981"
      error_message = "Tailnet owner directory locator no longer matches the reviewed immutable identity."
    }
  }
}

resource "authentik_group" "tailnet_enrollment" {
  name  = "Tailnet Enrolment"
  users = [data.authentik_user.tailnet_owner.id]
}

resource "authentik_group" "tailnet_admin" {
  name  = "Tailnet Administrators"
  users = [data.authentik_user.tailnet_owner.id]
}

resource "authentik_policy_expression" "tailnet_owner" {
  name       = "Tailnet immutable owner"
  expression = "return str(request.user.uuid) == 'c719e38e-de05-413d-a3fd-5f0c346c4981'"
}

resource "random_password" "headscale_client_secret" {
  length  = 40
  special = false
}

resource "authentik_provider_oauth2" "headscale" {
  name               = "Headscale Enrolment"
  client_id          = "headscale"
  client_secret      = random_password.headscale_client_secret.result
  client_type        = "confidential"
  signing_key        = data.authentik_certificate_key_pair.default.id
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  grant_types        = ["authorization_code", "refresh_token"]
  allowed_redirect_uris = [{
    url               = "https://headscale.net.scetrov.live:8443/oidc/callback"
    matching_mode     = "strict"
    redirect_uri_type = "authorization"
  }]
  property_mappings = [
    data.authentik_property_mapping_provider_scope.openid.id,
    data.authentik_property_mapping_provider_scope.profile.id,
    data.authentik_property_mapping_provider_scope.email.id,
  ]
}

resource "authentik_application" "headscale" {
  name               = "Headscale Enrolment"
  slug               = "headscale"
  protocol_provider  = authentik_provider_oauth2.headscale.id
  policy_engine_mode = "all"
}

resource "authentik_policy_binding" "headscale_group" {
  target  = authentik_application.headscale.uuid
  group   = authentik_group.tailnet_enrollment.id
  order   = 0
  enabled = true
}

resource "authentik_policy_binding" "headscale_owner" {
  target  = authentik_application.headscale.uuid
  policy  = authentik_policy_expression.tailnet_owner.id
  order   = 1
  enabled = true
}

resource "random_password" "headplane_client_secret" {
  length  = 40
  special = false
}

resource "authentik_provider_oauth2" "headplane" {
  name               = "Headplane Administration"
  client_id          = "headplane"
  client_secret      = random_password.headplane_client_secret.result
  client_type        = "confidential"
  signing_key        = data.authentik_certificate_key_pair.default.id
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  grant_types        = ["authorization_code", "refresh_token"]
  allowed_redirect_uris = [{
    url               = "https://tailnet.net.scetrov.live/admin/oidc/callback"
    matching_mode     = "strict"
    redirect_uri_type = "authorization"
  }]
  property_mappings = [
    data.authentik_property_mapping_provider_scope.openid.id,
    data.authentik_property_mapping_provider_scope.profile.id,
    data.authentik_property_mapping_provider_scope.email.id,
  ]
}

resource "authentik_application" "headplane" {
  name               = "Headplane Administration"
  slug               = "headplane"
  protocol_provider  = authentik_provider_oauth2.headplane.id
  policy_engine_mode = "all"
  meta_launch_url    = "https://tailnet.net.scetrov.live/admin/"
}

resource "authentik_policy_binding" "headplane_group" {
  target  = authentik_application.headplane.uuid
  group   = authentik_group.tailnet_admin.id
  order   = 0
  enabled = true
}

resource "authentik_policy_binding" "headplane_owner" {
  target  = authentik_application.headplane.uuid
  policy  = authentik_policy_expression.tailnet_owner.id
  order   = 1
  enabled = true
}

output "headscale_oidc_client_secret" {
  value     = authentik_provider_oauth2.headscale.client_secret
  sensitive = true
}

resource "random_password" "headplane_cookie_secret" {
  length  = 32
  special = false
}

output "headplane_cookie_secret" {
  value     = random_password.headplane_cookie_secret.result
  sensitive = true
}

output "headplane_oidc_client_secret" {
  value     = authentik_provider_oauth2.headplane.client_secret
  sensitive = true
}
