# Homelab MCP Servers

Flux installs the MCP Lifecycle Operator in its upstream namespace. Each `MCPServer` in `agents` owns a Deployment, Service and NetworkPolicy. Only the gateway and operator verification pods are allowed to connect to the MCP ports. Egress follows cluster defaults.

The existing Cloudflare tunnel and Envoy route forward `https://mcp.drmoo.io/mcp` to agentgateway. The gateway checks `x-api-key` before routing. All gateway key holders can access all enabled targets, including Kubernetes pod logs. The backend skips unavailable targets, so verify each tool prefix after rollout.

## Verify Before Switching Clients

1. Check `kubectl -n agents get mcpservers,agentgatewaybackends,httproutes` and inspect conditions. An authenticated server can skip the operator's handshake check.
2. Verify a request without an API key returns 401. With the laptop key supplied through a secret manager, initialize an MCP session and check `tools/list` for Kubernetes, Grafana, Prometheus, Talos and Proxmox. Exercise a read on each server.
3. Switch OpenCode to the remote endpoint only after these checks pass. Grafana uses the existing anonymous Viewer role, so some authenticated operations may be unavailable.

## Talos Rollout

Talos v1.13 shares one role list across allowed namespaces. Tuppr needs `os:admin` in `system-upgrade`, so keep the `agents-talos-reader` policy and binding in place whenever `agents` is allowed. Admission only checks new requests and updates.

1. Reconcile the Kubernetes changes through Flux first. The MCP pod may wait for the Talos Secret.
2. Confirm `kubectl -n agents get serviceaccounts.talos.dev -o custom-columns='NAME:.metadata.name,ROLES:.spec.roles'` shows only `talos-mcp-credentials` with `[os:reader]`. Check the following non-persistent admission test. Proceed only if `agents-talos-reader` explicitly denies it:

   ```sh
   kubectl -n agents patch serviceaccounts.talos.dev talos-mcp-credentials \
     --dry-run=server --type=merge -p '{"spec":{"roles":["os:admin"]}}'
   ```

3. Review `tofu plan` in `infrastructure/`, apply the reviewed changes and run `./create_talos_node_configs`. From the repo root, review `task t:apply-dry-run` before rolling out the control-plane configs.
4. Talos writes the `config` key in Secret `talos-mcp-credentials`. Reloader restarts the server on rotation. The server downloads a checksum-pinned Linux amd64 binary from npm at startup. Check pod readiness and call `talos_version` through the gateway before switching clients.

The admission guard lives alongside the `agents` namespace so disabling the MCP component leaves enforcement intact. Remove `agents` from every control plane's allowlist before removing the guard.

## Proxmox Credentials

`infrastructure/users.tf` manages the `mcp@pve` auditor and its privilege-separated token. After rotation, refresh `app/proxmox/credentials.secret.sops.yaml` from the sensitive `proxmox_mcp_credentials` output. Pass only the token UUID as `PROXMOX_TOKEN_VALUE`. Encrypt before writing to disk. Reloader restarts the server when Flux updates the Secret. Verify the pinned TLS fingerprint after Proxmox certificate changes.

## Operator Upgrades

Review the release's conversion and storage migration instructions before changing the pinned version.
