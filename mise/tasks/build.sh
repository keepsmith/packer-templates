#!/usr/bin/env bash
#USAGE arg "<aws_profile>" help="AWS profile to authenticate with"
#MISE description="Build and publish using provided AWS profile"
#MISE alias="b"

set -euo pipefail

# Packer seems to fail with spurious errors when using STS credentials.
# Static credentials work fine.
eval $(aws configure export-credentials --profile ${usage_aws_profile} --format env)

packer build .
