# TrueNAS SMART Setup

Independent Flux app `truenas-smartctl-setup` configures a SMART exporter on
TrueNAS 25.04.1 at `192.168.1.26` through its supported API. It does not require
TrueNAS SSH, sudo, remote terminal commands, host package installation, or custom
host services.

This app owns API credentials, TLS trust, desired configuration, and setup Jobs.
Prometheus scraping, alerts, and dashboards belong to the separate
[`smartctl-exporter` app](../smartctl-exporter/README.md). Neither Flux app depends
on the other's reconciliation; installation failures must not block monitoring.

## Declarative Configuration

- `app/resources/compose.json`: exporter image/version, device mounts, port,
  ownership marker, and restart policy.
- `app/resources/settings.json`: approved existing Apps pool, `vault`.
- `app/resources/reconcile.py`: idempotent API reconciler.
- `app/api.secret.sops.yaml`: SOPS-encrypted API key and owner username.
- `app/job.yaml`: initial Job `truenas-smartctl-setup-r1`.
- `app/cronjob.yaml`: enabled weekly `truenas-smartctl-setup` CronJob, Sunday
  04:15 in the controller's timezone.

The TrueNAS-managed App is still named `smartctl-exporter`; the installer and
its Kubernetes resources are named `truenas-smartctl-setup`. This integration
intentionally excludes Graphite and general TrueNAS reporting.

## API And Credentials

The client uses the JSON-RPC 2.0 WebSocket endpoint
`wss://truenas.internal.drmoo.io/api/current`. It authenticates with
`auth.login_ex` using `API_KEY_PLAIN`, the API key, and its owning username.
The configured owner is `root`; this is API identity, not an SSH account.

Supported operations are `docker.config`, `pool.query`, `docker.update`,
`app.query`, `app.config`, `app.create`, `app.update`, and `app.start`.
TrueNAS accepts Compose through `custom_compose_config` and manages the exporter
as an App visible in its GUI. The image bundles `smartctl`.

The account needs Apps read/write, Docker read/write, and pool/system read
permissions. The supplied root key is highly privileged. Flux alone decrypts and
creates its Secret; never create/apply live Secrets as a shortcut.

The encrypted Secret retains its existing Kubernetes name,
`smartctl-exporter-truenas-api`, and ciphertext unchanged. It is owned exclusively
by this Flux app, not by `smartctl-exporter`. Its namespace and signed metadata
were not edited during the move.

### TLS

The operator-approved self-signed certificate SHA-256 pin is the public
`truenas-tls.sha256` ConfigMap literal in `app/kustomization.yaml`. The client
compares the exact peer certificate **before sending credentials** and fails on
a mismatch. It never falls back to unpinned insecure TLS or plaintext `ws://`.

Alternatively, clear the pin, configure a correctly named trusted certificate,
and optionally add its CA as `ca.crt` in the encrypted API Secret. Normal
CA/hostname verification is used without a pin. When the server certificate
changes, independently verify its replacement and update trust through Git.

### Key Rotation

Create a replacement API key through TrueNAS's supported account settings.
From the repository root, prepare credentials only outside the repository:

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

API_SECRET=kubernetes/homelab/apps/observability/truenas-smartctl-setup/app/api.secret.sops.yaml
sops --config /dev/null --encrypt --input-type yaml --output-type yaml \
  --encrypted-regex '^(data|stringData)$' \
  --age age1jzax78wrm0emunjs6gev7ahxzlzuazd3j6fwql2q532ymnsm8qvqtps9te \
  "$API_DIR/secret.yaml" >"$API_SECRET"
```

The age recipient matches Kubernetes deploy-time encryption in `.sops.yaml`;
update the example if that recipient changes. Explicit encryption flags allow
the plaintext input to stay outside the repository with SOPS 3.8.1.

Commit only the encrypted manifest. Remove unnecessary plaintext copies after
successful encryption. Never pipe the client-side dry run into live apply, put
keys in process arguments or Compose, or print/decrypt credentials for debugging.
Increment the one-off Job revision for an immediate GitOps retry after rotation,
or wait for its enabled schedule.

## Apps Pool And Safety

The operator approved existing pool **vault** for Apps. The reconciler:

1. Reuses `vault` if already selected.
2. If no Apps pool is selected, verifies that existing `vault` is ONLINE and
   selects it through `docker.update`.
3. Refuses to migrate Apps from a different configured pool.

This enables Docker Apps and its managed `ix-apps` dataset on that existing pool.
It does not create/wipe a pool, remove existing datasets, or change unrelated
Docker settings. Images and metadata use space there; the exporter itself needs
no persistent data volume.

The container runs as root with privileged access and read-only `/dev` and
`/run/udev` mounts. Intended SMART read operations are not hardware-enforced
read-only ioctl access: treat this as powerful disk access. Restrict
`192.168.1.26:9633` to trusted monitoring sources; metrics are unauthenticated.
Allow setup pods to reach TrueNAS on TCP 443 and Alpine package mirrors, and
TrueNAS to pull its image from `quay.io`.

Unchanged running Apps are not restarted. An ownership marker prevents replacing
an unrelated App with the same name. Only TrueNAS 25.04 is accepted. Credential,
TLS, pool, API, and readiness errors fail Jobs visibly. The client waits for
final API results, tolerates deployment progress, and verifies App state and
metrics reachability from Kubernetes. API responses/tracebacks are not logged
because they can echo credentials.

## Rollout And Retry

All changes are GitOps-only. Flux applies the encrypted Secret, configuration,
initial Job, and enabled CronJob independently of the monitoring deployment.

```bash
kubectl -n observability get kustomization truenas-smartctl-setup
JOB=truenas-smartctl-setup-r1
kubectl -n observability get job "$JOB"
kubectl -n observability logs -f "job/$JOB" --pod-running-timeout=5m
kubectl -n observability wait --for=condition=complete "job/$JOB" --timeout=30m
```

Retry by incrementing `metadata.name` in `app/job.yaml` through GitOps. Script or
credential updates alone do not rerun a completed Job. Keep the Job execution
spec aligned with the CronJob template; immutable template changes use Flux's
resource-level force annotation.

Do not add a TTL: deletion of a still-declared Job would make Flux recreate it
and repeat privileged operations. The CronJob forbids overlapping scheduled
runs; do not declare concurrent one-off runs. Once installed, TrueNAS manages
the App's lifecycle even when this Kubernetes cluster is unavailable.

## Removal

Removing this app through GitOps stops setup reconciliation, not the installed
TrueNAS App. Removing `smartctl-exporter` monitoring does not stop setup either.

If uninstall is desired, explicitly declare a reviewed GitOps cleanup Job using
the supported App deletion API. Do not delete unrelated Apps, pools, or datasets.
The separate monitoring app owns the TrueNAS Service/EndpointSlice and must be
updated separately if scraping should stop.

## References

- [TrueNAS JSON-RPC](https://api.truenas.com/v25.04/jsonrpc.html)
- [API-key login](https://api.truenas.com/v25.04/api_methods_auth.login_ex.html)
- [Custom App creation](https://api.truenas.com/v25.04/api_methods_app.create.html)
- [App updates](https://api.truenas.com/v25.04/api_methods_app.update.html)
- [Apps pool selection](https://api.truenas.com/v25.04/api_methods_docker.update.html)
