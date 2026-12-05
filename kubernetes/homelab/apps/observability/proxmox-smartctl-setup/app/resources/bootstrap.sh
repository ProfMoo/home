#!/bin/sh
set -eu

# Never bootstrap with an unverified host key or fall back to password auth.
test -s /ssh/id_ed25519
test -s /ssh/known_hosts
case "$EXPORTER_VERSION" in
"" | *[!0-9.]*)
	printf 'Invalid exporter version\n' >&2
	exit 1
	;;
esac

failed=0
while read -r name address; do
	case "$name" in
	"" | \#*) continue ;;
	esac
	case "$address" in
	"" | *[!0-9.]*)
		printf 'Invalid management address for %s\n' "$name" >&2
		failed=1
		continue
		;;
	esac
	printf '\n=== Reconciling SMART exporter on %s (%s) ===\n' "$name" "$address"
	if ! ssh -F /dev/null \
		-i /ssh/id_ed25519 \
		-o BatchMode=yes \
		-o IdentitiesOnly=yes \
		-o StrictHostKeyChecking=yes \
		-o UserKnownHostsFile=/ssh/known_hosts \
		-o ConnectTimeout=15 \
		-o ServerAliveInterval=15 \
		-o ServerAliveCountMax=3 \
		"root@$address" \
		"bash -s -- '$EXPORTER_VERSION' '$address'" </scripts/install.sh; then
		printf 'Bootstrap failed on %s; continuing with remaining hosts.\n' "$name" >&2
		failed=1
	fi
done </scripts/targets
exit "$failed"
