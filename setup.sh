#!/usr/bin/env bash

set -euo pipefail

apt-get update
apt-get install -y --no-install-recommends \
  awscli \
  ca-certificates \
  chrony \
  curl \
  gnupg \
  jq \
  logrotate \
  unzip

if grep -rhE '^[^#]*http://' /etc/apt/sources.list /etc/apt/sources.list.d /etc/apt/mirrors 2>/dev/null; then
  echo "plaintext apt source found" >&2
  exit 1
fi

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
curl --fail --silent --show-error --location --remote-name "https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/debian_amd64/amazon-ssm-agent.deb"
dpkg -i amazon-ssm-agent.deb
systemctl enable --now amazon-ssm-agent
rm amazon-ssm-agent.deb
