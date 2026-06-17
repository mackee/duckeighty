#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

cmd_setup_ca() {
  command -v mkcert >/dev/null || { echo "install mkcert first: brew install mkcert nss" >&2; exit 1; }
  mkcert -install
  cd "$ROOT/infra/certs"
  # The base cert covers the apex and the single-label wildcard only. X.509 `*`
  # matches exactly one label (`*.*.duckeighty.test` is invalid), so a project
  # that needs arbitrary subdomains under its own base — `*.<project>.duckeighty.test`
  # — issues a dedicated cert with the `cert` subcommand instead of being baked
  # in here.
  mkcert -cert-file duckeighty.test.pem -key-file duckeighty.test-key.pem \
    duckeighty.test "*.duckeighty.test"
}

cmd_cert() {
  [ "$#" -ge 1 ] || { echo "usage: duckeighty.sh cert <hostname> [hostname...]" >&2; exit 1; }
  command -v mkcert >/dev/null || { echo "install mkcert first: brew install mkcert nss" >&2; exit 1; }
  # Derive a filesystem-safe slug from the first name; the leading `*.` is
  # dropped since the wildcard only ever names files here.
  local slug
  slug=$(printf '%s' "$1" | sed -e 's/^\*\.//' -e 's/[^A-Za-z0-9._-]/-/g')
  cd "$ROOT/infra/certs"
  mkcert -cert-file "$slug.pem" -key-file "$slug-key.pem" "$@"
  # Hand Traefik a file-provider snippet for this cert. `watch: true` loads the
  # new file with no restart, and certificates from every dynamic file are
  # merged, so each project owns an isolated cert with no central edits. Traefik
  # picks the most specific cert by SNI; the apex cert stays the default.
  cat > "$ROOT/infra/traefik/dynamic/cert-$slug.yaml" <<EOF
tls:
  certificates:
    - certFile: /certs/$slug.pem
      keyFile: /certs/$slug-key.pem
EOF
  echo "issued cert for: $*"
  echo "  -> infra/certs/$slug.pem (loaded via infra/traefik/dynamic/cert-$slug.yaml)"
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
usage: duckeighty.sh <setup-ca|setup-resolver|up|cert|check> [args]

  cert <hostname> [hostname...]   issue a locally trusted cert for the given
                                  names and load it into Traefik. Quote the
                                  wildcard: cert '*.myproj.duckeighty.test'
EOF
}

case "${1:-help}" in
  setup-ca)       cmd_setup_ca ;;
  setup-resolver) cmd_setup_resolver ;;
  up)             cmd_up ;;
  cert)           shift; cmd_cert "$@" ;;
  check)          shift; cmd_check "$@" ;;
  help|-h|--help) usage ;;
  *)              usage; exit 1 ;;
esac
