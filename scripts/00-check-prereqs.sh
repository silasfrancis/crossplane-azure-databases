#!/usr/bin/env bash
# Checks that the tools needed for the project are installed. Linux only.
# Run scripts/00-install-tools.sh first if anything is missing.
set -euo pipefail

missing=0
for tool in docker kind kubectl helm task jq openssl; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "ok       $tool"
  else
    echo "MISSING  $tool"
    missing=1
  fi
done

if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
  echo "docker is installed but the daemon is not reachable for this user"
  echo "(after the first install, log out and back in or run: newgrp docker)"
  missing=1
fi

echo "arch: $(uname -m)"
exit "$missing"
