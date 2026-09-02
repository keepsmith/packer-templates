#!/usr/bin/env bash
#MISE description="Build and publish an AMI from a template directory"
#MISE alias="b"

set -euo pipefail

template="${1:?usage: build.sh <template-dir, e.g. openbao-aws or agent-aws>}"

# Packer seems to fail with spurious errors when using STS credentials.
# Static credentials work fine.
eval "$(aws configure export-credentials --format env)"

cd "$template"
packer build .
