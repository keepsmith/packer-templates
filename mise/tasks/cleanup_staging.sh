#!/usr/bin/env bash
#MISE description="Trigger a staging AMI cleanup (dry run unless apply=true)"

set -euo pipefail

gh workflow run cleanup-amis.yml --ref main -f environment=staging -f "keep=${1:-2}" -f "apply=${2:-false}"
