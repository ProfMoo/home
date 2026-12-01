# Proxmox SMART Monitoring

SMART must run on the Proxmox hosts that own the physical disks. A privileged pod
inside a Talos VM only sees virtual disks, not the underlying drive health.
This app replaces the previously disabled VM-local exporter chart with external
host targets, while retaining the existing dashboard and disk alerts.

## Architecture

- A suspended Kubernetes CronJob bootstraps `pve`, `pve5`, and `pve6` over SSH.
- The host script installs Debian `smartmontools`, `curl`, and CA certificates
  if missing, and a versioned upstream `smartctl_exporter` binary. Downloads are
  checked against the release's SHA-256 manifest before installation.
- A systemd service runs as root to access physical devices. It polls SMART every
  five minutes, binds only the host's management IP on TCP 9633, starts on boot,
  and restarts on failure. It does not initiate SMART self-tests or modify disks.
- Selectorless Services and EndpointSlices expose those addresses to Prometheus.
  The ServiceMonitor uses EndpointSlice discovery and sets `instance` and
  `proxmox_node` to the host name, rather than a Talos VM or bootstrap pod.
- Existing Grafana dashboard 22604 and PrometheusRules consume these metrics.

The release checksum verifies download integrity; it is fetched from the same
upstream as the archive, not an independent signature verification.

## Security And Prerequisites

The CronJob is **suspended by default**. Merging does not install software on
Proxmox or require an SSH Secret to exist. Scrape targets will be down until
bootstrap succeeds and may trigger existing target-down alerts.

Before running it:

1. Allow bootstrap pods to reach the three management IPs on TCP 22.
2. Allow Prometheus to reach those IPs on TCP 9633. Restrict this port to trusted
   monitoring sources at the host/network firewall: metrics are plaintext and
   unauthenticated. This app does not change Proxmox firewall rules.
3. Allow the bootstrap pod to reach Alpine package mirrors. Hosts need Debian
   package repositories and GitHub release downloads over HTTPS.
4. Provision a dedicated root SSH key on each host. Limit its authorized key to
   trusted cluster source addresses where possible and disable forwarding, agent
   forwarding, X11 forwarding, and PTY allocation (`restrict`). The job does not
   need interactive access. This key can execute root commands: protect it
   accordingly and do not reuse personal keys.
5. Verify host fingerprints through an independent trusted channel. Do not
   blindly trust `ssh-keyscan` output.

SMART passthrough depends on the storage controller. RAID controllers may require
explicit `--smartctl.device` arguments and controller-specific device types.
Automatic discovery is the initial configuration; verify that all intended
physical drives appear before relying on the alerts.

## Credentials

Create `smartctl-exporter-bootstrap-ssh` in `observability` containing:

- `id_ed25519`: the dedicated private key.
- `known_hosts`: verified SSH host entries for all three management IPs.

For example, using existing local credential files:

```bash
kubectl -n observability create secret generic smartctl-exporter-bootstrap-ssh \
  --from-file=id_ed25519=/secure/path/id_ed25519 \
  --from-file=known_hosts=/secure/path/known_hosts
```

For GitOps-managed credentials, generate a Secret manifest locally, encrypt its
`data` with SOPS, name it `bootstrap-ssh.secret.sops.yaml`, and register it in
`app/kustomization.yaml`. Never commit plaintext credentials.

The SSH client uses strict host-key checking, key-only authentication, and
connection/keepalive timeouts. The pod has no Kubernetes API token, host mounts,
or privileged mode. Its root user is only needed for installing the ephemeral
Alpine SSH client; host operations happen through the explicitly supplied key.

## Bootstrap And Verification

After Flux deploys the manifests and credentials are available, create a one-off
Job from the suspended CronJob. This deliberately installs software on live hosts:

```bash
JOB="smartctl-exporter-bootstrap-$(date +%s)"
kubectl -n observability create job "$JOB" \
  --from=cronjob/smartctl-exporter-bootstrap
kubectl -n observability logs -f "job/$JOB"
kubectl -n observability wait --for=condition=complete "job/$JOB" --timeout=30m
```

Re-running is idempotent: existing packages and versioned binaries are reused;
the service restarts only when its unit changes. Host-side locking rejects
concurrent installs, and binaries/units are replaced atomically so interrupted
copies are not mistaken for complete installations. A failed host does not prevent
attempting the remaining hosts, but the overall Job fails if any host fails.
Partial success is not rolled back. Job retries are disabled to avoid automatic
repetition of root operations. Do not start concurrent manual bootstrap Jobs.
An existing unmanaged `/etc/systemd/system/smartctl-exporter.service` is rejected
rather than overwritten.

To enable weekly reconciliation, change `spec.suspend` to `false` in
`app/bootstrap-cronjob.yaml` through GitOps. To upgrade the exporter, update
`EXPORTER_VERSION`; the service switches to the new versioned binary.

On each Proxmox host:

```bash
systemctl status smartctl-exporter
journalctl -u smartctl-exporter --since "10 minutes ago"
smartctl --scan-open
```

In Prometheus, check:

```promql
up{job=~".*smartctl-exporter.*"}
smartctl_device_smart_status
```

Check all three target instances and compare drive models/serials with the actual
host inventory. A successful metrics HTTP response alone does not prove that
SMART works through every controller.

## Local Validation

Render the manifests and check formatting without accessing the live cluster:

```bash
kustomize build kubernetes/homelab/apps/observability/smartctl-exporter/app
task l:lint-yaml
task l:lint-shell
task l:lint-markdown
```

The isolated installer test downloads the real release, verifies its checksum,
starts the exporter without host devices, and checks HTTP metrics, idempotence,
concurrent-install/unmanaged-unit rejection, invalid-input/checksum rejection,
and SSH failure handling. Systemd and SSH are mocked; failure tests also inject
package/download stubs. Run from the repository root:

```bash
APP="$PWD/kubernetes/homelab/apps/observability/smartctl-exporter"
docker run --rm \
  --mount "type=bind,src=$APP/app/resources,dst=/scripts,readonly" \
  --mount "type=bind,src=$APP/tests,dst=/tests,readonly" \
  debian:bookworm-slim bash /tests/verify-in-container.sh
```

This test requires network access and does not validate real hardware/controller
support, actual systemd sandboxing, management-network routing, or live scraping.

## Scope And Removal

SMART reports hardware health. It does **not** detect LVM thin-pool exhaustion;
monitor pool data/metadata capacity separately. Installing `smartmontools` may
also activate Debian's packaged `smartmontools`/`smartd` service according to its
existing configuration; this script does not configure that service.

Removing Kubernetes resources does not uninstall host packages or services.
For intentional host rollback, first suspend reconciliation, then stop/disable
`smartctl-exporter.service` and remove its managed unit/version directory on each
host. Leave shared packages and unrelated host configuration intact. A suspended
CronJob does not stop an already running Job.
