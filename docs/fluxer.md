# Fluxer

Fluxer is available at `https://fluxer.chronobyte.net` after the Cloudflare
and Authentik OpenTofu stacks and the Flux HelmRelease reconcile. It uses
Authentik OIDC with authorization code and PKCE. The Authentik application
has no group policy bindings, so all Authentik users can sign in. The separate
hostname avoids changing the existing `chat` tunnel route.

## Initial setup and SSO enforcement

The Authentik OpenTofu stack must be applied before testing SSO. Its Fluxer
provider explicitly enables the authorization-code grant; without it,
Authentik rejects sign-in with `invalid_request`. Review the Authentik stack's
plan before applying: this change also upgrades its OpenTofu provider.

The HelmRelease requires SSO, disabling local password and passkey sign-in.
Before enabling it on an existing instance, link the admin account to Authentik
and test SSO; otherwise the admin can be locked out. Values saved in the admin
panel override the Helm environment, so confirm the effective status after
deployment. This protects Fluxer sign-in, not the public sign-in page itself;
existing sessions remain valid until revoked.

For a fresh instance, Fluxer blocks creation of the first admin while SSO is
enforced. Temporarily set `FLUXER_SSO_ENFORCED` to `"false"` in Git and
reconcile before completing these steps:

1. Retrieve the setup token securely with
   `kubectl -n fluxer exec fluxer-0 -- fluxerd setup-token`. Open Fluxer and
   complete the setup wizard with that token. Choose username sign-in and
   closed/invite-only registration, not approval mode; SSO auto-provisioning
   works with closed registration, but approval mode requires admin approval.
2. While signed in as the initial admin, link that account to Authentik in
   the web app account settings, then confirm SSO sign-in works for it.
   Verify another Authentik user can sign in and is provisioned automatically.
3. Create and securely store a Fluxer Admin API key with
   `instance:config:update` for emergency recovery. Set
   `FLUXER_SSO_ENFORCED` back to `"true"` in Git and reconcile. If a
   previously saved admin-panel setting overrides it, enable **Require SSO**
   in the admin panel. Confirm that
   `https://fluxer.chronobyte.net/api/v1/auth/sso/status` reports
   `"enabled":true` and `"enforced":true`, and that a fresh browser session
   can sign in through Authentik but not with a local password. Existing local
   sessions remain valid; terminate them from the admin panel if necessary.
   If the status still reports `enforced: false`, check the admin-panel setting:
   saved settings override the Helm environment values.

During bootstrap, the initial local admin can sign in without Authentik.
Do not select open registration during setup. If SSO breaks, the
[upstream recovery instructions](https://docs.fluxer.com/operator/sign-in/#require-sso)
describe disabling enforcement with the Admin API key. Disabled Authentik
users retain existing Fluxer sessions until expiry (up to 30 days); terminate
their Fluxer sessions to revoke access immediately.

## Voice, data and operations

Voice and video are disabled: Cloudflare's HTTP tunnel does not carry the
direct TCP 7881 and UDP 7882 media connections Fluxer requires. Enabling them
requires a separately reachable voice server or router/firewall forwarding
and a suitable public IP; the tunnel alone is insufficient.

The chart stores PostgreSQL, uploads and generated keys on a 20 GiB Longhorn
volume. Daily Fluxer backups are on that same volume, not off-site; copy them
to independent storage and protect them as secrets. See the upstream
[backup](https://docs.fluxer.com/operator/backups/) and
[Kubernetes](https://docs.fluxer.com/operator/kubernetes/) guides.
