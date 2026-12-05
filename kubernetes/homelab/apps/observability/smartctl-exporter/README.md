# Physical Disk SMART Monitoring

SMART must run on the physical hosts (Proxmox or TrueNAS) that own the disks. A privileged pod
inside a Talos VM only sees virtual disks, not the underlying drive health.
This app replaces the previously disabled VM-local exporter chart with external
host targets. A locally owned dashboard keeps vendor details in one inventory
table; existing disk alerts remain enabled.

## Architecture

- A GitOps-managed one-off Job bootstraps `pve`, `pve5`, and `pve6` over SSH.
  A separate API-only Job configures TrueNAS. Both have enabled weekly CronJobs.
- On Proxmox, the host script installs Debian `smartmontools`, `curl`, and CA certificates
  if missing, and a versioned upstream `smartctl_exporter` binary. Downloads are
  checked against the release's SHA-256 manifest before installation.
- On Proxmox, a systemd service runs as root to access physical devices. It polls SMART every
  five minutes, binds only the host's management IP on TCP 9633, starts on boot,
  and restarts on failure. It does not initiate SMART self-tests or modify disks.
- Selectorless Services and EndpointSlices expose those addresses to Prometheus.
  The ServiceMonitor uses EndpointSlice discovery and sets `instance` and
  `storage_node` to the host name, rather than a Talos VM or bootstrap pod.
- On TrueNAS 25.04, its supported API creates a small custom Docker App containing both
  `smartctl` and its exporter. No apt packages, boot-environment files, or systemd
  services are installed on the appliance. Only detailed SMART metrics are added;
  there is no Graphite bridge or general TrueNAS reporting stack.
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

All cluster resources, including SOPS-encrypted SSH/API Secrets and one-off
bootstrap Jobs, are managed through GitOps. Do not create live Secrets or Jobs
imperatively, even temporarily. The one-off Job installs exporters on the hosts when
Flux creates it: review the credentials, host targets, and root operations before
merging bootstrap changes. Scrape targets remain down until bootstrap succeeds
and may trigger existing target-down alerts.

### Enabled Reconciliation

Both CronJobs are enabled by default. Missing credentials, untrusted host keys/TLS certificates, and
network/install problems should surface as pod events or failed Jobs, not
silently disable reconciliation. Correct the configuration through GitOps and
let the next scheduled run retry, or declare a new one-off Job revision in Git
for an immediate retry.

The separately committed `app/bootstrap-job.yaml` and `app/truenas-job.yaml` run when Flux creates them,
without waiting for the weekly schedule. Once installed, the
exporters run continuously under systemd or TrueNAS Apps and start after host reboots; Kubernetes
Jobs are not needed to keep them running.

Repeated runs are idempotent, but still have privileged access and may install a
changed exporter version. Proxmox uses host-side locking; each CronJob forbids
overlapping scheduled Jobs. Do not declare concurrent one-off reconciliations.

Before running it:

1. Allow bootstrap pods to reach Proxmox management IPs on TCP 22 and TrueNAS on
   TCP 443. TrueNAS does not need SSH enabled.
2. Allow Prometheus to reach those IPs on TCP 9633. Restrict this port to trusted
   monitoring sources at the host/network firewall: metrics are plaintext and
   unauthenticated. This app does not change host firewall rules.
3. Allow bootstrap pods to reach Alpine package mirrors. Proxmox hosts need Debian
   package repositories and GitHub release downloads; TrueNAS needs to pull the
   exporter image from `quay.io`.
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

The `truenas` scrape target is `192.168.1.26`, running TrueNAS 25.04.1.
It is deliberately absent from `resources/targets`, which remains a Proxmox-only
SSH inventory. No TrueNAS SSH user, authorized key, sudo, terminal commands,
package installation, or custom host services are required.

Configuration worth reviewing in Git:

- `resources/truenas-compose.json`: image/version, ports, device mounts, ownership
  marker, and restart policy for the managed custom App.
- `resources/truenas-settings.json`: approved existing Apps pool, `vault`.
- `resources/reconcile-truenas.py`: small idempotent API reconciler.
- `truenas-api.secret.sops.yaml`: SOPS-encrypted key and its owner username.
- `truenas-job.yaml` and `truenas-cronjob.yaml`: initial execution and Sunday 04:15
  reconciliation. These are independent of Proxmox bootstrap failures.

The client uses TrueNAS 25.04's JSON-RPC 2.0 WebSocket endpoint
`wss://truenas.internal.drmoo.io/api/current`. It authenticates with
`auth.login_ex` using `API_KEY_PLAIN`, the API key, and its owning username.
The configured owner is `root`; that is an API identity, not an SSH login.

API references: [JSON-RPC](https://api.truenas.com/v25.04/jsonrpc.html),
[API-key login](https://api.truenas.com/v25.04/api_methods_auth.login_ex.html),
[custom App creation](https://api.truenas.com/v25.04/api_methods_app.create.html),
[App updates](https://api.truenas.com/v25.04/api_methods_app.update.html), and
[Apps pool selection](https://api.truenas.com/v25.04/api_methods_docker.update.html).

Supported API operations are `docker.config`, `pool.query`, `docker.update`,
`app.query`, `app.config`, `app.create`, `app.update`, and `app.start`. TrueNAS
accepts Compose configuration through `custom_compose_config` and manages it as
an App visible in its GUI. The exporter image bundles `smartctl`.

### Apps Storage

The operator explicitly approved **vault** as the Apps pool. The reconciler:

1. Reuses `vault` if it is already selected.
2. If no Apps pool is selected, verifies that existing pool `vault` is ONLINE,
   then calls `docker.update` to select it.
3. Refuses to migrate Apps if another pool is already selected.

This enables TrueNAS's Docker Apps system and creates its managed `ix-apps`
dataset on the existing pool. It does **not** create/wipe a pool, remove existing
datasets, or alter unrelated Docker settings. Images and metadata consume space
there; the exporter itself does not require a persistent data volume.

### API Credentials And TLS

The API key is encrypted with SOPS and registered in Kustomize. Flux alone creates
the Secret. Do not create/apply live Secrets or paste API keys into Git, logs,
arguments, or the Compose document. Authentication needs the key owner's username,
even though SSH is not involved.

The key's account needs Apps read/write and Docker read/write permissions, plus
pool/system read access. The current operator-supplied key belongs to `root` and
is therefore highly privileged; protect it accordingly.

TrueNAS currently uses a self-signed certificate. The operator-approved
certificate SHA-256 pin is stored as the public `truenas-tls.sha256` ConfigMap
literal in `app/kustomization.yaml`. The client compares the exact peer
certificate **before sending credentials** and fails on a mismatch. It never
falls back to unpinned insecure TLS or plaintext `ws://`.

Alternatively, clear the pin, use a correctly named trusted certificate, and
optionally add its CA as `ca.crt` in the encrypted API Secret. Normal CA/hostname
verification is used when the pin is empty. Certificate renewal changes the pin:
verify the new certificate through a trusted channel and update it in Git.

For key rotation, generate a new key through TrueNAS's supported GUI/account
settings, and write it only to a protected location outside the repository:

```bash
umask 077
API_DIR="$HOME/.config/home-secrets/truenas-smartctl"
mkdir -p "$API_DIR"
chmod 700 "$API_DIR"
printf '%s' root >"$API_DIR/username"
python3 -c 'from getpass import getpass; from pathlib import Path; import sys; Path(sys.argv[1]).write_text(getpass("TrueNAS API key: "))' "$API_DIR/api_key"
chmod 600 "$API_DIR/username" "$API_DIR/api_key"

kubectl -n observability create secret generic smartctl-exporter-truenas-api \
  --from-file=username="$API_DIR/username" \
  --from-file=api_key="$API_DIR/api_key" \
  --dry-run=client -o yaml >"$API_DIR/secret.yaml"

API_SECRET=kubernetes/homelab/apps/observability/smartctl-exporter/app/truenas-api.secret.sops.yaml
sops --config /dev/null --encrypt --input-type yaml --output-type yaml \
  --encrypted-regex '^(data|stringData)$' \
  --age age1jzax78wrm0emunjs6gev7ahxzlzuazd3j6fwql2q532ymnsm8qvqtps9te \
  "$API_DIR/secret.yaml" >"$API_SECRET"
```

Commit only the encrypted manifest. Securely remove unnecessary local plaintext
copies after successful encryption, and never pipe the client-side dry run into
a live apply command. Increment the TrueNAS Job revision for an immediate
GitOps-managed retry after rotation, or wait for its enabled schedule.

### Safety And Verification

The container runs as root with privileged device access and read-only `/dev`
and `/run/udev` mounts. This is powerful access to every host disk even though
only SMART read commands are intended; it does not provide hardware-enforced
read-only ioctl access. Restrict the unauthenticated metrics port to trusted
monitoring sources.

App configuration is compared before updates; unchanged running Apps are not
restarted. An ownership label prevents replacing an unrelated existing App with
the same name. Only TrueNAS 25.04 is accepted. Missing credentials, certificate
mismatches, an unavailable pool, API failures, or failed metrics checks fail the
Job visibly without affecting the separate Proxmox Job.

The client waits for final API method responses, ignoring progress notifications,
then checks that the App is RUNNING and its metrics endpoint is reachable from
Kubernetes. API responses and tracebacks are not logged because they can echo
authentication arguments.

After Flux deploys this configuration:

```bash
JOB=smartctl-exporter-truenas-r1
kubectl -n observability get job "$JOB"
kubectl -n observability logs -f "job/$JOB" --pod-running-timeout=5m
kubectl -n observability wait --for=condition=complete "job/$JOB" --timeout=30m
```

Retry by incrementing `metadata.name` in `app/truenas-job.yaml` through GitOps.
Keep its execution spec aligned with the CronJob template. Do not set a TTL:
automatic deletion of a declared Job would cause Flux to recreate and rerun it.
This integration intentionally excludes general TrueNAS reporting and Graphite.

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

For eventual TrueNAS removal, delete its target and scrape resources through
GitOps to stop reconciliation and scraping. This does not automatically delete
the TrueNAS App. If uninstall is desired, explicitly declare a separate reviewed
GitOps cleanup Job using the supported middleware App deletion operation; never
delete unrelated Apps, pools, or datasets as part of removing this exporter.
