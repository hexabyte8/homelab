# GitOps with Flux CD

This cluster is GitOps-managed by **Flux CD**

---

`k3s/flux/clusters/k3s/apps.yaml` is the **root Kustomization** - Flux's equivalent of
an "App-of-Apps". It reconciles everything under `k3s/flux/apps/`, which in turn renders
every per-service `Kustomization` and `HelmRelease` listed in `kustomization.yaml`.

Plain-manifest services point at `k3s/manifests/<service>/` via `spec.path`. Helm-based
services reference a `HelmRepository` in `sources.yaml`.

---

## Bootstrap Procedure

Run **once** to install the four Flux controllers and connect them to this repo. The
cluster must be reachable via `kubectl`.

### Prerequisites

- `flux` CLI installed (`brew install fluxcd/tap/flux` or the upstream install script).
- A short-lived GitHub personal access token with `repo` scope, exported as
  `GITHUB_TOKEN`. Flux only needs the token for the initial bootstrap; it then
  provisions a deploy key on the repo and stores its private half as a `Secret`.
  After bootstrap the token can be revoked.

### Run bootstrap

```bash
export GITHUB_TOKEN=<your-token>

flux bootstrap github \
  --owner=hexabyte8 \
  --repository=homelab \
  --branch=main \
  --path=k3s/flux/clusters/k3s \
  --personal
```

This:

1. Installs the four controllers (`source`, `kustomize`, `helm`, `notification`) in the
   `flux-system` namespace.
2. Creates a deploy key on the GitHub repo and stores its private half as the
   `flux-system` Secret in `flux-system`.
3. Commits `gotk-components.yaml`, `gotk-sync.yaml`, and `kustomization.yaml` to
   `k3s/flux/clusters/k3s/flux-system/`.
4. Creates the root `flux-system` `GitRepository` and `Kustomization` that reconciles
   everything in `k3s/flux/clusters/k3s/`.

Within ~1 minute the root `apps` Kustomization applies, creating every per-service
`Kustomization` and `HelmRelease`. Workloads start as soon as their secrets are patched
(see Phase 6 of the disaster-recovery runbook).

### Verify

```bash
flux get kustomizations -A
flux get helmreleases -A
flux logs --all-namespaces --since=10m
```

---

## Everyday status and troubleshooting

Run these from a machine with a kubeconfig for the cluster. `kubectl` is enough;
the Flux CLI is optional.

```bash
# Confirm the cluster, then check Flux's Git source and reconciliations.
kubectl config current-context
kubectl get gitrepositories.source.toolkit.fluxcd.io -A
kubectl get kustomizations.kustomize.toolkit.fluxcd.io -A
kubectl get helmreleases.helm.toolkit.fluxcd.io -A

# Watch reconciliation status; press Ctrl+C to stop.
kubectl get kustomizations.kustomize.toolkit.fluxcd.io -n flux-system -w
```

For a particular application, inspect the Flux resource and its workloads.
`event-tracker` is a Kustomization; `falco` is a HelmRelease. Both Flux
resources are in `flux-system`, even though their workloads are elsewhere.

```bash
kubectl describe kustomizations.kustomize.toolkit.fluxcd.io event-tracker -n flux-system
kubectl describe helmreleases.helm.toolkit.fluxcd.io falco -n flux-system
kubectl get pods -n event-tracker
kubectl get events -n event-tracker --sort-by=.lastTimestamp
```

The GitRepository's `READY` and revision show what Flux fetched; a
Kustomization's applied revision shows what it applied. Compare those revisions
to the merged commit. `READY=False`, `Unknown`, or a stale revision warrants a
look at the resource's conditions and events. `READY=True` means reconciliation
succeeded, **not** necessarily that every workload is healthy: for example,
the `event-tracker` Kustomization uses `wait: false`. Check pods, jobs, and
application logs separately.

If installed, the Flux CLI provides a compact overview and controller logs:

```bash
flux get all -A
flux logs --all-namespaces --since=10m

# Optional: fetch the latest Git revision and reconcile this app now.
flux reconcile kustomization event-tracker -n flux-system --with-source
```

Reconciliation applies the committed desired state; make persistent changes in
Git through a pull request instead of editing live workloads.

---

## Adding a New Service

This is the canonical recipe. For a full walkthrough including ingress options and
Authentik protection, see [new-service.md](new-service.md).

### Plain manifests

1. Create your manifests under `k3s/manifests/<my-app>/`.
2. If the namespace is not created elsewhere, add it to
   `k3s/flux/apps/namespaces.yaml`.
3. Create `k3s/flux/apps/<my-app>.yaml`:

   ```yaml
   ---
   apiVersion: kustomize.toolkit.fluxcd.io/v1
   kind: Kustomization
   metadata:
     name: my-app
     namespace: flux-system
   spec:
     interval: 10m
     retryInterval: 2m
     timeout: 5m
     prune: true
     wait: false
     sourceRef:
       kind: GitRepository
       name: flux-system
     path: ./k3s/manifests/my-app
     targetNamespace: my-app
     # dependsOn:
     #   - name: cert-manager
   ```

4. Add `- my-app.yaml` to the `resources:` list in
   `k3s/flux/apps/kustomization.yaml`.
5. Commit and push. Reconcile immediately with:

   ```bash
   flux reconcile kustomization apps -n flux-system
   ```

### Helm chart

1. If the chart repo is not in `k3s/flux/clusters/k3s/sources.yaml`, add a
   `HelmRepository` there.
2. Create `k3s/flux/apps/<my-app>.yaml`:

   ```yaml
   ---
   apiVersion: helm.toolkit.fluxcd.io/v2
   kind: HelmRelease
   metadata:
     name: my-app
     namespace: flux-system
   spec:
     interval: 30m
     releaseName: my-app
     targetNamespace: my-app
     install:
       createNamespace: true
     chart:
       spec:
         chart: my-chart
         version: 1.2.3
         sourceRef:
           kind: HelmRepository
           name: my-repo
           namespace: flux-system
     values:
       replicaCount: 1
   ```

3. Add it to `kustomization.yaml` and commit.

### Parking (disabling) a service

To temporarily disable a service without deleting its manifests, remove its entry from
`k3s/flux/apps/kustomization.yaml` and commit. Flux will prune the live resources on
the next reconciliation. There is no separate `apps-disabled/` directory - the
`kustomization.yaml` resource list is the single source of truth for what is active.

To re-enable, add the entry back and commit.

---

## Secrets Management

Secrets are managed by the **Bitwarden Secrets Manager (BWS) sm-operator**. The operator
watches `BitwardenSecret` CRDs across all namespaces and syncs secret values directly from
BWS into native k8s `Secret` objects. No plaintext or placeholder values are committed to git.

### How it works

```
BWS (source of truth)
  -> sm-operator polls every 5 minutes
  -> k8s Secret created/updated
  -> Reloader detects Secret change
  -> Pod restarted with new value
```

The operator authenticates per-namespace using a `bw-auth-token` Secret (bootstrapped
by the `k3s-patch-secrets` workflow - never committed to git).

### Adding a secret for a new service

1. Create the secret in BWS under the homelab project. Copy its UUID.
2. Create `k3s/manifests/<my-app>/bw-secret.yaml`:

   ```yaml
   apiVersion: k8s.bitwarden.com/v1
   kind: BitwardenSecret
   metadata:
     name: my-app-credentials
     namespace: my-app
   spec:
     organizationId: "5f82d531-e61f-4c86-963c-b40f00c51c93"
     projectId: "aece2880-f0d0-4a77-9b0c-b40f00c78f1e"
     secretName: my-app-credentials
     authToken:
       secretName: bw-auth-token
       secretKey: token
     map:
       - bwSecretId: "<UUID-from-BWS>"
         secretKeyName: my-key
   ```

3. Add the `bw-auth-token` bootstrap for the namespace in `k3s-patch-secrets.yml`
   if the namespace is not already covered.
4. Annotate your Deployment to auto-restart when the secret rotates:

   ```yaml
   spec:
     template:
       metadata:
         annotations:
           secret.reloader.stakater.com/reload: "my-app-credentials"
   ```
