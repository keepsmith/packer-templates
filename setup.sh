#!/usr/bin/env bash

set -euo pipefail

apt-get update
apt-get install -y --no-install-recommends \
  awscli \
  ca-certificates \
  curl \
  gnupg \
  jq \
  unzip

# Install SSM agent
# https://docs.aws.amazon.com/systems-manager/latest/userguide/agent-install-deb.html
curl --fail --silent --show-error --location --remote-name "https://s3.amazonaws.com/ec2-downloads-windows/SSMAgent/latest/debian_amd64/amazon-ssm-agent.deb"
dpkg -i amazon-ssm-agent.deb
systemctl enable --now amazon-ssm-agent
rm amazon-ssm-agent.deb

# Install bootstrap script
install -m 755 /tmp/stackforger-bootstrap /usr/local/bin/stackforger-bootstrap
