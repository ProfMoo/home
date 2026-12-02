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

### Why Start Suspended?

This is an installer that executes root commands on real hypervisors, not the
exporter itself. Suspension separates deploying Kubernetes resources from
authorizing host changes, and prevents scheduled failures before credentials,
verified host keys, and network access exist.

Suspension only disables scheduled Jobs. You can create a manual Job from the
CronJob while it remains suspended. Once installed, the exporters run continuously
under systemd and start after host reboots; Kubernetes Jobs are not needed to keep
them running.

After the first successful install, either leave the schedule suspended and run
manual Jobs for changes, or enable weekly reconciliation through GitOps. Repeated
runs are idempotent, but still have root access and may install a changed exporter
version. Enabling the schedule is an operational choice, not a prerequisite for
metrics collection.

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

If your workstation can reach the Proxmox management IPs directly:

```bash
SSH_ROUTE="ProxyCommand=none"
```

If, as in this homelab's recovery workflow, only a Kubernetes debug container can
reach that network, keep a netshoot debug shell running in another terminal.
Use its actual namespace, pod name, and running debug-container name:

```bash
DEBUG_NAMESPACE=observability
DEBUG_POD=silence-operator-654c555d57-png4v
DEBUG_CONTAINER=smartctl-setup
kubectl -n "$DEBUG_NAMESPACE" debug -it "pod/$DEBUG_POD" \
  --image=nicolaka/netshoot --container="$DEBUG_CONTAINER" -- /bin/sh
```

Keep that terminal open. In the workstation terminal running the remaining setup,
set the same variables and proxy:

```bash
DEBUG_NAMESPACE=observability
DEBUG_POD=silence-operator-654c555d57-png4v
DEBUG_CONTAINER=smartctl-setup
SSH_ROUTE="ProxyCommand=kubectl -n $DEBUG_NAMESPACE exec -i $DEBUG_POD -c $DEBUG_CONTAINER -- nc %h %p"
```

Replace the example pod/container names if they changed. The proxy transports SSH
through netshoot; the dedicated private key stays on your workstation until it
is uploaded to the Kubernetes Secret. Do not copy it into the debug container.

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

Independently open each host's trusted Proxmox console and run:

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

### 4. Authorize The Public Key On All Three Hosts

This requires existing root access, such as your current SSH key or root password.
It appends a restricted public key without replacing other authorized keys:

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
          printf "%s\n" "$key" >> /root/.ssh/authorized_keys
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

### 5. Create The Kubernetes Secret

Create `smartctl-exporter-bootstrap-ssh` in `observability` with:

- `id_ed25519`: the dedicated private key.
- `known_hosts`: verified SSH host entries for all three management IPs.

For a first manual setup, create or update it without printing its contents:

```bash
kubectl -n observability create secret generic smartctl-exporter-bootstrap-ssh \
  --from-file=id_ed25519="$KEY_DIR/id_ed25519" \
  --from-file=known_hosts="$KEY_DIR/known_hosts" \
  --dry-run=client -o yaml | kubectl apply -f -
```

Alternatively, manage the Secret through GitOps. From the repository root, write
plaintext only to the protected key directory, then encrypt to the repository:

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

Register `./bootstrap-ssh.secret.sops.yaml` under `resources` in
`app/kustomization.yaml`, commit only the encrypted file and reference, and wait
for Flux reconciliation. Remove the extra plaintext `secret.yaml` from the key
directory after successful encryption; retain your private key securely.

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
kubectl -n observability logs -f "job/$JOB" --pod-running-timeout=5m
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
After resolving the cause, create a new one-off Job with a fresh name.

To enable weekly reconciliation, change `spec.suspend` to `false` in
`app/bootstrap-cronjob.yaml` through GitOps. To upgrade the exporter, update
`EXPORTER_VERSION`; the service switches to the new versioned binary.

The configured schedule is Sunday at 04:00 in the controller's timezone; there is
no explicit `spec.timeZone`. Unsuspending can cause missed schedules to run
immediately. Do not enable it while a manual bootstrap Job is still running.
Leaving it suspended does not stop installed exporters or their metrics.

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
