#!/usr/bin/env bash
#MISE description="Trigger a manual development AMI build"
# SPDX-License-Identifier: MPL-2.0

set -euo pipefail

template=
openbao_version=
ref=main
workflow_ref=main

while [ $# -gt 0 ]; do
  case "$1" in
    --template=*)     template="${1#*=}" ;;
    --ref=*)          ref="${1#*=}" ;;
    --openbao-version=*) openbao_version="${1#*=}" ;;
    --workflow-ref=*) workflow_ref="${1#*=}" ;;
    *)
      echo "unknown argument: $1" >&2
      echo "usage: release_development.sh --template=<openbao|agent> [--openbao-version=VERSION] [--ref=REF] [--workflow-ref=REF]" >&2
      exit 64
      ;;
  esac
  shift
done

: "${template:?--template=<openbao|agent> is required}"

if [ "$template" = openbao ]; then
  : "${openbao_version:?--openbao-version=VERSION is required for OpenBao}"
fi
gh workflow run build-manual.yml --ref "$workflow_ref" -f "template=${template}" -f environment=development -f "ref=${ref}" -f "software_version=$openbao_version"
