#!/usr/bin/env bash
#MISE description="Build and publish AMIs"
#MISE alias="b"

set -euo pipefail

# Packer seems to fail with spurious errors when using STS credentials.
# Static credentials work fine.
eval $(aws configure export-credentials --format env)

packer build .
