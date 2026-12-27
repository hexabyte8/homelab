# GitOps Homelab Documentation

Welcome to my homelab docs. This covers the k3s cluster running on self-hosted Proxmox, managed via GitOps
with Flux CD.

## Cluster overview

| Component   | Details                                                                                         |
| ----------- | ----------------------------------------------------------------------------------------------- |
| Hypervisor  | Proxmox                                                                                         |
| k3s version | v1.34.x                                                                                         |
| Nodes       | 1 k3s server + 1 agent; expansion is planned                                                   |
| Networking  | Flannel (VXLAN) + Tailscale operator                                                            |
| Storage     | Longhorn (distributed)                                                                          |
| GitOps      | Flux CD                                                                                         |
| Ingress     | Traefik (Cloudflare Tunnel `*.example.com`) + Tailscale operator (`*.daggertooth-scala.ts.net`) |
| TLS         | cert-manager + Let's Encrypt (Cloudflare path); Tailscale (Tailscale path)                      |

For routine Flux commands, see [GitOps with Flux CD](gitops-flux.md#everyday-status-and-troubleshooting).
For adding two Proxmox hosts and k3s workers, see the
[Proxmox cluster expansion runbook](proxmox-cluster-expansion.md).
