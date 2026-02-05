#!/usr/bin/env bash

set -euo pipefail

required_vars=(
  ACTIONS_QUEUE_URL
  AGENT_URL
  API_ENDPOINT
  API_INSECURE_TLS_NONE
  API_INSECURE_TLS_SKIP_VERIFY
  AWS_REGION
  HOME
  KMS_SEAL_KEY_ARN
  OPENBAO_CA_CERT_PEM
  OPENBAO_CA_PRIVATE_KEY_PEM
  OPENBAO_DNS_NAME
  OPENBAO_INSTANCE_ROLE_ARN
  OPENBAO_RECOVERY_SHARES
  OPENBAO_RECOVERY_THRESHOLD
  OPENBAO_VERSION
  STACK_ID
  STACK_ID_SHORT
  SNAPSHOTS_BUCKET_NAME
  STATE_BUCKET_NAME
)

for var in "${required_vars[@]}"; do
  if [ -z "${!var:-}" ]; then
    echo "$var is unset"
    exit 1
  fi
done

OPENBAO_ARCH=linux_amd64
OPENBAO_BASE_URL="https://github.com/openbao/openbao/releases/download/v$OPENBAO_VERSION"
OPENBAO_POLICY_CLUSTER_OPERATOR='
path "sys/health" {
  capabilities = ["read", "sudo"]
}
path "sys/leader" {
  capabilities = ["read"]
}
path "sys/seal-status" {
  capabilities = ["read"]
}
path "sys/step-down" {
  capabilities = ["update", "sudo"]
}
path "sys/storage/raft/configuration" {
  capabilities = ["read"]
}
path "sys/storage/raft/remove-peer" {
  capabilities = ["update"]
}
path "sys/storage/raft/autopilot/state" {
  capabilities = ["read"]
}
path "sys/storage/raft/snapshot" {
  capabilities = ["update", "read"]
}
'

TAILSCALE_INSTALL=${TAILSCALE_INSTALL:-false}

DEB=$(printf "bao_%s_%s.deb" "$OPENBAO_VERSION" "$OPENBAO_ARCH")
URL=$(printf "%s/%s" "$OPENBAO_BASE_URL" "$DEB")

if [ -f /var/lib/bootstrap.done ]; then
  echo "Bootstrap already completed"
  exit 1
fi

mkdir -p /tmp/work
cd /tmp/work

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location --remote-name "$URL"
dpkg -i "$DEB"
rm "$DEB"

# Stop the service, which is started by dpkg.
# This may also be possible with policy-rc.d.
systemctl stop openbao

# Install Tailscale for development purposes only.
# TODO: remove.
if [ "$TAILSCALE_INSTALL" = "true" ]; then
  # https://tailscale.com/kb/1031/install-linux
  curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location "https://tailscale.com/install.sh" | sh
  tailscale up --auth-key="$TAILSCALE_AUTH_KEY" --ssh
fi

## Fetch metadata

METADATA_TOKEN=$(curl -fsSL -X PUT \
  http://169.254.169.254/latest/api/token \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 600")

EC2_INSTANCE_ID=$(curl -fsSL \
  -H "X-aws-ec2-metadata-token: $METADATA_TOKEN" \
  http://169.254.169.254/latest/meta-data/instance-id)

EC2_PRIVATE_IP=$(curl -fsSL \
  -H "X-aws-ec2-metadata-token: $METADATA_TOKEN" \
  http://169.254.169.254/latest/meta-data/local-ipv4)

if [[ -z "$EC2_PRIVATE_IP" ]]; then
  echo 'Private IP empty'
  exit 1
fi

## Generate server certs

## Generate TLS certs containing IP SANs.
## This is insufficient for mTLS but sufficient for initial bootstrap.

echo "$OPENBAO_CA_CERT_PEM" > ca.crt
echo "$OPENBAO_CA_PRIVATE_KEY_PEM" > ca.key

# Server key
openssl genrsa -out server.key 4096

cat > openssl.cnf <<EOF
[ req ]
distinguished_name = dn
req_extensions = v3_req
prompt = no

[ dn ]
CN = openbao

[ v3_req ]
keyUsage = keyEncipherment, digitalSignature
extendedKeyUsage = serverAuth, clientAuth
subjectAltName = @alt_names

[ alt_names ]
IP.1 = $EC2_PRIVATE_IP
IP.2 = 127.0.0.1
EOF

# CSR
openssl req -new \
  -key server.key \
  -out server.csr \
  -config openssl.cnf

# Sign cert.
# 825 days was previously maximum permitted by Apple for user-certified certificates.
openssl x509 -req \
  -in server.csr \
  -CA ca.crt \
  -CAkey ca.key \
  -CAcreateserial \
  -out server.crt \
  -days 825 \
  -sha256 \
  -extensions v3_req \
  -extfile openssl.cnf

cat server.crt ca.crt > bundle.crt

TLS_DIR=/opt/openbao/tls
install -o openbao -g openbao -m 0644 ca.crt "$TLS_DIR/ca.crt"
install -o openbao -g openbao -m 0600 server.key "$TLS_DIR/tls.key"
install -o openbao -g openbao -m 0644 bundle.crt "$TLS_DIR/tls.crt"

rm ca.key # will be deleted with temp dir anyway

mkdir -p /opt/openbao/plugins
chown openbao:openbao /opt/openbao/plugins

## Write Openbao config file

cat >openbao.hcl <<EOF
api_addr = "https://$OPENBAO_DNS_NAME:8200"
cluster_addr = "https://$EC2_PRIVATE_IP:8201"

ui = true
log_level = "debug"
plugin_directory = "/opt/openbao/plugins"
plugin_auto_download = true
plugin_auto_register = true

storage "raft" {
  node_id = "$EC2_INSTANCE_ID"
  path = "/opt/openbao/data"
  retry_join {
    auto_join           = "provider=aws region=$AWS_REGION addr_type=private_v4 tag_key=openbao-role tag_value=node"
    leader_ca_cert_file = "/opt/openbao/tls/ca.crt"
  }
}

listener "tcp" {
  address             = "0.0.0.0:8200"
  tls_cert_file       = "/opt/openbao/tls/tls.crt"
  tls_key_file        = "/opt/openbao/tls/tls.key"
}

seal "awskms" {
  region = "$AWS_REGION"
  kms_key_id = "$KMS_SEAL_KEY_ARN"
}

plugin "auth" "aws" {
  image       = "ghcr.io/openbao/openbao-plugin-auth-aws"
  version     = "v0.1.1"
  sha256sum   = "7a77057e62973c1aae6035f52110e3302605a47b622756d954915b7b55eca10c"
  binary_name = "openbao-plugin-auth-aws"
}
EOF

install -o openbao -g openbao -m 0644 openbao.hcl /etc/openbao/openbao.hcl

## Start service

systemctl start openbao
systemctl enable openbao

## Download agent

curl --retry 5 --retry-delay 5 --retry-all-errors --fail --silent --show-error --location --output stackforger-agent "$AGENT_URL"
install -m 0744 stackforger-agent /usr/local/bin/stackforger-agent

cat >stackforger-agent.service <<EOF
[Unit]
Description=stackforger Agent
After=network.target

[Service]
Type=simple
Environment="AWS_REGION=$AWS_REGION"
Environment="STACKFORGER_STACK_ID=$STACK_ID"
Environment="STACKFORGER_API_ENDPOINT=$API_ENDPOINT"
Environment="STACKFORGER_API_INSECURE_TLS_NONE=$API_INSECURE_TLS_NONE"
Environment="STACKFORGER_API_INSECURE_TLS_SKIP_VERIFY=$API_INSECURE_TLS_SKIP_VERIFY"
Environment="STACKFORGER_CLOUD_PROVIDER=aws"
Environment="STACKFORGER_CLOUD_REGION=$AWS_REGION"
Environment="STACKFORGER_AWS_ACTIONS_QUEUE_URL=$ACTIONS_QUEUE_URL"
Environment="STACKFORGER_AWS_EC2_INSTANCE_ID=$EC2_INSTANCE_ID"
Environment="STACKFORGER_AWS_SNAPSHOTS_BUCKET_NAME=$SNAPSHOTS_BUCKET_NAME"
Environment="STACKFORGER_AWS_STATE_BUCKET_NAME=$STATE_BUCKET_NAME"
Environment="BAO_ADDR=https://127.0.0.1:8200"
Environment="BAO_CACERT=$TLS_DIR/ca.crt"

ExecStart=/usr/local/bin/stackforger-agent
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

install -m 644 stackforger-agent.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now stackforger-agent

## Cluster initialization
## Only one node should initialize the cluster.
## This is enforced with S3 lockfile.

export BAO_ADDR="https://127.0.0.1:8200"
export BAO_CACERT="$TLS_DIR/ca.crt"

INIT_LOCK_KEY="openbao/$STACK_ID/init-lock"
INIT_COMPLETE_KEY="openbao/$STACK_ID/initialized"

echo "Waiting for OpenBao to be reachable..."
for _ in {1..30}; do
  # Exit code 0 = unsealed, 2 = sealed/uninitialized, both mean reachable
  status_code=$(bao status &>/dev/null; echo $?)
  if [ "$status_code" -eq 0 ] || [ "$status_code" -eq 2 ]; then
    break
  fi
  sleep 5
done

is_initialized() {
  local status
  status=$(bao status -format=json 2>/dev/null) || return 1
  echo "$status" | jq -e '.initialized == true' &>/dev/null
}

if is_initialized; then
  echo "Cluster already initialized, this node will join via retry_join"
else
  # Check for stale lock from previous deployment
  if aws s3api head-object \
    --bucket "$STATE_BUCKET_NAME" \
    --key "$INIT_LOCK_KEY" \
    --region "$AWS_REGION" &>/dev/null; then

    LOCK_HOLDER=$(aws s3 cp "s3://$STATE_BUCKET_NAME/$INIT_LOCK_KEY" - --region "$AWS_REGION" 2>/dev/null | tr -d '[:space:]')

    if [ -n "$LOCK_HOLDER" ]; then
      HOLDER_STATE=$(aws ec2 describe-instances \
        --instance-ids "$LOCK_HOLDER" \
        --region "$AWS_REGION" \
        --query 'Reservations[].Instances[].State.Name' \
        --output text 2>/dev/null)
      EC2_EXIT_CODE=$?

      if [ $EC2_EXIT_CODE -eq 0 ] && { [ "$HOLDER_STATE" = "terminated" ] || [ -z "$HOLDER_STATE" ]; }; then
        echo "Stale lock detected (instance $LOCK_HOLDER is terminated), removing..."
        aws s3 rm "s3://$STATE_BUCKET_NAME/$INIT_LOCK_KEY" --region "$AWS_REGION" || true
        aws s3 rm "s3://$STATE_BUCKET_NAME/$INIT_COMPLETE_KEY" --region "$AWS_REGION" || true
      elif [ $EC2_EXIT_CODE -ne 0 ]; then
        echo "Could not verify lock holder state, assuming lock is valid"
      fi
    fi
  fi

  echo "Cluster not yet initialized, attempting to acquire init lock..."

  echo "$EC2_INSTANCE_ID" > init-lock-body

  if aws s3api put-object \
    --bucket "$STATE_BUCKET_NAME" \
    --key "$INIT_LOCK_KEY" \
    --if-none-match "*" \
    --body init-lock-body \
    --region "$AWS_REGION" 2>/dev/null; then

    echo "Init lock acquired, initializing cluster..."

    INIT_OUTPUT=$(bao operator init \
      -recovery-shares="$OPENBAO_RECOVERY_SHARES" \
      -recovery-threshold="$OPENBAO_RECOVERY_THRESHOLD" \
      -format=json)

    ROOT_TOKEN=$(echo "$INIT_OUTPUT" | jq -r '.root_token')
    RECOVERY_KEYS=$(echo "$INIT_OUTPUT" | jq -r '.recovery_keys_b64 // .unseal_keys_b64 | join(",")')

    SECRET_NAME="openbao-root-token-$STACK_ID_SHORT"
    SECRET_VALUE=$(jq -n \
      --arg root_token "$ROOT_TOKEN" \
      --arg recovery_keys "$RECOVERY_KEYS" \
      '{root_token: $root_token, recovery_keys: $recovery_keys}')

    if aws secretsmanager describe-secret --secret-id "$SECRET_NAME" --region "$AWS_REGION" &>/dev/null; then
      aws secretsmanager put-secret-value \
        --secret-id "$SECRET_NAME" \
        --secret-string "$SECRET_VALUE" \
        --region "$AWS_REGION"
    else
      aws secretsmanager create-secret \
        --name "$SECRET_NAME" \
        --description "OpenBao root token and recovery keys for stack $STACK_ID_SHORT" \
        --secret-string "$SECRET_VALUE" \
        --region "$AWS_REGION"
    fi

    echo "Root token stored in Secrets Manager: $SECRET_NAME"
    echo "Configuring AWS IAM auth..."

    export BAO_TOKEN="$ROOT_TOKEN"

    bao auth enable -path=stackforger-internal aws
    bao policy write stackforger-cluster-operator - <<<"$OPENBAO_POLICY_CLUSTER_OPERATOR"

    bao write auth/stackforger-internal/role/cluster-operator \
      auth_type=iam \
      bound_iam_principal_arn="$OPENBAO_INSTANCE_ROLE_ARN" \
      policies=stackforger-cluster-operator \
      token_ttl=5m \
      token_max_ttl=15m

    echo "AWS IAM auth configured for role: $OPENBAO_INSTANCE_ROLE_ARN"

    echo "Configuring Raft autopilot..."
    bao operator raft autopilot set-config \
      -cleanup-dead-servers=true \
      -min-quorum=3 \
      -dead-server-last-contact-threshold=5m

    unset BAO_TOKEN

    echo "initialized" > init-complete-body
    aws s3api put-object \
      --bucket "$STATE_BUCKET_NAME" \
      --key "$INIT_COMPLETE_KEY" \
      --body init-complete-body \
      --region "$AWS_REGION"

    unset ROOT_TOKEN RECOVERY_KEYS SECRET_VALUE INIT_OUTPUT

    echo "Cluster initialization complete"
  else
    echo "Another node is initializing, waiting for cluster to be ready..."

    for _ in {1..60}; do
      if is_initialized; then
        echo "Cluster initialized, this node will join via retry_join"
        break
      fi
      sleep 5
    done
  fi
fi

## Cleanup

cd "$HOME"
rm -rf /tmp/work

## Mark bootstrapping complete

echo "Bootstrap done"
echo 1 > /var/lib/bootstrap.done
