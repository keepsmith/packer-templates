#!/usr/bin/env bash
#MISE description="Trigger a manual development AMI build"

set -euo pipefail

gh workflow run build-manual.yml --ref main -f environment=development -f "ref=${1:-main}"
