# Expand Proxmox to Three Nodes and Add k3s Agents

This runbook turns the **existing standalone Proxmox host into the first
cluster member**, joins two new empty mini-PCs, then adds worker VMs to the
existing k3s cluster. It is a plan for a maintenance window, not an instruction
to rebuild the current host.

The repository currently targets `chronobyte` in `opentofu/proxmox/`; verify the
actual node name and current state before starting. The checked-in configuration
has `k3s-server` and `k3s-agent-1` on that host. Older recovery and topology
docs may describe a retired second agent. The names and addresses for the new
hosts below are placeholders; choose and record your own.

> **Stop and read:** Creating the cluster on the existing host is different
> from *joining* it to another cluster. Do **not** join `chronobyte` to a
> cluster created on an empty machine. Joining replaces the joining node's
> `/etc/pve` configuration, and a joining node must not contain guests. Never
> use `--force` to get around that check. Back up and restore any guests on a
> new machine before attempting to join it, or use a clean installation.

## 1. Plan and back up

1. Schedule a maintenance window and ensure physical console access to all
   three machines. Verify current Proxmox guest backups **off the existing
   host** and test a restore. Back up Proxmox host configuration and document
   storage, networking, credentials, VM IDs, and recovery access. Protect
   backups containing credentials; do not commit them to Git.
2. Verify k3s/Longhorn/Velero backups and restore procedures separately.
   Kubernetes backups do not replace Proxmox VM backups. Check for a
   `Completed` backup, investigate partial or failed backups, and do not
   proceed assuming an in-progress backup is usable:

   ```bash
   kubectl get backups.velero.io -n velero
   kubectl get backupstoragelocations.velero.io -n velero
   kubectl get nodes -o wide
   ```

3. Inventory the current host from its Proxmox shell:

   ```bash
   hostname -f
   pveversion
   ip -br address
   qm list
   pct list
   pvesm status
   ```

   Record the existing LAN management address, node name, VM/template IDs,
   version, storage names, and bridge names. Keep the existing hostname and IP;
   this repository's API endpoint and automation depend on them.
4. Choose unique stable hostnames, FQDNs, and LAN IPs for both new hosts.
   Reserve addresses and configure DNS or `/etc/hosts` consistently on **all
   three** nodes. Each hostname must resolve to its intended non-loopback LAN
   address. Decide which wired interface/address carries Corosync; a dedicated
   low-latency network is preferred. Do not select `tailscale0` for this
   runbook's Corosync link.
5. Budget CPU, RAM, disk space, and UPS/network capacity for the hosts and
   worker VMs. Three Proxmox members provide majority quorum (two of three
   votes), not automatic shared storage, backups, or Kubernetes HA. During the
   intermediate two-node stage, losing either node loses quorum.

## 2. Install and prepare each new Proxmox host

Perform these steps on **each new mini-PC only**:

1. Install a Proxmox VE version compatible with and preferably matching the
   existing host. The installer erases the selected installation disk: verify
   the machine and disk first. Give it its final unique hostname, static LAN
   IP, gateway, DNS, and a protected root password. Do not reinstall the
   existing host. See the [Proxmox installation guide](https://pve.proxmox.com/wiki/Installation).
2. Connect via wired LAN and verify the host's UI at
   `https://<new-host-lan-ip>:8006`. Confirm its local `vmbr0` bridge reaches
   the intended VM network; NIC names and local disks may differ.
3. From each host, run the inventory commands above. On the **new** nodes,
   `qm list` and `pct list` must show no guests or templates. If they do, stop:
   resolve that using verified backups and the Proxmox join documentation.
   Do not destroy guests as a shortcut.
4. Verify synchronized time (`timedatectl status`), forward name resolution
   (`getent hosts <peer-hostname>`), and connectivity among all three LAN
   addresses. Permit Corosync UDP 5405-5412 and SSH TCP 22 between cluster
   nodes; the web/API uses TCP 8006. Restrict access to trusted networks.
   Ensure firewalls and switches do not interfere with the chosen link.

## 3. Create the cluster on the existing host

On **`chronobyte`**, check that it is standalone and no prior cluster
configuration needs recovery. `pvecm status` may report that a standalone
host has no cluster configuration.

```bash
pvecm status
ip -br address
```

From the existing host's web UI, choose **Datacenter → Cluster → Create
Cluster**. Enter a unique cluster name and select its **LAN** Corosync address
as Link 0. Alternatively, in the existing host's shell, set `LOCAL_LAN_IP`
to the verified local Corosync IP and run:

```bash
pvecm create homelab --link0 "$LOCAL_LAN_IP"
pvecm status
```

Existing guests remain on the existing node, but creation changes cluster
configuration and can disrupt management access. Verify the web UI, guest
status, and quorum before proceeding. Stop if anything is unexpected.

## 4. Join the empty hosts, one at a time

1. On `chronobyte`, open **Datacenter → Cluster → Join Information** and copy
   the join information. Keep it private.
2. Open the **first new host's** UI at its own LAN address. Under **Datacenter
   → Cluster → Join Cluster**, paste the information, enter the existing
   node's root password, and select the new host's own LAN address for Link 0.
   Verify the presented certificate fingerprint against the existing host
   through a trusted channel before accepting it.
3. Wait for the join to complete. On the existing host, run:

   ```bash
   pvecm status
   pvecm nodes
   ```

   Confirm both nodes are online and the cluster is quorate. The joining host
   adopts the cluster configuration; its web certificate may change. Do not
   reboot or disconnect either node during this two-node stage.
4. Repeat for the **second new host**. Confirm three distinct nodes, three
   expected votes, quorum of two, and `Quorate: Yes` with `pvecm status`.
   Check each node in the UI and verify that the original guests still run.

If a join or quorum check fails, stop and investigate network, name
resolution, time, and Proxmox logs. Do not force quorum, remove nodes, or
retry destructively without a recovery plan.

## 5. Prepare storage, templates, and GitOps VM definitions

1. Check **Datacenter → Storage** and `pvesm status` on each host. Storage
   definitions are cluster-wide, but `local` and `local-lvm` refer to
   **different physical disks on each host**. Ensure each destination has
   suitable storage and free space; check any storage node restrictions.
   Clustering alone does not make a local VM disk or snippet available on
   another machine. Avoid assuming live migration, HA, or local-disk failover
   works without a separately designed and tested storage/migration setup.
2. Prepare an Ubuntu cloud-init template accessible to each intended VM
   target. VM/template IDs are cluster-wide: **do not create VM 9000 on each
   host**. The existing template and its disks may be local to `chronobyte`;
   use shared storage or a supported full copy/clone to each destination with
   unique IDs and update the clone references accordingly. Verify template,
   `vmbr0`, cloud-init, QEMU guest agent, and target storage on each node.
   See [Proxmox cloud-init support](https://pve.proxmox.com/wiki/Cloud-Init_Support).
3. Plan the new worker VMs in a pull request under `opentofu/proxmox/`: choose
   unique VM IDs, names, LAN IPs, `target_node` values, CPU/RAM, disk sizes,
   and per-host template/storage references. Preserve the existing resources
   and review the plan for unexpected replacement, migration, or destruction.
   This is not yet a multi-node module: `vms.tf` uses one `var.proxmox_host`,
   and `snippets.tf` writes `local:snippets/main.yaml` to only
   `var.proxmox_node_address`. Adapt snippet provisioning for each target,
   securely, before relying on cloud-init there.
4. Verify the existing OpenTofu API token can access the new nodes and their
   target storage with the required permissions. Confirm Tailscale enrollment,
   `tag:server`, MagicDNS, and SSH as `ubuntu`
   with passwordless sudo on each worker VM. The existing cloud-init template
   installs Tailscale; its snippet contains an auth key and must stay
   protected. Ensure the CI runner's `tag:ci` can reach and SSH to the new
   devices under `opentofu/tailscale/acl.tf`. Do not put keys in the repo.
5. Review the Proxmox OpenTofu plan in the PR and merge only after verifying
   it. A change under `opentofu/proxmox/` triggers the OpenTofu Apply workflow
   on `main` and its production approval. The manual Apply workflow targets
   **all** listed stacks, not just Proxmox.

## 6. Join new k3s agents

Repeat one worker at a time. These steps add **agents**, not another k3s
server, and do not rerun the existing server installation.

1. Confirm the new VM is up, has its own hostname and Tailscale identity, and
   is reachable from the CI runner and from other k3s nodes. Verify the
   `k3s-server` Tailscale DNS name and TCP 6443 access. Permit the existing
   Flannel VXLAN node-to-node traffic (UDP 8472) and kubelet/metrics traffic
   (TCP 10250) over the trusted tailnet as required; never expose VXLAN to the
   public internet. Confirm ACLs and host firewalls as well as DNS.
2. Before joining, run **Actions → Install Longhorn Prerequisites**, setting
   `target_hosts` to the new worker's short Tailscale hostname. The workflow
   installs `open-iscsi`, `nfs-common`, and `util-linux` and starts `iscsid`.
   Verify adequate space on the intended Longhorn data disk.
3. Compare the existing server version using `kubectl get nodes -o wide` and
   select a compatible agent version. The current
   `ansible/playbooks/deploy_k3s_worker_tailscale.yml` invokes the k3s install
   script **without pinning a version**. Before running it, update and review
   the automation to add `INSTALL_K3S_VERSION` to the install task's
   `environment`, using the full intended compatible version, for example
   `INSTALL_K3S_VERSION: "v1.34.5+k3s1"` if that is still the server version.
   The workflow has no version input; without this change the install script
   can select a newer release than the server. Do not print or commit the
   server node token.
4. Run **Actions → Add k3s Worker Node (Tailscale)** with `worker_host` set to
   the new worker's short hostname and `server_host` set to `k3s-server`.
   The workflow retrieves the join token from the existing server, writes
   Tailscale node IP and `flannel-iface: tailscale0` settings, and installs the
   agent. It skips installation if a k3s binary already exists; investigate a
   partially installed or previously used VM rather than assuming a rerun
   repairs it.
5. Verify the workflow succeeded, then check:

   ```bash
   kubectl get nodes -o wide
   kubectl get pods -A -o wide
   kubectl get events -A --field-selector type=Warning --sort-by=.lastTimestamp
   ```

   The new node should become `Ready` with its Tailscale address as its
   internal IP. Confirm cross-node pod connectivity and DNS, and inspect
   `sudo systemctl status k3s-agent` and `tailscale status` on the worker if it
   does not. Verify Tailscale is ready before k3s on reboot and test a
   controlled reboot; the current worker playbook does not configure a
   Tailscale readiness dependency.
6. Repeat for the next worker with a distinct hostname, VM ID, and Tailscale
   identity. Do not reuse a retired node name until its Kubernetes and
   Tailscale identity have been deliberately resolved.

## 7. Validate storage and failure domains

1. In Longhorn, confirm each new node and its intended disk are ready,
   schedulable, and have enough capacity. Inspect existing volume health and
   replica placement; adding a node alone does not guarantee replicas move to
   it or become redundant.
2. The current `longhorn-operator` values set the default replica count to
   **1**, and individual StorageClasses and existing volumes can differ.
   Plan replica counts, free capacity, node placement, and migration/rebuilds
   in a separate reviewed GitOps change. Inspect existing volumes individually
   and change their replica counts separately using a reviewed procedure:
   changing defaults does not automatically make existing volumes redundant.
   Confirm replicas actually reside on different **physical** Proxmox hosts,
   not merely different VMs on one host. Do not change replica counts while
   volumes are unhealthy or capacity is insufficient.
3. Verify workload placement and any `local-path` or other node-local PVCs;
   Proxmox clustering and Longhorn do not automatically migrate them. Test
   backups and restores after changes.
4. Test failure and recovery only in a planned window with current backups.
   A three-node Proxmox cluster can retain quorum after one host fails, but
   the current **single k3s server** remains a control-plane single point of
   failure, and availability also depends on storage and workload replicas.

## References

- [Proxmox VE Cluster Manager and join requirements](https://pve.proxmox.com/pve-docs/chapter-pvecm.html)
- [k3s networking and node requirements](https://docs.k3s.io/installation/requirements)
- [k3s version compatibility FAQ](https://docs.k3s.io/faq)
- [Longhorn node and replica scheduling](https://longhorn.io/docs/1.7.2/nodes-and-volumes/nodes/scheduling/)
- [Flux status and troubleshooting](gitops-flux.md#everyday-status-and-troubleshooting)
