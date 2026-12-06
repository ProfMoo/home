# Physical Disk SMART Monitoring

This Flux app owns only Prometheus scrape targets, the ServiceMonitor, recording
rules, alerts, and the Grafana dashboard. It has no installer, setup Job/CronJob,
SSH/API credentials, or privileged host configuration.

Host installation is independent:

- [`proxmox-smartctl-setup`](../proxmox-smartctl-setup/README.md): SSH-based setup
  for `pve`, `pve5`, and `pve6`.
- [`truenas-smartctl-setup`](../truenas-smartctl-setup/README.md): API-based setup
  for TrueNAS.

None of these Flux apps depends on the others. Setup failures do not block
monitoring reconciliation; dashboards and alerts cannot change installation
resources.

## Scrape Targets

Selectorless Services and EndpointSlices describe the external exporters:

- `pve`: `192.168.1.64:9633`
- `pve5`: `192.168.1.48:9633`
- `pve6`: `192.168.1.77:9633`
- `truenas`: `192.168.1.26:9633`

The ServiceMonitor uses EndpointSlice discovery and sets `instance` and
`storage_node` to the host name, not a Talos VM or setup pod. Prometheus must
reach these management IPs on TCP 9633. Metrics are plaintext and unauthenticated:
restrict access to trusted monitoring sources. This app does not change host
firewalls.

Targets remain down until their exporter is installed and reachable. A healthy
HTTP scrape does not prove SMART works through every controller: compare drive
models/serials with physical inventory before relying on the alerts.

## Dashboard And Wear Semantics

The existing dashboard UID and URL are retained. Its definition is
`app/resources/dashboard.json`, delivered through a generated ConfigMap rather
than an unmodifiable Grafana.com import.

Manufacturer/OEM, model family, device model, and serial appear only in **Device
Inventory**. Other panels and filters use node/device identities. The inventory
includes Node, Device, Manufacturer / OEM, Device Model, Interface, Serial Number,
and Model Family. Manufacturer/OEM is derived from known model patterns, not a
guaranteed firmware field; unrecognized models remain **Unknown**.

`app/recording-rules.yaml` normalizes endurance behind the dashboard:

- Prefer native `smartctl_device_percentage_used` where available.
- Convert explicit `Percent_Life_Remaining` attribute 245 to percentage consumed.
- Convert normalized attribute 177 for the observed Samsung model and normalized
  attribute 233 for the observed Micron model to percentage consumed.
- Do not invert every `Media_Wearout_Indicator`: the observed WD attribute 230 and
  unknown OEM attributes are not assumed to mean remaining life.

**Non-HDDs Without Verified Endurance Mapping** excludes devices reporting a
positive rotation rate. Unknown media remain included rather than silently
treated as HDDs; missing RPM alone does not prove SSD. A zero count is shown only
when selected devices exist, so an empty selection does not imply coverage.
New mappings require verified attribute, firmware, scale, and direction.

Currently eight SSDs remain unmapped: five WD Red SA500 (`WDS200T1R0A`) and three
HPE `MK000480GWTTH`. WD attribute 230 reports normalized `1` with a packed raw
value, not a verified remaining-life percentage; attribute 233 is NAND writes,
not wear percentage. HPE exposes attribute 173 as `Unknown_Attribute`; a score
such as `90` is not evidence of 90% life remaining. Model/firmware-specific vendor
documentation or validated decoding is needed, not a universal `100 - VALUE`.

Wear-proxy panels show verified host writes, rated write-budget consumption,
average/max TLC erase cycles, spare reserve, and grown bad blocks. The exact
observed WD model uses attribute 241 in GiB and a **1,300 decimal TB** write rating
from [WD's February 2021 product brief, 2 TB column](https://media.office-partner.de/nxnprod/product-management/products/assets/11974483/datasheets/11974483_PDF_Datenblatt.PDF).
The ratio is workload versus rated TBW, **not physical wear or remaining life**;
it does not remove these drives from the missing-endurance count. Erase cycles
are not converted to percentages without a verified cycle rating. Spare reserve
is separate from endurance; total bad blocks may include factory defects.

For HPE and other ATA devices, normalized threshold headroom shows `VALUE - THRESH`
where the manufacturer supplies a nonzero threshold. Those vendor-specific score
points are not comparable across attributes and are not life percentages.
Reallocation/error trends remain essential; unknown OEM raw fields stay undecoded.

The original host-write query failed because a device reported
`Total_LBAs_Written` under both IDs 233 and 241. The replacement chooses one
counter per node/device: native bytes, then ATA ID 241, then 246. There is no
ambiguous block-size join. ATA units vary by firmware, so those rows explicitly
say **device-specific units** rather than multiplying by physical sector size
and claiming a potentially incorrect byte total.

## Alerts

`app/prometheus-rule.yaml` holds disk health alerts; recording rules are separate.
Prometheus discovers both through the existing operator selectors. Add alerts
here through GitOps, without modifying either setup app.

SMART reports hardware health, not LVM thin-pool capacity. Monitor thin-pool data
and metadata exhaustion separately. Missing metrics are not proof of health.

## Early Health Indicators

Overall SMART pass/fail can remain healthy while errors accumulate. The dashboard
adds ATA raw readings and trends for reallocation (5/196), pending sectors (197),
offline/reported uncorrectables (198/187), end-to-end errors (184), CRC/link errors
(199), spin retries (10), and named SSD program/erase failures (171/172/181/182).
Timeouts (188) appear as raw readings: firmware can pack multiple fields, so they
are not interpreted as a universal event count. Generic OEM chip counters are
excluded. A separate table compares normalized attributes to nonzero thresholds.

NVMe panels show media/data-integrity errors, critical-warning bitmask, available
spare versus threshold, and error-log entries. Log entries can include invalid
commands, not just media failures. Missing series stay absent, never filled with
zero. Historical nonzero readings warrant investigation, not automatic replacement;
watch for growth and correlate with OS/controller logs. No new alerts are added.

Sources: [smartctl attribute/health semantics](https://man.archlinux.org/man/smartctl.8.en),
[Backblaze HDD warning indicators](https://www.backblaze.com/blog/what-smart-stats-indicate-hard-drive-failures/),
and [SSD attribute differences](https://www.backblaze.com/blog/making-sense-of-ssd-smart-stats/).

## Verification

After Flux reconciliation:

```bash
kubectl -n observability get kustomization smartctl-exporter
kubectl -n observability get servicemonitor smartctl-exporter
kubectl -n observability get services,endpointslices \
  -l app.kubernetes.io/name=smartctl-exporter
```

In Prometheus:

```promql
up{job=~"smartctl-exporter-.+"}
smartctl_device_smart_status
smartctl:device_inventory_info
smartctl:device_endurance_used_percent
```

Allow scrape/rule evaluation intervals after deployment before expecting the
inventory and normalized endurance series.

## Local Validation

```bash
kustomize build kubernetes/homelab/apps/observability/smartctl-exporter/app
task l:lint-yaml
task l:lint-markdown
```

## Removal

Removing this app stops scraping and removes its dashboards/rules. It does not
stop either setup app or uninstall exporters from Proxmox/TrueNAS.

For a single-host removal, update its Service/EndpointSlice here and independently
update the appropriate setup app if reconciliation should stop too. Intentional
host software removal needs a separately reviewed GitOps cleanup operation.
