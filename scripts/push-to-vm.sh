#!/usr/bin/env bash
# Run on YOUR PC. Copies this project to the VM over SSH (rsync) so you can test
# without committing or cloning. Only changed files are sent, and files you
# deleted locally are deleted on the VM too.
#
#   ./scripts/push-to-vm.sh
#
# Uses a Host alias from ~/.ssh/config (default: ovh-vm). Override per run:
#   VM_HOST=oracle-vm VM_DIR=other-dir ./scripts/push-to-vm.sh
#
# Never sent: .git/ and everything listed in .pushignore (one pattern per line).
set -euo pipefail

VM_HOST="${VM_HOST:-ovh-vm}"
VM_DIR="${VM_DIR:-crossplane-database}"   # relative to the VM user's home
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

command -v rsync >/dev/null || { echo "rsync is not installed on this PC" >&2; exit 1; }

echo "Pushing to $VM_HOST:$VM_DIR"
ssh "$VM_HOST" "mkdir -p '$VM_DIR' && { command -v rsync >/dev/null || sudo apt-get install -y rsync; }"

EXCLUDES=(--exclude='.git/')
[[ -f "$REPO_ROOT/.pushignore" ]] && EXCLUDES+=(--exclude-from="$REPO_ROOT/.pushignore")

rsync -az --delete --itemize-changes "${EXCLUDES[@]}" "$REPO_ROOT/" "$VM_HOST:$VM_DIR/"

echo "Done. On the VM:  cd $VM_DIR && ./scripts/00-install-tools.sh   (first time)  or  task phase1"
