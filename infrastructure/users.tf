resource "proxmox_virtual_environment_user" "mcp" {
  user_id = "mcp@pve"
  comment = "Read-only access for the Proxmox MCP server"
  enabled = true

  acl {
    path      = "/"
    role_id   = "PVEAuditor"
    propagate = true
  }
}

resource "proxmox_virtual_environment_user_token" "mcp" {
  user_id               = proxmox_virtual_environment_user.mcp.user_id
  token_name            = "agentgateway"
  privileges_separation = true
}

# Separated tokens need their own grants, bounded by the user's permissions.
resource "proxmox_virtual_environment_acl" "mcp_token" {
  token_id  = proxmox_virtual_environment_user_token.mcp.id
  path      = "/"
  role_id   = "PVEAuditor"
  propagate = true
}

output "proxmox_mcp_credentials" {
  description = "Fields for the SOPS-encrypted proxmox-mcp-credentials Secret."
  sensitive   = true
  value = {
    PROXMOX_USER        = proxmox_virtual_environment_user.mcp.user_id
    PROXMOX_TOKEN_NAME  = proxmox_virtual_environment_user_token.mcp.token_name
    PROXMOX_TOKEN_VALUE = trimprefix(proxmox_virtual_environment_user_token.mcp.value, "${proxmox_virtual_environment_user_token.mcp.id}=")
  }
}
