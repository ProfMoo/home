# Physical Disk SMART Monitoring

SMART must run on the physical hosts (Proxmox or TrueNAS) that own the disks. A privileged pod
inside a Talos VM only sees virtual disks, not the underlying drive health.
This app replaces the previously disabled VM-local exporter chart with external
host targets. A locally owned dashboard keeps vendor details in one inventory
table; existing disk alerts remain enabled.

## Architecture

- A GitOps-managed one-off Job bootstraps `pve`, `pve5`, and `pve6` over SSH.
  An enabled CronJob provides weekly Proxmox reconciliation.
- On Proxmox, the host script installs Debian `smartmontools`, `curl`, and CA certificates
  if missing, and a versioned upstream `smartctl_exporter` binary. Downloads are
  checked against the release's SHA-256 manifest before installation.
- On Proxmox, a systemd service runs as root to access physical devices. It polls SMART every
  five minutes, binds only the host's management IP on TCP 9633, starts on boot,
  and restarts on failure. It does not initiate SMART self-tests or modify disks.
- Selectorless Services and EndpointSlices expose those addresses to Prometheus.
  The ServiceMonitor uses EndpointSlice discovery and sets `instance` and
  `storage_node` to the host name, rather than a Talos VM or bootstrap pod.
- TrueNAS installation is independently owned by
  [`truenas-smartctl-setup`](../truenas-smartctl-setup/README.md). This app only
  scrapes its exporter; it does not own TrueNAS API credentials or setup Jobs.
- A GitOps-managed dashboard and PrometheusRules consume these metrics.

## Dashboard And Wear Semantics

The dashboard retains its existing UID and URL but is now stored in
`app/resources/dashboard.json`, delivered through a generated ConfigMap instead
of importing an unmodifiable Grafana.com dashboard. Manufacturer/OEM, model
family, device model, and serial appear only in **Device Inventory**. Other
panels and filters use node/device identities.

The inventory includes Node, Device, Manufacturer / OEM, Device Model, Interface,
Serial Number, and Model Family. Manufacturer/OEM is derived from explicitly
known model patterns, not a guaranteed manufacturer field from every firmware;
unrecognized models remain **Unknown**.

`app/recording-rules.yaml` normalizes endurance behind the dashboard:

- Prefer native `smartctl_device_percentage_used` where available.
- Convert explicit `Percent_Life_Remaining` attribute 245 to percentage consumed.
- Convert normalized attribute 177 for the observed Samsung model and normalized
  attribute 233 for the observed Micron model to percentage consumed.
- Do not invert every `Media_Wearout_Indicator`: the observed WD attribute 230 and
  unknown OEM attribute mappings are not assumed to mean remaining life.

Unsupported drives are counted under **Devices Without Verified Endurance
Mapping**, not silently displayed as 0% wear. Mechanical disks may also lack an
endurance percentage. New model mappings require verification of the exact
attribute, normalization, firmware semantics, and direction before adding them.

The old host-write panel failed because one device reported
`Total_LBAs_Written` under both IDs 233 and 241. The replacement chooses a single
counter per node/device (native bytes first, then ATA ID 241, then 246), with no
ambiguous block-size join. ATA units vary by firmware, so those rows explicitly
say **device-specific units** rather than multiplying by physical sector size
and claiming a potentially incorrect total in bytes.

The release checksum verifies download integrity; it is fetched from the same
upstream as the archive, not an independent signature verification.

## Security And Prerequisites

All cluster resources, including SOPS-encrypted SSH Secrets and one-off
bootstrap Jobs, are managed through GitOps. Do not create live Secrets or Jobs
imperatively, even temporarily. The one-off Job installs exporters on the hosts when
Flux creates it: review the credentials, host targets, and root operations before
merging bootstrap changes. Scrape targets remain down until bootstrap succeeds
and may trigger existing target-down alerts.

### Enabled Reconciliation

The Proxmox CronJob is enabled by default. Missing credentials, untrusted host keys, and
network/install problems should surface as pod events or failed Jobs, not
silently disable reconciliation. Correct the configuration through GitOps and
let the next scheduled run retry, or declare a new one-off Job revision in Git
for an immediate retry.

The separately committed `app/bootstrap-job.yaml` runs when Flux creates it,
without waiting for the weekly schedule. Once installed, the
exporters run continuously under systemd or TrueNAS Apps and start after host reboots; Kubernetes
Jobs are not needed to keep them running.

Repeated runs are idempotent, but still have privileged access and may install a
changed exporter version. Proxmox uses host-side locking; each CronJob forbids
overlapping scheduled Jobs. Do not declare concurrent one-off reconciliations.

Before running it:

1. Allow Proxmox bootstrap pods to reach their management IPs on TCP 22.
2. Allow Prometheus to reach those IPs on TCP 9633. Restrict this port to trusted
   monitoring sources at the host/network firewall: metrics are plaintext and
   unauthenticated. This app does not change host firewall rules.
3. Allow bootstrap pods to reach Alpine package mirrors. Proxmox hosts need Debian
   package repositories and GitHub release downloads.
4. Provision a dedicated root SSH key on each Proxmox host. Limit its authorized key to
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

## TrueNAS SMART App

The `truenas` scrape target is `192.168.1.26`. Its Service, EndpointSlice, and
monitoring remain here. Installation, Apps pool selection, API credentials, TLS
trust, and setup execution belong exclusively to the independent
[`truenas-smartctl-setup` Flux app](../truenas-smartctl-setup/README.md).

Neither app depends on the other's reconciliation. Until the exporter is
installed, its scrape target is down; setup failures must not block monitoring.

## Proxmox SSH Credentials

Run these setup commands yourself; they create credentials and authorize root SSH
access on the hosts. No private key should be pasted into chat or committed in
plaintext.

### 1. Generate A Dedicated Automation Key

On your workstation, outside the repository:

```bash
umask 077
KEY_DIR="$HOME/.ssh/proxmox-smartctl-bootstrap"
mkdir -p "$KEY_DIR"
chmod 700 "$KEY_DIR"
if [ ! -e "$KEY_DIR/id_ed25519" ]; then
  ssh-keygen -t ed25519 -N '' -C smartctl-exporter-bootstrap \
    -f "$KEY_DIR/id_ed25519"
fi
```

The empty passphrase is intentional: the Job cannot answer passphrase prompts.
Protect the key directory and Kubernetes Secret accordingly. Do not overwrite an
existing key: its public key may already be authorized on the hosts.

### 2. Choose Direct SSH Or The Debug-Pod Route

If your workstation can reach the management IPs directly:

```bash
SSH_ROUTE="ProxyCommand=none"
```

If, as in this homelab's recovery workflow, only a Kubernetes diagnostic container
can reach that network, use an existing running netshoot container for transport.
Do not create diagnostic pods or ephemeral containers imperatively for this
setup; if none exists, declare a diagnostic workload through GitOps first.
Set its actual namespace, pod name, and running container name:

```bash
DEBUG_NAMESPACE=observability
DEBUG_POD=silence-operator-654c555d57-png4v
DEBUG_CONTAINER=debugger-kc6nf
SSH_ROUTE="ProxyCommand=kubectl -n $DEBUG_NAMESPACE exec -i $DEBUG_POD -c $DEBUG_CONTAINER -- nc %h %p"
```

Replace the example pod/container names if they changed. The proxy transports SSH
through netshoot; the dedicated private key stays on your workstation until it
is encrypted for the GitOps-managed Kubernetes Secret. Do not copy it into the
debug container.

### 3. Verify And Save Host Keys

Collect **candidate** public host keys using one of these routes. For direct
workstation access:

```bash
ssh-keyscan -T 10 -t ed25519 \
  192.168.1.64 192.168.1.48 192.168.1.77 >"$KEY_DIR/known_hosts.candidate"
```

Or through the running debug container:

```bash
kubectl -n "$DEBUG_NAMESPACE" exec "$DEBUG_POD" -c "$DEBUG_CONTAINER" -- \
  ssh-keyscan -T 10 -t ed25519 \
  192.168.1.64 192.168.1.48 192.168.1.77 >"$KEY_DIR/known_hosts.candidate"
```

Display the candidate fingerprints:

```bash
ssh-keygen -lf "$KEY_DIR/known_hosts.candidate"
```

Independently open each Proxmox host's trusted console and run:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Match each fingerprint to its IP: `pve` = `192.168.1.64`, `pve5` =
`192.168.1.48`, and `pve6` = `192.168.1.77`. Only after all three match:

```bash
mv "$KEY_DIR/known_hosts.candidate" "$KEY_DIR/known_hosts"
```

If a scan omitted a host or a fingerprint differs, stop and investigate. A scan
alone does not authenticate the server.

### 4. Authorize The Public Key

This requires existing root access, such as your current SSH key or root password.
On the three Proxmox hosts, this appends a restricted public key without replacing
other authorized keys:

```bash
for HOST in 192.168.1.64 192.168.1.48 192.168.1.77; do
  printf 'restrict %s\n' "$(cat "$KEY_DIR/id_ed25519.pub")" |
    ssh -o "$SSH_ROUTE" \
      -o StrictHostKeyChecking=yes \
      -o "UserKnownHostsFile=$KEY_DIR/known_hosts" "root@$HOST" '
        set -eu
        umask 077
        mkdir -p /root/.ssh
        chmod 700 /root/.ssh
        touch /root/.ssh/authorized_keys
        chmod 600 /root/.ssh/authorized_keys
        IFS= read -r key
        if ! grep -qxF "$key" /root/.ssh/authorized_keys; then
          printf "\n%s\n" "$key" >> /root/.ssh/authorized_keys
        fi
      '
done
```

`restrict` disables forwarding and PTY allocation, but still allows the root
commands required for installation. Add a `from="..."` restriction if you know the
actual bootstrap-pod egress addresses as seen by Proxmox; do not assume pod IPs
survive network masquerading.

Confirm that this dedicated key works noninteractively:

```bash
for HOST in 192.168.1.64 192.168.1.48 192.168.1.77; do
  ssh -o "$SSH_ROUTE" -o BatchMode=yes -o IdentitiesOnly=yes \
    -o StrictHostKeyChecking=yes \
    -o "UserKnownHostsFile=$KEY_DIR/known_hosts" \
    -i "$KEY_DIR/id_ed25519" "root@$HOST" true
done
```

A successful proxy test proves reachability from the debug pod, not necessarily
the bootstrap Job or Prometheus; their network/firewall access must also work.

### 5. Commit The SOPS-Encrypted SSH Secret

Create `smartctl-exporter-bootstrap-ssh` in `observability` with:

- `id_ed25519`: the dedicated private key.
- `known_hosts`: verified SSH host entries for all three Proxmox management IPs.

The encrypted manifest is `app/bootstrap-ssh.secret.sops.yaml`, registered in
`app/kustomization.yaml`. Flux decrypts and creates/adopts the Secret. Never
create a live Secret first to get bootstrap working.

For credential rotation or initial provisioning, generate a manifest entirely
client-side. From the repository root, write plaintext only to the protected key
directory, then encrypt to the repository:

```bash
kubectl -n observability create secret generic smartctl-exporter-bootstrap-ssh \
  --from-file=id_ed25519="$KEY_DIR/id_ed25519" \
  --from-file=known_hosts="$KEY_DIR/known_hosts" \
  --dry-run=client -o yaml >"$KEY_DIR/secret.yaml"

SECRET_PATH=kubernetes/homelab/apps/observability/smartctl-exporter/app/bootstrap-ssh.secret.sops.yaml
sops --config /dev/null --encrypt --input-type yaml --output-type yaml \
  --encrypted-regex '^(data|stringData)$' \
  --age age1jzax78wrm0emunjs6gev7ahxzlzuazd3j6fwql2q532ymnsm8qvqtps9te \
  "$KEY_DIR/secret.yaml" >"$SECRET_PATH"
```

The age recipient above is the Kubernetes deploy-time recipient from `.sops.yaml`;
update it if the repository's recipient changes. `--config /dev/null` bypasses
path-based creation rules, which do not match plaintext outside the repository.
The explicit recipient and encryption regex preserve the deploy-time encryption
policy and work with the locally installed SOPS 3.8.1.

Keep `./bootstrap-ssh.secret.sops.yaml` registered under `resources` in
`app/kustomization.yaml`, commit only the encrypted file and reference, and wait
for Flux reconciliation. The `kubectl create` command above is a client-side dry
run only: it must never be piped to `kubectl apply`. Remove the extra plaintext
`secret.yaml` from the key directory after successful encryption; retain your
private key securely.

The SSH client uses strict host-key checking, key-only authentication, and
connection/keepalive timeouts. The pod has no Kubernetes API token, host mounts,
or privileged mode. Its root user is only needed for installing the ephemeral
Alpine SSH client; host operations happen through the explicitly supplied key.

## Bootstrap And Verification

The checked-in `app/bootstrap-job.yaml` declares
`smartctl-exporter-bootstrap-r3`. Flux creates it alongside the encrypted Secret
and script ConfigMap; Kubernetes starts the pod when its dependencies are
available. No imperative Job creation is required or permitted.

After merging and normal Flux reconciliation, inspect the rollout:

```bash
JOB=smartctl-exporter-bootstrap-r3
kubectl -n observability get kustomization smartctl-exporter
kubectl -n observability get secret smartctl-exporter-bootstrap-ssh -o name
kubectl -n observability get job "$JOB"
kubectl -n observability logs -f "job/$JOB" --pod-running-timeout=5m
kubectl -n observability wait --for=condition=complete "job/$JOB" --timeout=30m
```

Re-running is idempotent: existing packages and versioned binaries are reused;
the service restarts only when its unit changes. Host-side locking rejects
concurrent installs, and binaries/units are replaced atomically so interrupted
copies are not mistaken for complete installations. A failed host does not prevent
attempting the remaining hosts, but the overall Job fails if any host fails.
Partial success is not rolled back. Job retries are disabled to avoid automatic
repetition of root operations. Do not declare concurrent bootstrap Jobs.
An existing unmanaged `/etc/systemd/system/smartctl-exporter.service` is rejected
rather than overwritten.

If the Job fails, inspect it before trying again:

```bash
kubectl -n observability describe job "$JOB"
kubectl -n observability get pods -l "job-name=$JOB"
kubectl -n observability logs "job/$JOB" --pod-running-timeout=5m
```

Missing Secret errors mean step 5 is incomplete. Host-key errors mean the verified
`known_hosts` entries do not match the contacted servers. Authentication errors
mean the dedicated key is not authorized or a source restriction does not match.
Connection timeouts require checking routing/firewalls. Alpine package-mirror DNS
or HTTPS failures happen before SSH starts and require fixing pod egress/DNS.
After resolving the cause, increment the revision in `metadata.name` in
`app/bootstrap-job.yaml` (for example, `r3` to `r4`) and commit the change. Flux
prunes the old Job and creates the new one. Do not delete or recreate Jobs
imperatively. Script or Secret changes alone do not rerun a completed Job.

The Job's force annotation allows Flux to replace immutable template changes
through GitOps. Keep its pod template aligned with the CronJob's job template,
including exporter version and container image. Do not add a TTL to the one-off
Job: automatic deletion of a still-declared Job would make Flux recreate it and
repeat root operations.

Weekly reconciliation is enabled with `spec.suspend: false` in
`app/bootstrap-cronjob.yaml`. To upgrade the exporter, update `EXPORTER_VERSION`
in both Job templates; the service switches to the new versioned binary.

The configured schedule is Sunday at 04:00 in the controller's timezone; there is
no explicit `spec.timeZone`. For deliberate maintenance only, suspend it through
GitOps; missing configuration is not a reason to suspend it. Suspension does not
stop installed exporters or their metrics. Re-enabling a suspended CronJob can
cause missed schedules to run immediately.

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

Check all four target instances and compare drive models/serials with the actual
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

For eventual TrueNAS removal, delete its Service and EndpointSlice through
GitOps to stop scraping. This does not affect the separately managed setup app
or uninstall anything on TrueNAS. Follow the
[`truenas-smartctl-setup` removal guidance](../truenas-smartctl-setup/README.md#removal)
to stop setup reconciliation or intentionally uninstall its managed App.
