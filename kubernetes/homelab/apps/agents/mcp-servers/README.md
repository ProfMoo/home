# Homelab MCP Servers

Flux installs the MCP Lifecycle Operator in its upstream namespace. Each `MCPServer` in `agents` owns a Deployment, Service and NetworkPolicy. Only the gateway and operator verification pods are allowed to connect to the MCP ports. Egress follows cluster defaults.

The existing Cloudflare tunnel and Envoy route forward `https://mcp.drmoo.io/mcp` to agentgateway. The gateway checks `x-api-key` before routing. All gateway key holders can access all enabled targets, including Kubernetes pod logs. The backend skips unavailable targets, so verify all three tool prefixes after rollout.

## Verify Before Switching Clients

1. Check `kubectl -n agents get mcpservers,agentgatewaybackends,httproutes` and inspect conditions. An authenticated server can skip the operator's handshake check.
2. Verify a request without an API key returns 401. With the laptop key supplied through a secret manager, initialize an MCP session and check `tools/list` for Kubernetes, Grafana and Prometheus. Exercise a read on each server.
3. Switch OpenCode to the remote endpoint only after these checks pass. Grafana uses the existing anonymous Viewer role, so some authenticated operations may be unavailable.

## Optional Infrastructure Servers

Register each SOPS-encrypted Secret in its component's `kustomization.yaml` before enabling that component in `app/kustomization.yaml`. Generated HTTP bearer tokens are separate from infrastructure credentials.

- `talos`: `talos-mcp-credentials` needs a `talosconfig` key for the `homelab` context with `os:reader`. The staged server downloads a checksum-pinned Linux amd64 binary from npm at startup.
- `proxmox`: `proxmox-mcp-credentials` needs `PROXMOX_USER`, `PROXMOX_TOKEN_NAME` and `PROXMOX_TOKEN_VALUE` for a dedicated auditor token. Verify the pinned TLS fingerprint before enabling.

## Operator Upgrades

Review the release's conversion and storage migration instructions before changing the pinned version.
