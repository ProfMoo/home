#!/usr/bin/env bash
# Run only inside an isolated disposable Debian container; see README.
set -euo pipefail
[[ -f /.dockerenv || -f /run/.containerenv ]]
test -f /scripts/install.sh

mkdir -p /etc/pve /etc/systemd/system
touch /etc/pve/storage.cfg

# Mock only systemd lifecycle; download and run the real exporter without hardware.
cat >/usr/local/bin/systemctl <<'EOF'
#!/bin/bash
set -eu
echo "$*" >>/tmp/systemctl.calls
case "$1" in
restart)
  command=$(sed -n 's/^ExecStart=//p' /etc/systemd/system/smartctl-exporter.service)
  bash -c "exec $command" 9>&- >/tmp/exporter.log 2>&1 &
  echo "$!" >/tmp/exporter.pid
  ;;
start|daemon-reload|enable) ;;
is-active) kill -0 "$(cat /tmp/exporter.pid)" ;;
*) exit 1 ;;
esac
EOF
chmod +x /usr/local/bin/systemctl

echo '=== Initial install and real exporter HTTP check ==='
bash /scripts/install.sh 0.14.0 127.0.0.1
curl --fail --silent http://127.0.0.1:9633/metrics | grep '^smartctl_exporter_build_info'
grep -q '^restart smartctl-exporter.service$' /tmp/systemctl.calls

echo '=== Repeat install does not restart service ==='
before=$(sha256sum /etc/systemd/system/smartctl-exporter.service)
: >/tmp/systemctl.calls
# A repeated install must not reinstall already present packages.
printf '#!/bin/sh\nexit 99\n' >/usr/local/bin/apt-get
chmod +x /usr/local/bin/apt-get
bash /scripts/install.sh 0.14.0 127.0.0.1
test "$before" = "$(sha256sum /etc/systemd/system/smartctl-exporter.service)"
! grep -q '^restart ' /tmp/systemctl.calls
grep -q '^start smartctl-exporter.service$' /tmp/systemctl.calls

echo '=== Reject concurrent installs without changing service ==='
: >/tmp/systemctl.calls
if flock /run/lock/smartctl-exporter-bootstrap.lock bash /scripts/install.sh 0.14.0 127.0.0.1; then
	echo 'Concurrent install unexpectedly accepted' >&2
	exit 1
fi
test ! -s /tmp/systemctl.calls

echo '=== Preserve an unmanaged service ==='
cp /etc/systemd/system/smartctl-exporter.service /tmp/managed.service
printf '[Unit]\nDescription=Unmanaged service\n' >/etc/systemd/system/smartctl-exporter.service
if bash /scripts/install.sh 0.14.0 127.0.0.1; then
	echo 'Unmanaged service unexpectedly accepted' >&2
	exit 1
fi
grep -q '^Description=Unmanaged service$' /etc/systemd/system/smartctl-exporter.service
test ! -s /tmp/systemctl.calls
cp /tmp/managed.service /etc/systemd/system/smartctl-exporter.service

echo '=== Reject invalid version before changing host ==='
if bash /scripts/install.sh 'bad-version' 127.0.0.1; then
	echo 'Invalid version unexpectedly accepted' >&2
	exit 1
fi

echo '=== Reject corrupt download before installing or changing service ==='
cat >/usr/local/bin/curl <<'EOF'
#!/bin/bash
set -eu
output=''
for ((i=1; i<=$#; i++)); do
  if [[ "${!i}" == "-o" ]]; then
    j=$((i+1))
    output=${!j}
  fi
done
case "$output" in
*/sha256sums.txt)
  printf '%064d  smartctl_exporter-0.0.0.linux-%s.tar.gz\n' 0 "$(dpkg --print-architecture)" >"$output"
  ;;
*.tar.gz) printf 'corrupt download' >"$output" ;;
*) exit 1 ;;
esac
EOF
chmod +x /usr/local/bin/curl
: >/tmp/systemctl.calls
if bash /scripts/install.sh 0.0.0 127.0.0.1; then
	echo 'Invalid checksum unexpectedly accepted' >&2
	exit 1
fi
test ! -e /usr/local/lib/smartctl-exporter/0.0.0/smartctl_exporter
test ! -s /tmp/systemctl.calls
test "$before" = "$(sha256sum /etc/systemd/system/smartctl-exporter.service)"

echo '=== SSH orchestration attempts every host and reports failures ==='
mkdir -p /ssh
printf 'test key' >/ssh/id_ed25519
printf 'test known hosts' >/ssh/known_hosts
cat >/usr/local/bin/ssh <<'EOF'
#!/bin/bash
set -eu
printf '%s\n' "$*" >>/tmp/ssh.calls
cat >/dev/null
case "$*" in
*root@192.168.1.48*) exit 1 ;;
*) exit 0 ;;
esac
EOF
chmod +x /usr/local/bin/ssh
if EXPORTER_VERSION=0.14.0 sh /scripts/bootstrap.sh; then
	echo 'Failed host was not reported' >&2
	exit 1
fi
test "$(wc -l </tmp/ssh.calls)" -eq 3
grep -q 'root@192.168.1.77' /tmp/ssh.calls
grep -q 'StrictHostKeyChecking=yes' /tmp/ssh.calls
grep -q 'BatchMode=yes' /tmp/ssh.calls

echo 'All isolated bootstrap tests passed.'
