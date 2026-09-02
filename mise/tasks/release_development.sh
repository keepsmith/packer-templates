#!/usr/bin/env bash
#MISE description="Trigger a manual development AMI build"

set -euo pipefail

template=
ref=main
workflow_ref=main

while [ $# -gt 0 ]; do
  case "$1" in
    --template=*)     template="${1#*=}" ;;
    --ref=*)          ref="${1#*=}" ;;
    --workflow-ref=*) workflow_ref="${1#*=}" ;;
    *)
      echo "unknown argument: $1" >&2
      echo "usage: release_development.sh --template=<openbao|agent> [--ref=REF] [--workflow-ref=REF]" >&2
      exit 64
      ;;
  esac
  shift
done

: "${template:?--template=<openbao|agent> is required}"

gh workflow run build-manual.yml --ref "$workflow_ref" -f "template=${template}" -f environment=development -f "ref=${ref}"
