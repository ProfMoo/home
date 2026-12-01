#!/usr/bin/env bash
# Runs on Proxmox via SSH. No monitored-device writes, self-tests, or VM mutations.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

version=${1:?Exporter version required}
address=${2:?Management address required}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$address" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $EUID -eq 0 ]]
test -f /etc/pve/storage.cfg
command -v systemctl >/dev/null
# Serialize manual and scheduled bootstrap attempts on each host.
exec 9>/run/lock/smartctl-exporter-bootstrap.lock
flock -n 9 || {
	echo "Another SMART bootstrap is running on this host" >&2
	exit 1
}
if [[ -e /etc/systemd/system/smartctl-exporter.service ]] &&
	! grep -qx 'Description=Prometheus SMART exporter (managed by Kubernetes)' \
		/etc/systemd/system/smartctl-exporter.service; then
	echo "Refusing to replace an unmanaged smartctl-exporter.service" >&2
	exit 1
fi

case "$(dpkg --print-architecture)" in
amd64) arch=amd64 ;;
arm64) arch=arm64 ;;
*)
	echo "Unsupported architecture" >&2
	exit 1
	;;
esac

packages_present=true
for package in smartmontools curl ca-certificates; do
	if [[ "$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)" != "install ok installed" ]]; then
		packages_present=false
	fi
done
if [[ "$packages_present" != true ]] || ! command -v smartctl >/dev/null ||
	! command -v curl >/dev/null; then
	apt-get update
	apt-get install -y --no-install-recommends smartmontools curl ca-certificates
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
directory="/usr/local/lib/smartctl-exporter/$version"
archive="smartctl_exporter-${version}.linux-${arch}.tar.gz"
base="https://github.com/prometheus-community/smartctl_exporter/releases/download/v${version}"

if [[ ! -x "$directory/smartctl_exporter" ]]; then
	curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 --max-time 300 \
		"$base/$archive" -o "$work/$archive"
	curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 --max-time 300 \
		"$base/sha256sums.txt" -o "$work/sha256sums.txt"
	(
		cd "$work"
		awk -v file="$archive" '$2 == file || $2 == "*" file {print}' sha256sums.txt >checksum
		test "$(wc -l <checksum)" -eq 1
		sha256sum --check checksum
		tar -xzf "$archive" --no-same-owner
	)
	install -d -m 0755 "$directory"
	install -m 0755 "$work/smartctl_exporter-${version}.linux-${arch}/smartctl_exporter" \
		"$directory/.smartctl_exporter.tmp"
	mv -f "$directory/.smartctl_exporter.tmp" "$directory/smartctl_exporter"
fi

cat >"$work/smartctl-exporter.service" <<EOF
[Unit]
Description=Prometheus SMART exporter (managed by Kubernetes)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=root
ExecStart=$directory/smartctl_exporter --smartctl.path=/usr/sbin/smartctl --smartctl.interval=5m --web.listen-address=$address:9633
Restart=on-failure
RestartSec=10
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
UMask=0077

[Install]
WantedBy=multi-user.target
EOF

changed=false
if ! cmp -s "$work/smartctl-exporter.service" /etc/systemd/system/smartctl-exporter.service; then
	install -m 0644 "$work/smartctl-exporter.service" /etc/systemd/system/.smartctl-exporter.service.tmp
	mv -f /etc/systemd/system/.smartctl-exporter.service.tmp /etc/systemd/system/smartctl-exporter.service
	changed=true
fi
systemctl daemon-reload
systemctl enable smartctl-exporter.service
if [[ "$changed" == true ]]; then
	systemctl restart smartctl-exporter.service
else
	systemctl start smartctl-exporter.service
fi
systemctl is-active --quiet smartctl-exporter.service
curl --fail --silent --show-error --retry 5 --retry-connrefused --retry-delay 2 \
	--max-time 30 "http://$address:9633/metrics" >/dev/null
