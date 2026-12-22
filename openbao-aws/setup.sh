#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

: "${ENVIRONMENT:?ENVIRONMENT must be set}"
: "${OPENBAO_VERSION:?OPENBAO_VERSION must be set}"
: "${OPENBAO_DEB_PATH:?OPENBAO_DEB_PATH must be set}"
: "${BOOTSTRAP_VERSION:?BOOTSTRAP_VERSION must be set}"
: "${OPENBAO_NODECTL_VERSION:?OPENBAO_NODECTL_VERSION must be set}"
: "${OPENBAO_AUTH_AWS_PLUGIN_VERSION:?OPENBAO_AUTH_AWS_PLUGIN_VERSION must be set}"
: "${OPENBAO_AUTH_AWS_PLUGIN_SHA256:?OPENBAO_AUTH_AWS_PLUGIN_SHA256 must be set}"
: "${OPENBAO_KMS_AWS_PLUGIN_VERSION:?OPENBAO_KMS_AWS_PLUGIN_VERSION must be set}"
: "${OPENBAO_KMS_AWS_PLUGIN_SHA256:?OPENBAO_KMS_AWS_PLUGIN_SHA256 must be set}"
: "${CRANE_VERSION:?CRANE_VERSION must be set}"
: "${CRANE_SHA256:?CRANE_SHA256 must be set}"

case "$ENVIRONMENT" in
  development) downloads_bucket="keepsmith-downloads-development" ;;
  staging)     downloads_bucket="keepsmith-downloads-staging" ;;
  production)  downloads_bucket="keepsmith-downloads" ;;
  *)
    echo "unknown environment: $ENVIRONMENT" >&2
    exit 1
    ;;
esac

if [ "$ENVIRONMENT" = "production" ] && [ "$BOOTSTRAP_VERSION" = "latest" ]; then
  echo "BOOTSTRAP_VERSION must be pinned to a released agent tag for production" >&2
  exit 1
fi

if [ "$ENVIRONMENT" = "production" ] && [ "$OPENBAO_NODECTL_VERSION" = "latest" ]; then
  echo "OPENBAO_NODECTL_VERSION must be pinned to a released agent tag for production" >&2
  exit 1
fi

# Ensure apt-get uses only TLS transport.
if grep -rhE '^[^#]*http://' /etc/apt/sources.list /etc/apt/sources.list.d /etc/apt/mirrors 2>/dev/null; then
  echo "plaintext apt source found" >&2
  exit 1
fi

apt-get update
apt-get install -y --no-install-recommends \
  awscli \
  ca-certificates \
  chrony \
  curl \
  gnupg \
  jq \
  logrotate \
  nftables \
  prometheus-node-exporter \
  unzip

# node_exporter must not start until its runtime TLS identity and client trust are installed.
systemctl disable --now prometheus-node-exporter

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

work_dir="$(mktemp -d)"
chmod 700 "$work_dir"
trap 'rm -rf "$work_dir"' EXIT

# Install OpenBao

readonly openbao_github_base_url="https://github.com/openbao/openbao/releases"

deb="$work_dir/openbao.deb"
sig="$work_dir/openbao.deb.gpgsig"

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$deb" "${openbao_github_base_url}${OPENBAO_DEB_PATH}"
curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$sig" "${openbao_github_base_url}${OPENBAO_DEB_PATH}.gpgsig"

openbao_gpg_home="$work_dir/gnupg-openbao"
mkdir -m 700 "$openbao_gpg_home"
gpg --homedir "$openbao_gpg_home" --import /tmp/openbao.asc
gpg --homedir "$openbao_gpg_home" --verify "$sig" "$deb"

# Create an empty TLS key and cert to prevent postinst generating one. This is handled during cluster bootstrap.
mkdir -p /opt/openbao/tls
touch /opt/openbao/tls/tls.crt /opt/openbao/tls/tls.key

# Do not start the service.
echo 'exit 101' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d

apt-get -o DPkg::Lock::Timeout=300 install -y "$deb"
installed_version="$(/usr/bin/bao version | awk '{print $2}')"
if [ "$installed_version" != "v${OPENBAO_VERSION}" ]; then
  echo "Installed OpenBao version $installed_version does not match $OPENBAO_VERSION" >&2
  exit 1
fi
rm -f /usr/sbin/policy-rc.d

systemctl disable openbao

rm -rf /opt/openbao/tls

# Install crane, used only in the AMI build to help extract the AWS auth plugin.
crane_archive="$work_dir/crane.tar.gz"
curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$crane_archive" \
  "https://github.com/google/go-containerregistry/releases/download/${CRANE_VERSION}/go-containerregistry_Linux_x86_64.tar.gz"
echo "${CRANE_SHA256}  ${crane_archive}" | sha256sum -c -
tar -xzf "$crane_archive" -C "$work_dir" crane

# Install the OpenBao AWS auth plugin, outside of /opt/openbao. This is copied in at runtime, avoiding a live install step.
plugin_bin="$work_dir/openbao-plugin-auth-aws"
"$work_dir/crane" export --platform linux/amd64 \
  "ghcr.io/openbao/openbao-plugin-auth-aws:${OPENBAO_AUTH_AWS_PLUGIN_VERSION}" - \
  | tar -xO openbao-plugin-auth-aws > "$plugin_bin"

plugin_actual_sha256="$(sha256sum "$plugin_bin" | cut -d' ' -f1)"
if [ "$plugin_actual_sha256" != "$OPENBAO_AUTH_AWS_PLUGIN_SHA256" ]; then
  echo "openbao-plugin-auth-aws sha256 mismatch: got $plugin_actual_sha256, want $OPENBAO_AUTH_AWS_PLUGIN_SHA256" >&2
  exit 1
fi

# Recreate the OpenBao plugin downloader directory layout.
plugin_sha256_prefix="${OPENBAO_AUTH_AWS_PLUGIN_SHA256:0:8}"
plugin_cache_dir="/opt/keepsmith/plugins/.oci-cache/auth-aws/${plugin_sha256_prefix}"
install -D -m 0755 "$plugin_bin" "${plugin_cache_dir}/openbao-plugin-auth-aws"
ln -s ".oci-cache/auth-aws/${plugin_sha256_prefix}/openbao-plugin-auth-aws" \
  "/opt/keepsmith/plugins/auth-aws-${OPENBAO_AUTH_AWS_PLUGIN_VERSION}"

# Install the AWS KMS seal plugin, outside of /opt/openbao. This is also copied at runtime.
kms_plugin_bin="$work_dir/openbao-plugin-kms-aws"
"$work_dir/crane" export --platform linux/amd64 \
  "ghcr.io/openbao/openbao-plugin-kms-aws:${OPENBAO_KMS_AWS_PLUGIN_VERSION}" - \
  | tar -xO openbao-plugin-kms-aws > "$kms_plugin_bin"

kms_plugin_actual_sha256="$(sha256sum "$kms_plugin_bin" | cut -d' ' -f1)"
if [ "$kms_plugin_actual_sha256" != "$OPENBAO_KMS_AWS_PLUGIN_SHA256" ]; then
  echo "openbao-plugin-kms-aws sha256 mismatch: got $kms_plugin_actual_sha256, want $OPENBAO_KMS_AWS_PLUGIN_SHA256" >&2
  exit 1
fi

kms_plugin_sha256_prefix="${OPENBAO_KMS_AWS_PLUGIN_SHA256:0:8}"
kms_plugin_cache_dir="/opt/keepsmith/plugins/.oci-cache/kms-awskms/${kms_plugin_sha256_prefix}"
install -D -m 0755 "$kms_plugin_bin" "${kms_plugin_cache_dir}/openbao-plugin-kms-aws"
ln -s ".oci-cache/kms-awskms/${kms_plugin_sha256_prefix}/openbao-plugin-kms-aws" \
  "/opt/keepsmith/plugins/kms-awskms-${OPENBAO_KMS_AWS_PLUGIN_VERSION}"

# Install keepsmith-bootstrap. See https://github.com/keepsmith/agent.
bootstrap_url="https://${downloads_bucket}.s3.amazonaws.com/releases/bootstrap/keepsmith-bootstrap-linux-amd64-${BOOTSTRAP_VERSION}"
bootstrap_bin="$work_dir/keepsmith-bootstrap"
bootstrap_sig="$work_dir/keepsmith-bootstrap.sig"

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$bootstrap_bin" "$bootstrap_url"
curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$bootstrap_sig" "${bootstrap_url}.sig"

bootstrap_gpg_home="$work_dir/gnupg-bootstrap"
mkdir -m 700 "$bootstrap_gpg_home"
gpg --homedir "$bootstrap_gpg_home" --import /tmp/bootstrap.asc
gpg --homedir "$bootstrap_gpg_home" --verify "$bootstrap_sig" "$bootstrap_bin"

install -m 0755 "$bootstrap_bin" /usr/local/bin/keepsmith-bootstrap

# Install keepsmith-openbao-nodectl and supporting systemd units. See https://github.com/keepsmith/agent.
#
# The OpenBao nodectl process runs as an unprivileged local user with read access to the audit log volumes (for uploading
# to S3) and limited sudo privileges as defined in keepsmith-openbao-nodectl-sudoers.
openbao_nodectl_url="https://${downloads_bucket}.s3.amazonaws.com/releases/openbao-nodectl/keepsmith-openbao-nodectl-linux-amd64-${OPENBAO_NODECTL_VERSION}"
openbao_nodectl_bin="$work_dir/keepsmith-openbao-nodectl"
openbao_nodectl_sig="$work_dir/keepsmith-openbao-nodectl.sig"

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$openbao_nodectl_bin" "$openbao_nodectl_url"
curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$openbao_nodectl_sig" "${openbao_nodectl_url}.sig"

gpg --homedir "$bootstrap_gpg_home" --verify "$openbao_nodectl_sig" "$openbao_nodectl_bin"

install -m 0755 "$openbao_nodectl_bin" /usr/local/bin/keepsmith-openbao-nodectl

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location \
  --output "$work_dir/agent-notices.txt" \
  "https://${downloads_bucket}.s3.amazonaws.com/releases/${BOOTSTRAP_VERSION}/THIRD_PARTY_NOTICES.txt"
install -D -m 0644 "$work_dir/agent-notices.txt" \
  /usr/share/doc/keepsmith/agent/THIRD_PARTY_NOTICES.txt

adduser --system --group --no-create-home --shell /usr/sbin/nologin keepsmith-openbao-nodectl
usermod -aG openbao keepsmith-openbao-nodectl

# Runtime TLS identities are retrieved independently for each service. The preparation units run as root, while these
# directories allow only the corresponding unprivileged service to read the installed material.
install -d -o root -g keepsmith-openbao-nodectl -m 0750 /etc/keepsmith/openbao-nodectl
install -d -o root -g prometheus -m 0750 /etc/keepsmith/node-exporter
install -o root -g prometheus -m 0640 /tmp/node-exporter-web-config.yml /etc/keepsmith/node-exporter/web-config.yml

install -D -m 0644 /tmp/logrotate-openbao.conf /etc/keepsmith/logrotate-openbao.conf
install -D -m 0644 /tmp/keepsmith-openbao-nodectl-sudoers /etc/sudoers.d/keepsmith-openbao-nodectl
visudo -c -f /etc/sudoers.d/keepsmith-openbao-nodectl

install -m 0644 /tmp/openbao-logrotate.service /etc/systemd/system/openbao-logrotate.service
install -m 0644 /tmp/openbao-logrotate.timer /etc/systemd/system/openbao-logrotate.timer

# Install boot-rime volume mount and bootstrap systemd units.
install -m 0755 /tmp/keepsmith-mount-volumes /usr/local/bin/keepsmith-mount-volumes
install -m 0644 /tmp/keepsmith-mount-volumes.service /etc/systemd/system/keepsmith-mount-volumes.service
install -m 0644 /tmp/keepsmith-bootstrap-openbao.service /etc/systemd/system/keepsmith-bootstrap-openbao.service
install -m 0644 /tmp/keepsmith-bootstrap-openbao.path /etc/systemd/system/keepsmith-bootstrap-openbao.path
install -m 0644 /tmp/openbao-api-gate.nft /etc/keepsmith/openbao-api-gate.nft
install -D -m 0644 /tmp/openbao-api-gate.conf /etc/systemd/system/openbao.service.d/api-gate.conf
install -m 0644 /tmp/keepsmith-bootstrap-openbao-nodectl.service /etc/systemd/system/keepsmith-bootstrap-openbao-nodectl.service
install -m 0644 /tmp/keepsmith-bootstrap-openbao-nodectl.path /etc/systemd/system/keepsmith-bootstrap-openbao-nodectl.path
install -m 0644 /tmp/keepsmith-bootstrap-node-exporter.service /etc/systemd/system/keepsmith-bootstrap-node-exporter.service
install -m 0644 /tmp/keepsmith-bootstrap-node-exporter.path /etc/systemd/system/keepsmith-bootstrap-node-exporter.path
install -m 0644 /tmp/keepsmith-node-exporter.path /etc/systemd/system/keepsmith-node-exporter.path
install -D -m 0644 /tmp/prometheus-node-exporter-keepsmith.conf  /etc/systemd/system/prometheus-node-exporter.service.d/keepsmith.conf
install -m 0644 /tmp/keepsmith-openbao-nodectl.service /etc/systemd/system/keepsmith-openbao-nodectl.service
install -m 0644 /tmp/keepsmith-openbao-nodectl.path /etc/systemd/system/keepsmith-openbao-nodectl.path
systemctl daemon-reload
systemctl enable keepsmith-mount-volumes.service
systemctl enable keepsmith-bootstrap-openbao.path
systemctl enable keepsmith-bootstrap-openbao-nodectl.path
systemctl enable keepsmith-bootstrap-node-exporter.path
systemctl enable keepsmith-openbao-nodectl.path
systemctl enable keepsmith-node-exporter.path
systemctl enable openbao-logrotate.timer

install -D -m 0644 /tmp/THIRD_PARTY_NOTICES.txt /usr/share/doc/keepsmith/THIRD_PARTY_NOTICES.txt

# Cleanup

rm -f /tmp/THIRD_PARTY_NOTICES.txt /tmp/openbao.asc /tmp/bootstrap.asc /tmp/amazon-ssm-agent.gpg \
  /tmp/keepsmith-mount-volumes /tmp/keepsmith-mount-volumes.service \
  /tmp/keepsmith-bootstrap-openbao.service /tmp/keepsmith-bootstrap-openbao.path \
  /tmp/openbao-api-gate.nft /tmp/openbao-api-gate.conf \
  /tmp/keepsmith-bootstrap-openbao-nodectl.service /tmp/keepsmith-bootstrap-openbao-nodectl.path \
  /tmp/keepsmith-bootstrap-node-exporter.service /tmp/keepsmith-bootstrap-node-exporter.path \
  /tmp/keepsmith-node-exporter.path /tmp/node-exporter-web-config.yml \
  /tmp/prometheus-node-exporter-keepsmith.conf \
  /tmp/keepsmith-openbao-nodectl.service /tmp/keepsmith-openbao-nodectl.path \
  /tmp/keepsmith-openbao-nodectl-sudoers /tmp/logrotate-openbao.conf /tmp/openbao-logrotate.service \
  /tmp/openbao-logrotate.timer
