#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

cmd_setup_ca() {
  command -v mkcert >/dev/null || { echo "install mkcert first: brew install mkcert nss" >&2; exit 1; }
  mkcert -install
  cd "$ROOT/infra/certs"
  mkcert -cert-file duckeighty.test.pem -key-file duckeighty.test-key.pem duckeighty.test "*.duckeighty.test"
}

cmd_setup_resolver() {
  [ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 1; }
  sudo mkdir -p /etc/resolver
  printf 'nameserver 127.0.0.1\nport 5354\n' | sudo tee /etc/resolver/duckeighty.test >/dev/null
}

cmd_up() {
  docker network inspect shared_ingress >/dev/null 2>&1 || docker network create shared_ingress
  docker compose -f "$ROOT/infra/compose.yaml" up -d
}

cmd_check() {
  local host=$1
  dig +short @127.0.0.1 -p 5354 "$host"
  curl -sS -o /dev/null -w 'HTTP %{http_code}\n' "https://$host/"
}

usage() {
  cat <<'EOF'
usage: duckeighty.sh <setup-ca|setup-resolver|up|check> [args]
EOF
}

case "${1:-help}" in
  setup-ca)       cmd_setup_ca ;;
  setup-resolver) cmd_setup_resolver ;;
  up)             cmd_up ;;
  check)          shift; cmd_check "$@" ;;
  help|-h|--help) usage ;;
  *)              usage; exit 1 ;;
esac
