#!/usr/bin/env bash
# Installs everything the project needs on a fresh Linux VM:
# base packages, docker, kubectl, kind, helm and go-task.
# Safe to re-run: tools that are already present are skipped.
#
# Optional pins (default is the latest stable of each):
#   KUBECTL_VERSION=v1.34.1 KIND_VERSION=v0.30.0 TASK_VERSION=v3.44.0 HELM_VERSION=v3.19.0
set -euo pipefail

BIN_DIR="/usr/local/bin"

case "$(uname -m)" in
  x86_64)        ARCH="amd64" ;;
  aarch64|arm64) ARCH="arm64" ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

if [[ $EUID -eq 0 ]]; then SUDO=""; else SUDO="sudo"; fi

have() { command -v "$1" >/dev/null 2>&1; }

install_base_packages() {
  local pkgs=(curl ca-certificates tar gzip unzip openssl git jq rsync)
  if have apt-get; then
    $SUDO apt-get update -y
    $SUDO apt-get install -y "${pkgs[@]}"
  elif have dnf; then
    $SUDO dnf install -y "${pkgs[@]}"
  elif have yum; then
    $SUDO yum install -y "${pkgs[@]}"
  else
    echo "no supported package manager (apt-get, dnf, yum); install ${pkgs[*]} yourself" >&2
    exit 1
  fi
}

install_docker() {
  if have docker; then echo "skip     docker"; else
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
    $SUDO sh /tmp/get-docker.sh
    rm -f /tmp/get-docker.sh
  fi
  $SUDO systemctl enable --now docker
  if [[ $EUID -ne 0 ]] && ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    $SUDO usermod -aG docker "$USER"
    NEED_RELOGIN=1
  fi
}

install_kubectl() {
  if have kubectl; then echo "skip     kubectl"; return; fi
  local v="${KUBECTL_VERSION:-$(curl -fsSL https://dl.k8s.io/release/stable.txt)}"
  curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/${v}/bin/linux/${ARCH}/kubectl"
  $SUDO install -m 0755 /tmp/kubectl "$BIN_DIR/kubectl"
  rm -f /tmp/kubectl
}

install_kind() {
  if have kind; then echo "skip     kind"; return; fi
  local url="https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-${ARCH}"
  if [[ -n "${KIND_VERSION:-}" ]]; then
    url="https://github.com/kubernetes-sigs/kind/releases/download/${KIND_VERSION}/kind-linux-${ARCH}"
  fi
  curl -fsSLo /tmp/kind "$url"
  $SUDO install -m 0755 /tmp/kind "$BIN_DIR/kind"
  rm -f /tmp/kind
}

install_helm() {
  if have helm; then echo "skip     helm"; return; fi
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 -o /tmp/get-helm.sh
  chmod 700 /tmp/get-helm.sh
  if [[ -n "${HELM_VERSION:-}" ]]; then
    $SUDO env HELM_INSTALL_DIR="$BIN_DIR" /tmp/get-helm.sh --version "$HELM_VERSION"
  else
    $SUDO env HELM_INSTALL_DIR="$BIN_DIR" /tmp/get-helm.sh
  fi
  rm -f /tmp/get-helm.sh
}

install_task() {
  if have task; then echo "skip     task"; return; fi
  local args=(-d -b "$BIN_DIR")
  [[ -n "${TASK_VERSION:-}" ]] && args+=("$TASK_VERSION")
  curl -fsSL https://taskfile.dev/install.sh -o /tmp/task-install.sh
  $SUDO sh /tmp/task-install.sh "${args[@]}"
  rm -f /tmp/task-install.sh
}

NEED_RELOGIN=0

install_base_packages
install_docker
install_kubectl
install_kind
install_helm
install_task

echo
echo "Installed versions:"
docker --version
kubectl version --client
kind version
helm version --short
task --version

if [[ "$NEED_RELOGIN" -eq 1 ]]; then
  echo
  echo "You were added to the docker group. Log out and back in (or run: newgrp docker)"
  echo "before running 'task phase1', otherwise docker will say permission denied."
fi
