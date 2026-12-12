#!/usr/bin/env bash
# Set up the lab on a fresh Linux machine. Safe to run again: each step skips
# what already exists.
#
#   ./tools/bootstrap.sh            # tools + cluster + app  (lab sheet 4 state)
#   ./tools/bootstrap.sh tools      # check and install kind and kubectl only
#   ./tools/bootstrap.sh cluster    # create the kind cluster and deploy k8s/
#   ./tools/bootstrap.sh argocd     # install Argo CD, apply cluster/argocd-app.yaml (lab sheet 5)
#   ./tools/bootstrap.sh check      # only report what is installed
#
# Needs: Docker (installed and running), git, curl, openssl. No sudo: binaries
# go to ~/.local/bin.

set -euo pipefail

KIND_VERSION="v0.33.0"
CLUSTER="scoreboard"
BIN_DIR="${HOME}/.local/bin"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log()  { printf '\033[1m==> %s\033[0m\n' "$*"; }
ok()   { printf '  \033[32mok\033[0m      %s\n' "$*"; }
miss() { printf '  \033[31mmissing\033[0m %s\n' "$*"; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)          ARCH=amd64 ;;
  Linux-aarch64|Linux-arm64) ARCH=arm64 ;;
  *) die "unsupported system $(uname -s)-$(uname -m): this script supports Linux only" ;;
esac

# --- tools -------------------------------------------------------------------

check_tools() {
  log "Checking tools"
  local missing=0 t
  for t in git docker curl openssl python3 kind kubectl; do
    if have "$t"; then ok "$t"; else miss "$t"; missing=1; fi
  done
  if have docker; then
    if docker info >/dev/null 2>&1; then ok "docker daemon is running"
    else miss "docker daemon: start Docker, or add your user to the docker group"; missing=1; fi
  fi
  return "$missing"
}

install_tools() {
  mkdir -p "$BIN_DIR"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo "  note: add $BIN_DIR to your PATH:  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.bashrc"
       export PATH="$BIN_DIR:$PATH" ;;
  esac

  for t in git docker curl openssl python3; do
    have "$t" || die "$t is not installed. Install it with your package manager (for Docker: https://docs.docker.com/engine/install/)."
  done
  docker info >/dev/null 2>&1 || die "Docker is installed but not reachable. Start it, or run: sudo usermod -aG docker \$USER (then log in again)."

  if have kind; then
    ok "kind already installed ($(kind version | cut -d' ' -f1-2))"
  else
    log "Installing kind $KIND_VERSION"
    tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/kind" "https://github.com/kubernetes-sigs/kind/releases/download/${KIND_VERSION}/kind-linux-${ARCH}"
    install -m 0755 "$tmp/kind" "$BIN_DIR/kind"; rm -rf "$tmp"
    ok "kind installed in $BIN_DIR"
  fi

  if have kubectl; then
    ok "kubectl already installed"
  else
    log "Installing kubectl (latest stable)"
    tmp="$(mktemp -d)"
    ver="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
    curl -fsSL -o "$tmp/kubectl" "https://dl.k8s.io/release/${ver}/bin/linux/${ARCH}/kubectl"
    install -m 0755 "$tmp/kubectl" "$BIN_DIR/kubectl"; rm -rf "$tmp"
    ok "kubectl $ver installed in $BIN_DIR"
  fi
}

# --- cluster (lab sheet 4) ---------------------------------------------------

setup_cluster() {
  have kind && have kubectl || die "kind or kubectl is missing: run ./tools/bootstrap.sh tools first"
  cd "$ROOT"

  if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    ok "cluster '$CLUSTER' already exists"
  else
    log "Creating the kind cluster '$CLUSTER' (1-3 minutes)"
    kind create cluster --name "$CLUSTER" --config cluster/kind.yaml
  fi
  kubectl config use-context "kind-$CLUSTER" >/dev/null
  kubectl wait --for=condition=Ready node --all --timeout=180s

  log "Deploying the scoreboard from k8s/"
  kubectl apply -f k8s/namespace.yaml
  if kubectl -n scoreboard get secret scoreboard-admin >/dev/null 2>&1; then
    ok "secret scoreboard-admin already exists"
  else
    kubectl -n scoreboard create secret generic scoreboard-admin \
      --from-literal=token="$(openssl rand -hex 24)"
  fi
  kubectl apply -f k8s/
  kubectl -n scoreboard rollout status deploy/scoreboard --timeout=180s
  ok "scoreboard answers on http://localhost:8080  (try: ./tools/smoke.sh localhost:8080)"
}

# --- Argo CD (lab sheet 5) ---------------------------------------------------

setup_argocd() {
  have kubectl || die "kubectl is missing: run ./tools/bootstrap.sh tools first"
  cd "$ROOT"
  kubectl cluster-info >/dev/null 2>&1 || die "no cluster reachable: run ./tools/bootstrap.sh cluster first"

  log "Installing Argo CD"
  kubectl get namespace argocd >/dev/null 2>&1 || kubectl create namespace argocd
  kubectl apply -n argocd --server-side --force-conflicts \
    -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml >/dev/null
  kubectl -n argocd wait --for=condition=available deploy --all --timeout=300s

  if [ -f cluster/argocd-app.yaml ]; then
    log "Applying cluster/argocd-app.yaml"
    echo "  note: Argo CD reads the 'deploy' branch on GitHub, so it must be pushed."
    kubectl apply -f cluster/argocd-app.yaml
    ok "watch it with: kubectl -n argocd get application scoreboard -w"
  else
    echo "  cluster/argocd-app.yaml not found yet: create it (lab sheet 5, Part A), then run:"
    echo "    kubectl apply -f cluster/argocd-app.yaml"
  fi
}

# --- main --------------------------------------------------------------------

step="${1:-all}"
case "$step" in
  check)   check_tools || exit 1 ;;
  tools)   install_tools; check_tools ;;
  cluster) setup_cluster ;;
  argocd)  setup_argocd ;;
  all)     install_tools; check_tools; setup_cluster ;;
  -h|--help|help) sed -n '2,13p' "$0" ;;
  *) die "unknown step '$step' (use: all | tools | cluster | argocd | check)" ;;
esac
