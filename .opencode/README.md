# Homelab MCP Servers

Project MCP configuration lives in [`../opencode.json`](../opencode.json).
Both infrastructure servers start in native read-only mode. OpenCode permissions
also deny their tools by default and allow only read operations.

## Proxmox

- Upstream: <https://github.com/ry-ops/proxmox-mcp-server>
- Version: v3.1.1, pinned to commit `370442e5a0c2c37e96972a8edb0a3d5ee55abb96`.
- Runtime: `uvx` installs directly from upstream; the similarly named PyPI package
  belongs to a different project.
- Target: `https://192.168.1.64:8006`, matching `infrastructure/providers.tf`.
- Authentication: environment variables; no credentials are stored in Git.

Create a dedicated API token with the `PVEAuditor` role on `/`, propagated to
children. If privilege separation is enabled, both the user and token need the
appropriate read-only permissions. Do not reuse the infrastructure admin token.

Before supplying credentials, independently verify the certificate fingerprint
in `opencode.json` against the node's **System > Certificates** page. The configured
fingerprint was observed over the network on 2026-12-05; this is trust on first use,
not independent identity verification. Certificate renewal requires updating it.

Provide these variables to the environment running the OpenCode service:

```sh
export PROXMOX_USER='mcp@pve'
export PROXMOX_TOKEN_NAME='readonly'
read -rs 'PROXMOX_TOKEN_VALUE?Proxmox API token secret: '
export PROXMOX_TOKEN_VALUE
```

The example secret prompt uses zsh. Do not put the secret in shell history or
commit it. Password authentication and automatic `.env` loading are disabled.
Without the three variables, the Proxmox MCP server cannot connect.

## Talos

- Upstream: <https://github.com/Nosmoht/talos-mcp-server>
- Runtime: `npx -y talos-mcp@4.0.1`.
- Credentials: `/Users/drmoo/.talos/config`, context `homelab`.
- Endpoints: `192.168.8.20`, `192.168.8.24`, `192.168.8.22`.
- Allowed targets: the six node addresses declared in `infrastructure/main.tf`.
- Mutating tools and maintenance-mode access are disabled.

The existing talosconfig is used without copying credentials into the repository.
For credential-level least privilege, use a separate `os:reader` talosconfig and
update `TALOSCONFIG` in `opencode.json`. Some read operations, such as etcd
inspection, require a higher Talos role and may fail with reader-only credentials.

## Validation

OpenCode watches project configuration and reloads it automatically. Use `/reload`
to force a reload, then check `/mcps` or `opencode mcp list`. Proxmox remains
unavailable until its credential environment variables are provided.
