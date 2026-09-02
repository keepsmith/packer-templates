#!/usr/bin/env bash

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

: "${ENVIRONMENT:?ENVIRONMENT must be set}"

case "$ENVIRONMENT" in
  development|staging|production) ;;
  *)
    echo "unknown environment: $ENVIRONMENT" >&2
    exit 64
    ;;
esac

# Ensure apt-get uses only TLS transport.
if grep -rhE '^[^#]*http://' /etc/apt/sources.list /etc/apt/sources.list.d /etc/apt/mirrors 2>/dev/null; then
  echo "plaintext apt source found" >&2
  exit 1
fi

apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates \
  chrony \
  curl \
  gnupg \
  prometheus-node-exporter

# Ensure NTP uses Amazon local servers, not internet.
install -D -m 0644 /tmp/amazon-time-sync.sources /etc/chrony/sources.d/amazon-time-sync.sources
sed -i -E 's/^(pool|server)[[:space:]]/#&/' /etc/chrony/chrony.conf
systemctl restart chrony
if ! chronyc -n sources | grep -q '169\.254\.169\.123'; then
  echo "chrony is not using the Amazon Time Sync Service" >&2
  chronyc -n sources >&2
  exit 1
fi

# Install SSM agent
# https://docs.aws.amazon.com/systems-manager/latest/userguide/agent-install-deb.html
#
# Note: no SSM permissions are assigned to Keepsmith-controlled roles in production stacks.
curl --fail --silent --show-error --location --remote-name "https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/debian_amd64/amazon-ssm-agent.deb"
dpkg -i amazon-ssm-agent.deb
systemctl enable --now amazon-ssm-agent
rm amazon-ssm-agent.deb

# Install keepsmith-agent.service. The binary itself is fetched and verified at boot time.
install -m 0644 /tmp/keepsmith-agent.service /etc/systemd/system/keepsmith-agent.service
systemctl daemon-reload

# Cleanup

rm -f /tmp/amazon-time-sync.sources /tmp/keepsmith-agent.service
