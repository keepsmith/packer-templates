#!/usr/bin/env bash
#MISE description="Trigger a development AMI cleanup (applies unless --dry-run is passed)"
# SPDX-License-Identifier: MPL-2.0

set -euo pipefail

template=
keep=1
apply=true
workflow_ref=main

while [ $# -gt 0 ]; do
  case "$1" in
    --template=*)     template="${1#*=}" ;;
    --keep=*)         keep="${1#*=}" ;;
    --dry-run)        apply=false ;;
    --workflow-ref=*) workflow_ref="${1#*=}" ;;
    *)
      echo "unknown argument: $1" >&2
      echo "usage: cleanup_development.sh --template=<openbao|agent> [--keep=N] [--dry-run] [--workflow-ref=REF]" >&2
      exit 64
      ;;
  esac
  shift
done

: "${template:?--template=<openbao|agent> is required}"

gh workflow run cleanup-amis.yml --ref "$workflow_ref" -f "template=${template}" -f environment=development -f "keep=${keep}" -f "apply=${apply}"
