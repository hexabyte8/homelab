# Authentik — managed via the goauthentik/authentik OpenTofu provider.
#
# This file owns the provider, shared lookups, the embedded outpost adoption,
# the "family&friends" group, and the proxy providers/applications for the
# public ForwardAuth-protected services. Recovery flow lives in recovery.tf
# and invitation-based enrollment in enrollment.tf.
#
# Adding a new ForwardAuth-protected app:
#   1. Add an authentik_provider_proxy resource (mode = "forward_single").
#   2. Add an authentik_application that references it.
#   3. Append the new provider's id to authentik_outpost.embedded.protocol_providers.
#   4. Make sure the corresponding Cloudflare Tunnel ingress + DNS record exist
#      and the Kubernetes Ingress chains the
#        kube-system-cloudflare-https-scheme@kubernetescrd,authentik-authentik-forward-auth@kubernetescrd
#      middlewares (in that order).

# ---------- Lookups ----------

data "authentik_flow" "default_authorization" {
  slug = "default-provider-authorization-implicit-consent"
}

data "authentik_flow" "default_invalidation" {
  slug = "default-provider-invalidation-flow"
}

# Scope mappings for OIDC providers (openid + email + profile)
data "authentik_property_mapping_provider_scope" "oidc_standard" {
  managed_list = [
    "goauthentik.io/providers/oauth2/scope-openid",
    "goauthentik.io/providers/oauth2/scope-email",
    "goauthentik.io/providers/oauth2/scope-profile",
  ]
}

# Default self-signed cert used as signing key for OIDC tokens
data "authentik_certificate_key_pair" "default" {
  name = "authentik Self-signed Certificate"
}

# Built-in superuser group. Referenced below to explicitly grant superadmins
# access to every application, independent of any other (e.g. negated
# family&friends) policy bindings on the application.
data "authentik_group" "admins" {
  name = "authentik Admins"
}

# ---------- Groups ----------

resource "authentik_group" "family_and_friends" {
  name         = "family&friends"
  is_superuser = false
}

# ---------- Proxy providers (one per ForwardAuth-protected app) ----------

resource "authentik_provider_proxy" "dashy" {
  name               = "dashy"
  mode               = "forward_single"
  external_host      = "https://dashy.${var.cloudflare_zone_name}"
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
}

resource "authentik_provider_proxy" "calibre" {
  name               = "calibre"
  mode               = "forward_single"
  external_host      = "https://calibre.${var.cloudflare_zone_name}"
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
}

resource "authentik_provider_proxy" "uptime_kuma" {
  name               = "uptime-kuma"
  mode               = "forward_single"
  external_host      = "https://uptime.${var.cloudflare_zone_name}"
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
}

resource "authentik_provider_proxy" "drawio" {
  name               = "drawio"
  mode               = "forward_single"
  external_host      = "https://drawio.${var.cloudflare_zone_name}"
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
}

# ---------- Applications ----------

resource "authentik_application" "dashy" {
  name              = "Homelab Dashboard"
  slug              = "dashy"
  protocol_provider = authentik_provider_proxy.dashy.id
  meta_launch_url   = "https://dashy.${var.cloudflare_zone_name}"
  meta_description  = "Homelab service dashboard (public, ForwardAuth-protected)."
  open_in_new_tab   = false
}

resource "authentik_application" "calibre" {
  name              = "Calibre Web"
  slug              = "calibre"
  protocol_provider = authentik_provider_proxy.calibre.id
  meta_launch_url   = "https://calibre.${var.cloudflare_zone_name}"
  meta_description  = "Calibre Web eBook server (public, ForwardAuth-protected)."
  open_in_new_tab   = false
}

resource "authentik_application" "uptime_kuma" {
  name              = "Uptime Kuma"
  slug              = "uptime-kuma"
  protocol_provider = authentik_provider_proxy.uptime_kuma.id
  meta_launch_url   = "https://uptime.${var.cloudflare_zone_name}"
  meta_description  = "Uptime Kuma monitoring dashboard (public, ForwardAuth-protected)."
  open_in_new_tab   = false
}

resource "authentik_application" "drawio" {
  name              = "diagrams.net"
  slug              = "drawio"
  protocol_provider = authentik_provider_proxy.drawio.id
  meta_launch_url   = "https://drawio.${var.cloudflare_zone_name}"
  meta_description  = "diagrams.net (drawio) editor (public, ForwardAuth-protected)."
  open_in_new_tab   = false
}

resource "authentik_application" "backstitch" {
  name              = "Backstitch Sync Server"
  slug              = "backstitch"
  protocol_provider = authentik_provider_oauth2.backstitch.id
  meta_launch_url   = "https://back.${var.cloudflare_zone_name}"
  meta_description  = "Backstitch Automerge sync server for the Godot version control plugin (public, OIDC via Authentik)."
  open_in_new_tab   = false
}

# Fluxer uses authorization code with PKCE and supports public clients. No
# policy bindings are attached, so all Authentik users can access the app.
resource "authentik_provider_oauth2" "fluxer" {
  name               = "Fluxer"
  client_id          = "fluxer"
  client_type        = "public"
  grant_types        = ["authorization_code", "refresh_token"]
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "https://fluxer.${var.cloudflare_zone_name}/auth/sso/callback"
    }
  ]
  sub_mode                   = "hashed_user_id"
  include_claims_in_id_token = true
  access_token_validity      = "hours=1"
  refresh_token_validity     = "days=30"
}

resource "authentik_application" "fluxer" {
  name              = "Fluxer"
  slug              = "fluxer"
  protocol_provider = authentik_provider_oauth2.fluxer.id
  meta_launch_url   = "https://fluxer.${var.cloudflare_zone_name}"
  meta_description  = "Self-hosted messaging with Authentik OIDC."
  open_in_new_tab   = false
}


# ---------- Policy bindings ----------
#
# Explicit group bindings restrict which groups can access each application.
#
# family&friends (invited external users) are limited to Backstitch only.
# Every other application gets a negated group binding that passes (allowing
# access) for anyone NOT in family&friends and fails (denying access) for
# members of family&friends. With no other bindings on these apps, the default
# policy_engine_mode ("any"/OR) means this single negated binding is the sole
# gate.
#
# Superadmins (the built-in "authentik Admins" group) get an explicit ALLOW
# binding on every application, including Backstitch which has no deny
# binding. This guarantees superadmin access to all apps regardless of any
# other group-based bindings present now or added in the future.
#
# IMPORTANT: because policy_engine_mode defaults to "any" (OR), an
# application with a *single* positive-only binding effectively becomes
# allow-listed to just that binding's group — any other binding added later
# must also positively allow every group that should retain access. Backstitch
# is family&friends' whole reason for existing, so it needs its own explicit
# ALLOW binding alongside the admins one below; otherwise the admins-only
# ALLOW binding silently locks family&friends out (see backstitch_allow_admins).

resource "authentik_policy_binding" "dashy_deny_family_and_friends" {
  target = authentik_application.dashy.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "calibre_deny_family_and_friends" {
  target = authentik_application.calibre.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "uptime_kuma_deny_family_and_friends" {
  target = authentik_application.uptime_kuma.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "drawio_deny_family_and_friends" {
  target = authentik_application.drawio.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "actual_deny_family_and_friends" {
  target = authentik_application.actual.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "grafana_deny_family_and_friends" {
  target = authentik_application.grafana.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "mealie_deny_family_and_friends" {
  target = authentik_application.mealie.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "forgejo_deny_family_and_friends" {
  target = authentik_application.forgejo.uuid
  group  = authentik_group.family_and_friends.id
  negate = true
  order  = 0
}

resource "authentik_policy_binding" "dashy_allow_admins" {
  target = authentik_application.dashy.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "calibre_allow_admins" {
  target = authentik_application.calibre.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "uptime_kuma_allow_admins" {
  target = authentik_application.uptime_kuma.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "drawio_allow_admins" {
  target = authentik_application.drawio.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "backstitch_allow_admins" {
  target = authentik_application.backstitch.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

# Backstitch has no deny binding for family&friends (unlike the apps above),
# since family&friends are meant to have access. But policy_engine_mode
# defaults to "any" (OR), so once *any* positive-only binding exists (the
# admins ALLOW above), access is denied to everyone not covered by at least
# one passing binding. This explicit ALLOW restores family&friends access.
resource "authentik_policy_binding" "backstitch_allow_family_and_friends" {
  target = authentik_application.backstitch.uuid
  group  = authentik_group.family_and_friends.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "actual_allow_admins" {
  target = authentik_application.actual.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "grafana_allow_admins" {
  target = authentik_application.grafana.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "mealie_allow_admins" {
  target = authentik_application.mealie.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

resource "authentik_policy_binding" "forgejo_allow_admins" {
  target = authentik_application.forgejo.uuid
  group  = data.authentik_group.admins.id
  negate = false
  order  = -1
}

# ---------- Embedded outpost ----------
#
# Adopted via `import` block so the existing instance is managed in place.
# UUID was looked up via the API: GET /api/v3/outposts/instances/?name=...

import {
  to = authentik_outpost.embedded
  id = "483881ad-9e3f-4bff-8c0b-96ba76a04184"
}

resource "authentik_outpost" "embedded" {
  name = "authentik Embedded Outpost"
  type = "proxy"
  protocol_providers = [
    authentik_provider_proxy.dashy.id,
    authentik_provider_proxy.calibre.id,
    authentik_provider_proxy.uptime_kuma.id,
    authentik_provider_proxy.drawio.id,
  ]
  config = jsonencode({
    authentik_host          = "https://authentik.${var.cloudflare_zone_name}"
    authentik_host_insecure = false
  })
}

# ---------- OAuth2/OIDC provider — Backstitch ----------
#
# The Godot plugin uses Authorization Code + PKCE and listens on localhost for
# the callback, so this must be a public client without a client secret.

resource "authentik_provider_oauth2" "backstitch" {
  name               = "Backstitch"
  client_id          = "backstitch"
  client_type        = "public"
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "http://localhost:58656/auth/oidc/callback"
    },
    {
      matching_mode = "strict"
      url           = "http://localhost:58656/auth/oidc/logged_out"
    }
  ]
  sub_mode                   = "hashed_user_id"
  include_claims_in_id_token = true
  access_token_validity      = "hours=1"
  refresh_token_validity     = "days=30"
}

# ---------- OAuth2/OIDC provider — Actual Budget ----------
#
# Actual uses OpenID Connect for server-side authentication.
# After `tofu apply`, the opentofu-reusable.yml workflow writes the generated
# client_secret to BWS (UUID in k3s/manifests/actual/bw-secret.yaml).
# The sm-operator then syncs it into the `actual-openid-secret` k8s Secret.

resource "authentik_provider_oauth2" "actual" {
  name               = "Actual Budget"
  client_id          = "actual"
  client_secret      = var.actual_client_secret
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "https://actual.${var.cloudflare_zone_name}/openid/callback"
    }
  ]
  sub_mode                   = "hashed_user_id"
  include_claims_in_id_token = true
  access_token_validity      = "hours=1"
  refresh_token_validity     = "days=30"
}

resource "authentik_application" "actual" {
  name              = "Actual Budget"
  slug              = "actual"
  protocol_provider = authentik_provider_oauth2.actual.id
  meta_launch_url   = "https://actual.${var.cloudflare_zone_name}"
  meta_description  = "Actual Budget (public, OIDC via Authentik)."
  open_in_new_tab   = false
}

output "actual_oauth2_client_id" {
  description = "Authentik OAuth2 client_id for Actual Budget."
  value       = authentik_provider_oauth2.actual.client_id
}

# ---------- OAuth2/OIDC provider — Grafana (Tailscale-only) ----------
#
# Grafana uses the generic OAuth2 provider to authenticate against Authentik.
# The client_id is deterministic ("grafana"); the client_secret is auto-generated
# and exposed via the sensitive output below. Patch it into the cluster secret:
#
#   kubectl patch secret grafana-oauth-secret -n monitoring --type=merge \
#     -p '{"stringData":{"GF_AUTH_GENERIC_OAUTH_CLIENT_ID":"grafana",
#           "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET":"<tofu output -raw grafana_oauth2_client_secret>"}}'

resource "authentik_provider_oauth2" "grafana" {
  name               = "Grafana"
  client_id          = "grafana"
  client_secret      = var.grafana_client_secret
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "https://grafana.daggertooth-scala.ts.net/login/generic_oauth"
    }
  ]
  sub_mode                    = "hashed_user_id"
  include_claims_in_id_token  = true
  access_token_validity       = "hours=1"
  refresh_token_validity      = "days=30"
}

resource "authentik_application" "grafana" {
  name              = "Grafana"
  slug              = "grafana"
  protocol_provider = authentik_provider_oauth2.grafana.id
  meta_launch_url   = "https://grafana.daggertooth-scala.ts.net"
  meta_description  = "Grafana monitoring dashboard (Tailscale-only, SSO via Authentik OIDC)."
  open_in_new_tab   = false
}

# ---------- Outputs ----------

output "grafana_oauth2_client_id" {
  description = "Authentik OAuth2 client_id for Grafana."
  value       = authentik_provider_oauth2.grafana.client_id
}

# ---------- OAuth2/OIDC provider — Mealie ----------
#
# Mealie uses OpenID Connect for authentication. After `tofu apply`, the
# opentofu-reusable.yml workflow writes the generated client_secret to BWS.
# The sm-operator then syncs it into the `mealie-oidc-secret` k8s Secret.

resource "authentik_provider_oauth2" "mealie" {
  name               = "Mealie"
  client_id          = "mealie"
  client_secret      = var.mealie_client_secret
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "https://mealie.${var.cloudflare_zone_name}/login"
    }
  ]
  sub_mode                   = "hashed_user_id"
  include_claims_in_id_token = true
  access_token_validity      = "hours=1"
  refresh_token_validity     = "days=30"
}

resource "authentik_application" "mealie" {
  name              = "Mealie"
  slug              = "mealie"
  protocol_provider = authentik_provider_oauth2.mealie.id
  meta_launch_url   = "https://mealie.${var.cloudflare_zone_name}"
  meta_description  = "Mealie recipe manager (public, OIDC via Authentik)."
  open_in_new_tab   = false
}

output "mealie_oauth2_client_id" {
  description = "Authentik OAuth2 client_id for Mealie."
  value       = authentik_provider_oauth2.mealie.client_id
}

# ---------- OAuth2/OIDC provider — Forgejo ----------
#
# Forgejo uses OpenID Connect for authentication. After `tofu apply`, the
# opentofu-reusable.yml workflow writes the generated client_secret to BWS.
# The sm-operator then syncs it into the `forgejo-oidc-secret` k8s Secret,
# which the postStart lifecycle hook in the Forgejo pod uses to register
# Authentik as an OAuth2 auth source via `forgejo admin auth add-oauth`.

resource "authentik_provider_oauth2" "forgejo" {
  name               = "Forgejo"
  client_id          = "forgejo"
  client_secret      = var.forgejo_client_secret
  authorization_flow = data.authentik_flow.default_authorization.id
  invalidation_flow  = data.authentik_flow.default_invalidation.id
  signing_key        = data.authentik_certificate_key_pair.default.id
  property_mappings  = data.authentik_property_mapping_provider_scope.oidc_standard.ids
  allowed_redirect_uris = [
    {
      matching_mode = "strict"
      url           = "https://git.${var.cloudflare_zone_name}/user/oauth2/Authentik/callback"
    }
  ]
  sub_mode                   = "hashed_user_id"
  include_claims_in_id_token = true
  access_token_validity      = "hours=1"
  refresh_token_validity     = "days=30"
}

resource "authentik_application" "forgejo" {
  name              = "Forgejo"
  slug              = "forgejo"
  protocol_provider = authentik_provider_oauth2.forgejo.id
  meta_launch_url   = "https://git.${var.cloudflare_zone_name}"
  meta_description  = "Forgejo self-hosted Git service (public, OIDC via Authentik)."
  open_in_new_tab   = false
}

output "forgejo_oauth2_client_id" {
  description = "Authentik OAuth2 client_id for Forgejo."
  value       = authentik_provider_oauth2.forgejo.client_id
}
