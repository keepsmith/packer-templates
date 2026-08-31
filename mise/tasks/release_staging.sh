#!/usr/bin/env bash
#MISE description="Trigger a manual staging AMI build"

set -euo pipefail

gh workflow run build-manual.yml --ref main -f environment=staging -f "ref=${1:-main}"
