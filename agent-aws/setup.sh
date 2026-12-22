#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0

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
if ! chronyc -n sources | grep -F '169.254.169.123' >/dev/null; then
  echo "chrony is not using the Amazon Time Sync Service" >&2
  chronyc -n sources >&2
  exit 1
fi

# Install SSM agent
# https://docs.aws.amazon.com/systems-manager/latest/userguide/agent-install-deb.html
# https://docs.aws.amazon.com/systems-manager/latest/userguide/verify-agent-signature.html
#
# Note: no SSM permissions are assigned to Keepsmith-controlled roles in production stacks.
readonly ssm_agent_url="https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/debian_amd64/amazon-ssm-agent.deb"
readonly ssm_agent_sig_url="${ssm_agent_url}.sig"
readonly ssm_agent_fingerprint="1C5B395CBE5E74E2F1CA21592784DBF388D19D46"

curl --fail --silent --show-error --location --output amazon-ssm-agent.deb "$ssm_agent_url"
curl --fail --silent --show-error --location --output amazon-ssm-agent.deb.sig "$ssm_agent_sig_url"

ssm_gpg_home="$(mktemp -d)"
chmod 700 "$ssm_gpg_home"
gpg --homedir "$ssm_gpg_home" --import /tmp/amazon-ssm-agent.gpg

ssm_key_fingerprint="$(gpg --homedir "$ssm_gpg_home" --show-keys --with-colons /tmp/amazon-ssm-agent.gpg | awk -F: '/^fpr:/ {print $10; exit}')"
if [ "$ssm_key_fingerprint" != "$ssm_agent_fingerprint" ]; then
  echo "amazon-ssm-agent signing key fingerprint mismatch: got $ssm_key_fingerprint, want $ssm_agent_fingerprint" >&2
  exit 1
fi

gpg --homedir "$ssm_gpg_home" --verify amazon-ssm-agent.deb.sig amazon-ssm-agent.deb
rm -rf "$ssm_gpg_home"

dpkg -i amazon-ssm-agent.deb
systemctl enable --now amazon-ssm-agent
rm amazon-ssm-agent.deb amazon-ssm-agent.deb.sig

install -D -m 0644 /tmp/prometheus-node-exporter-keepsmith.conf /etc/systemd/system/prometheus-node-exporter.service.d/keepsmith.conf

# Install keepsmith-agent.service. The binary itself is fetched and verified at boot time.
install -m 0644 /tmp/keepsmith-agent.service /etc/systemd/system/keepsmith-agent.service
systemctl daemon-reload

# Cleanup

rm -f /tmp/amazon-time-sync.sources \
  /tmp/amazon-ssm-agent.gpg \
  /tmp/keepsmith-agent.service \
  /tmp/prometheus-node-exporter-keepsmith.conf
