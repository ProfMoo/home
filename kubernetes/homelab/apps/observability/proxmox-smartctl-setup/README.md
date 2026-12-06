# Proxmox SMART Setup

Flux app installs and reconciles `smartctl_exporter` on `pve`, `pve5`, and `pve6`
over SSH. Physical hosts own the disks; Talos VMs cannot expose their SMART health.
Scraping, dashboards, and alerts belong to [`smartctl-exporter`](../smartctl-exporter/README.md);
TrueNAS setup belongs to [`truenas-smartctl-setup`](../truenas-smartctl-setup/README.md).

**This should likely become an Ansible job or use another framework native to
host configuration and script orchestration.** Kubernetes Jobs are the current
GitOps execution mechanism, not an ideal long-term host configuration framework.

## Configuration

- `app/resources/targets`: Proxmox names and management IPs.
- `app/resources/bootstrap.sh`: SSH orchestration; attempts every host and fails if any fail.
- `app/resources/install.sh`: installs missing Debian prerequisites and a checksum-verified,
  versioned exporter binary; manages root `smartctl-exporter.service`.
- `app/ssh.secret.sops.yaml`: encrypted `smartctl-exporter-bootstrap-ssh` Secret,
  containing `id_ed25519` and independently verified `known_hosts`.
- `app/job.yaml`: immediate `proxmox-smartctl-setup-r2` Job.
- `app/cronjob.yaml`: enabled Sunday 04:00 reconciliation, controller timezone.

Use a dedicated restricted root SSH key; never commit plaintext credentials.
Manage Secrets and Jobs through SOPS/GitOps only, never imperative live creation.
Allow setup pods TCP 22 to hosts and access to Alpine mirrors; hosts need Debian
repositories and GitHub downloads. Restrict unauthenticated TCP 9633 to monitoring.

## Operation

Repeated installs reuse existing packages/binaries and restart only changed units.
Host locking prevents concurrent installs; unmanaged exporter services are refused.
The exporter polls every five minutes and survives Kubernetes outages via systemd.
It does not initiate self-tests or modify disks. Verify controller passthrough
and physical drive inventory before relying on SMART alerts.

```bash
kubectl -n observability get kustomization proxmox-smartctl-setup
kubectl -n observability logs job/proxmox-smartctl-setup-r2 --pod-running-timeout=5m
kubectl -n observability wait --for=condition=complete job/proxmox-smartctl-setup-r2 --timeout=30m
```

For immediate retries, increment the Job name revision in Git. Script/Secret
updates alone do not rerun completed Jobs. Keep Job/CronJob templates aligned;
update `EXPORTER_VERSION` in both for upgrades. Do not add a Job TTL or declare
concurrent one-off runs. Missing credentials/network failures must remain visible.

Removing this app stops reconciliation, not installed services or scraping.
Uninstall requires a separately reviewed GitOps cleanup Job; preserve shared
packages and unrelated host configuration. Suspending schedules does not stop running Jobs.
