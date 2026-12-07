#!/usr/bin/env bash
set -euo pipefail

# The reviewed runner uses a standalone container limit. Here the entire
# service is bounded by systemd, so the container must stay in its cgroup.
if [[ $# -eq 0 || $1 != run ]]; then
  printf 'Shadow runner only permits podman run\n' >&2
  exit 2
fi
shift
args=(run --cgroups=disabled --cgroupns=private --pull=never)
for arg in "$@"; do
  case "$arg" in
    --memory=12g|--cpus=4|--pids-limit=256) ;;
    --memory*|--cpus*|--pids-limit*|--cgroup*|--pull*)
      printf 'Unexpected resource option: %s\n' "$arg" >&2
      exit 2
      ;;
    *) args+=("$arg") ;;
  esac
done
exec "$SUI_SHADOW_PODMAN" "${args[@]}"
