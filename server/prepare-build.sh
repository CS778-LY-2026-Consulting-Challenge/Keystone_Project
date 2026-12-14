#!/usr/bin/env bash
# Run from the repository root with a fresh staging directory.
set -euo pipefail

destination=${1:?Pass the server build directory}
mkdir -p "$destination"

# Keep paths relative to the root so Compose and npm see the same layout as CI.
rsync --recursive --relative --times \
  package.json package-lock.json \
  server/package.json loadtest/package.json shared/package.json admin-dashboard/package.json \
  server/compose.yaml server/Dockerfile server/Dockerfile.dockerignore server/src \
  "$destination/"
