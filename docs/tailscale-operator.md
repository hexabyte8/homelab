# Tailscale Operator

## Overview

The [Tailscale Kubernetes operator](https://tailscale.com/kb/1236/kubernetes-operator) runs in the `tailscale` namespace and acts as a bridge between Kubernetes resources and your Tailscale network. It watches for Services and Ingresses that request Tailscale exposure and provisions _proxy StatefulSets_ that join the tailnet on their behalf.

In this cluster it is deployed via Flux CD using the official Helm chart:

| Item                        | Value                                   |
| --------------------------- | --------------------------------------- |
| Chart                       | `tailscale-operator`                    |
| Chart repo                  | `https://pkgs.tailscale.com/helmcharts` |
| Operator hostname (tailnet) | `k3s-tailscale-operator`                |
| Namespace                   | `tailscale`                             |
| Flux HelmRelease            | `tailscale-operator` (`tailscale.yaml`) |

## Prerequisites: Tailscale ACL Tags

The operator uses OAuth credentials scoped to specific ACL tags. These tags must exist in your Tailscale ACL policy **before** installing the operator. In the `your-tailnet` tailnet the following tags are defined:

| Tag                      | Purpose                                  |
| ------------------------ | ---------------------------------------- |
| `tag:k8s-operator`       | The operator pod itself                  |
| `tag:k8s`                | Proxy pods (owned by `tag:k8s-operator`) |
| `tag:k8s-operator-proxy` | Alternative proxy tag if needed          |

Relevant ACL snippet (for reference):

```json
"tagOwners": {
  "tag:k8s-operator": [],
  "tag:k8s":          ["tag:k8s-operator"],
  "tag:k8s-operator-proxy": ["tag:k8s-operator"]
}
```

---

## OAuth Credentials

### Why credentials are managed manually

The `operator-oauth` Secret in the `tailscale` namespace contains the OAuth `client_id` and `client_secret` that the operator uses to authenticate with Tailscale. These values must **never be committed to git**.

The git repo contains a _placeholder_ secret (`k3s/manifests/tailscale/operator-oauth-secret.yaml`) with `REPLACE_ME` values so that Flux can create the Secret object. The secret carries the annotation `kustomize.toolkit.fluxcd.io/reconcile: disabled` so Flux will never overwrite real credentials with the placeholder:

```yaml
# operator-oauth-secret.yaml (excerpt)
metadata:
  annotations:
    kustomize.toolkit.fluxcd.io/reconcile: disabled
```

### One-time setup: creating the OAuth client

1. Go to <https://login.tailscale.com/admin/settings/oauth>.
2. Create a new OAuth client with:
   - **Scopes**: `devices:write`, `dns:read`, `dns:write`
   - **Tags**: `tag:k8s-operator`
3. Copy the `client_id` and `client_secret` - the secret is shown **once only**.

### Applying credentials to the cluster

Use `kubectl patch` (not `kubectl apply`) because the Secret was created via Flux's Server-Side Apply and a regular `apply` would conflict:

```bash
# Base64-encode your values first
CLIENT_ID_B64=$(echo -n "<your-client-id>" | base64)
CLIENT_SECRET_B64=$(echo -n "<your-client-secret>" | base64)

kubectl patch secret operator-oauth -n tailscale --type='json' -p="[
  {\"op\":\"replace\",\"path\":\"/data/client_id\",\"value\":\"${CLIENT_ID_B64}\"},
  {\"op\":\"replace\",\"path\":\"/data/client_secret\",\"value\":\"${CLIENT_SECRET_B64}\"}
]"
```

After patching, restart the operator so it picks up the new credentials:

```bash
kubectl rollout restart deployment -n tailscale -l app=operator
```

Verify the operator joined the tailnet by checking the Tailscale admin console - you should see a device named `k3s-tailscale-operator`.

---

## ProxyClass "prod"

The `prod` ProxyClass (defined in `k3s/manifests/tailscale/proxyclass-default.yaml`) configures all proxy pods to advertise the `tag:k8s-operator` tag:

```yaml
apiVersion: tailscale.com/v1alpha1
kind: ProxyClass
metadata:
  name: prod
spec:
  statefulSet:
    pod:
      tailscaleInitContainer:
        env:
          - name: TS_EXTRA_ARGS
            value: "--advertise-tags=tag:k8s-operator"
```

Reference this ProxyClass on any Service or Ingress that should use it:

```yaml
annotations:
  tailscale.com/proxy-class: "prod"
```

Using `prod` ensures proxy devices appear with the correct ACL tag in the Tailscale admin console and inherit the right ACL permissions.

---

## How Proxy Naming Works

When the operator provisions a proxy for a resource it creates a StatefulSet in the `tailscale` namespace named:

```
ts-<resource-name>-<hash>
```

For example, an Ingress named `myapp` in namespace `myapp` produces a pod like:

```
ts-myapp-myapp-<hash>-0
```

The device appears in the Tailscale admin console with the hostname you specified (e.g., `myapp`), not the StatefulSet name.

List proxy pods:

```bash
kubectl get pods -n tailscale
```

---

## Family exit node

The `family-exit` Connector in `k3s/manifests/family-exit/` asks the existing
operator to run one exit-node pod. It advertises no subnet routes and uses the
dedicated `tag:family-exit`, not `tag:k8s`. The `prod` ProxyClass is deliberately
not used because it overrides the advertised tag.

The policy in `opentofu/tailscale/acl.tf` gives `group:family-exit` access to
public internet addresses only, routed through `tag:family-exit`. It does not
grant the group access to tailnet devices or RFC1918 subnet routes. The group
is initially empty. `group:homelab` retains the previous member grants for
`hexabyte8@github`; add any other existing trusted identities to that group
before applying, or they will lose their previous access. Never put a family
exit-only user in both groups: grants are additive.

Onboarding:

1. Apply the Tailscale OpenTofu policy before the Connector is reconciled, so
   the operator owns `tag:family-exit`. If Flux creates it first, it should
   retry after the policy is applied.
2. In the Tailscale admin console, approve `family-exit` as an exit node. If it
   is already advertising when an auto-approver is later added, it still needs
   manual approval or re-advertisement.
3. Invite the family member as a regular member. Add their exact Tailscale
   login identity to `group:family-exit` in Git, add policy tests for that
   identity as below, and apply the updated policy.
   The grant applies to all of that user's untagged devices. Do not assign them
   admin privileges or ownership of tags.
4. On their device, select `family-exit` in the Tailscale client. Check its
   public IP and confirm that attempts to reach tailnet devices, private subnet
   routes and other exit nodes fail. Verify DNS works; a tailnet DNS server on a
   private address may be unreachable under this policy.

For example, after replacing the identity with their real Tailscale login, add
this to the top level of the policy. Tailscale rejects policy updates that fail
these assertions:

```json
"tests": [
  {
    "src": "family@example.com",
    "accept": ["1.1.1.1:443"],
    "deny": [
      "tag:server:443", "tag:k8s:443", "tag:ci:4096",
      "hexabyte8@github:22", "10.96.0.1:22"
    ]
  }
]
```

Test again after any policy changes. Policy tests do not establish that the
traffic used the intended exit node; verify that from the family device too.
Access rules control connections, not guaranteed visibility of names or
metadata. `autogroup:internet` includes some non-public ranges and globally
routable IPv6 addresses. Services reachable at those addresses, or through
public endpoints, are not protected by this policy; review firewall rules and
secure those services separately. Selecting an exit node is voluntary, so the family
member can also use their own direct internet connection. Traffic sent through
the exit node uses the cluster's public egress IP and bandwidth; the single pod
is not highly available. Existing connections may also be interrupted when it
restarts.

Alternatively, a family member can use their own tailnet and you can
[share this exit node](https://tailscale.com/docs/features/sharing#sharing-and-exit-nodes)
with them, enabling **Allow use as an exit node**. This avoids adding them as a
member of your tailnet.

---

## Three Methods to Expose a Service

### Method 1: Annotate a ClusterIP Service

The operator watches for the `tailscale.com/expose: "true"` annotation and creates a proxy StatefulSet. The service becomes reachable at `<hostname>.daggertooth-scala.ts.net`.

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-service
  namespace: my-namespace
  annotations:
    tailscale.com/expose: "true"
    tailscale.com/hostname: "my-service" # tailnet hostname (defaults to service name)
    tailscale.com/proxy-class: "prod" # use the prod ProxyClass
spec:
  type: ClusterIP
  selector:
    app: my-app
  ports:
    - port: 8080
      targetPort: 8080
```

Use this method when you want raw TCP/UDP access or the service does not speak HTTP.

---

### Method 2: LoadBalancer with Tailscale class

Set `type: LoadBalancer` and `loadBalancerClass: tailscale`. The operator fulfils the LoadBalancer allocation by assigning a Tailscale IP instead of a bare-metal IP.

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-service
  namespace: my-namespace
  annotations:
    tailscale.com/hostname: "my-service"
    tailscale.com/proxy-class: "prod"
spec:
  type: LoadBalancer
  loadBalancerClass: tailscale
  selector:
    app: my-app
  ports:
    - port: 80
      targetPort: 8080
```

The `EXTERNAL-IP` field in `kubectl get svc` will show a Tailscale IP once the proxy is ready.

---

### Method 3: Tailscale Ingress (HTTP/HTTPS - recommended for web services)

Create a standard Kubernetes `Ingress` with `ingressClassName: tailscale`. The operator provisions an HTTPS-terminating proxy. The service becomes reachable at `https://<hostname>.daggertooth-scala.ts.net` with a valid TLS certificate provisioned automatically by Tailscale.

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-app
  namespace: my-namespace
  annotations:
    tailscale.com/proxy-class: "prod"
spec:
  ingressClassName: tailscale
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-service
                port:
                  number: 80
  tls:
    - hosts:
        - my-app # becomes my-app.daggertooth-scala.ts.net
```

> **Important - HTTP redirect gotcha:** The Tailscale proxy sends traffic to your backend over plain HTTP (to the port listed in `backend.service.port`). If your backend automatically redirects `http://` → `https://` you will get a redirect loop. Fix this by either:
>
> - Disabling the internal HTTP→HTTPS redirect in your app (preferred), **or**
> - Pointing the Ingress `port` at the app's HTTPS port and accepting a self-signed cert.

### Method 4: Tailscale Funnel (public internet exposure)

Tailscale Funnel exposes a service to the **public internet** - anyone can reach it, not just tailnet members. Traffic still routes through Tailscale's infrastructure, so there is no need to open firewall ports or configure port-forwarding on your router.

> **Important:** Funnel is only available for HTTPS (port 443). The URL seen by the public is `https://<hostname>.daggertooth-scala.ts.net`.

#### Prerequisites

The Tailscale ACL must grant the `funnel` attribute to the `tag:k8s` tag. This is already applied in `opentofu/tailscale.tf`:

```json
"nodeAttrs": [
  {
    "target": ["tag:k8s"],
    "attr":   ["funnel"]
  }
]
```

Without this ACL entry the proxy pod will start but the `tailscale funnel` command will be rejected with a permission error.

#### How to enable Funnel on an Ingress

Add `tailscale.com/funnel: "true"` to the Ingress and reference the `funnel` ProxyClass (defined in `k3s/manifests/tailscale/proxyclass-funnel.yaml`):

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-public-app
  namespace: my-namespace
  annotations:
    tailscale.com/proxy-class: "funnel"
    tailscale.com/funnel: "true"
spec:
  ingressClassName: tailscale
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-service
                port:
                  number: 80
  tls:
    - hosts:
        - my-public-app # becomes my-public-app.daggertooth-scala.ts.net (public)
```

#### How to enable Funnel on a Service

Add the same annotation to a LoadBalancer service:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-public-service
  namespace: my-namespace
  annotations:
    tailscale.com/hostname: "my-public-service"
    tailscale.com/proxy-class: "funnel"
    tailscale.com/funnel: "true"
spec:
  type: LoadBalancer
  loadBalancerClass: tailscale
  selector:
    app: my-app
  ports:
    - port: 443
      targetPort: 8080
```

#### Verifying Funnel is active

```bash
# Confirm the proxy pod joined the tailnet and funnel is serving
kubectl logs -n tailscale ts-my-public-app-<hash>-0 | grep -i funnel
# Expected: "funnel: serving on https://my-public-app.daggertooth-scala.ts.net"

# Test public access (from any device, even off the tailnet)
curl https://my-public-app.daggertooth-scala.ts.net
```

---

## Example: Complete Walkthrough of Adding a New HTTP Service

This walks through exposing a hypothetical app `my-dashboard` running on port `3000`.

### Step 1 - Manifest files

`k3s/manifests/my-dashboard/deployment.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-dashboard
  namespace: my-dashboard
spec:
  replicas: 1
  selector:
    matchLabels:
      app: my-dashboard
  template:
    metadata:
      labels:
        app: my-dashboard
    spec:
      containers:
        - name: my-dashboard
          image: my-org/my-dashboard:latest
          ports:
            - containerPort: 3000
```

`k3s/manifests/my-dashboard/service.yaml`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: my-dashboard
  namespace: my-dashboard
spec:
  type: ClusterIP
  selector:
    app: my-dashboard
  ports:
    - port: 3000
      targetPort: 3000
```

`k3s/manifests/my-dashboard/tailscale-ingress.yaml`:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-dashboard
  namespace: my-dashboard
  annotations:
    tailscale.com/proxy-class: "prod"
spec:
  ingressClassName: tailscale
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-dashboard
                port:
                  number: 3000
  tls:
    - hosts:
        - my-dashboard
```

### Step 2 - Register with Flux

`k3s/flux/apps/my-dashboard.yaml`:

```yaml
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata:
  name: my-dashboard
  namespace: flux-system
spec:
  interval: 10m
  path: ./k3s/manifests/my-dashboard
  prune: true
  sourceRef:
    kind: GitRepository
    name: homelab
  targetNamespace: my-dashboard
```

### Step 3 - Push and verify

```bash
git add k3s/manifests/my-dashboard/ k3s/flux/apps/my-dashboard.yaml
git commit -m "feat: add my-dashboard via Tailscale Ingress"
git push origin main
```

Flux reconciles within ~10 minutes (or run `flux reconcile kustomization my-dashboard -n flux-system`). Then:

```bash
# Watch for the proxy pod to appear
kubectl get pods -n tailscale -w

# Check the Ingress got an address
kubectl get ingress -n my-dashboard
```

Once the proxy is `Running`, the service is available at `https://my-dashboard.daggertooth-scala.ts.net`.
