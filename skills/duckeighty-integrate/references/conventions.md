# duckeighty conventions

## Hostname format

```
https://<project>-<service>.duckeighty.test
```

`<project>` and `<service>` are both lowercase, hostname-safe identifiers.

## Environment variables at `docker compose up` time

- `COMPOSE_PROJECT_NAME` — Compose's project namespace. Must not contain `/`.
- `DUCKEIGHTY_PROJECT_NAME` — the value interpolated into generated
  hostnames and Traefik router/service IDs. In the common case equal to the
  normalized `COMPOSE_PROJECT_NAME`.

Typical invocation:

```
NAME=feature-foo
COMPOSE_PROJECT_NAME="$NAME" DUCKEIGHTY_PROJECT_NAME="$NAME" \
  docker compose -f compose.yaml -f docker-compose.local.yaml up -d
```

### Inline default (single-instance convenience)

If per-worktree hostnames aren't needed, inline a default in the
override so `docker compose up` works without any shell export:

```yaml
labels:
  - "traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME:-myapp}-web.rule=Host(`${DUCKEIGHTY_PROJECT_NAME:-myapp}-web.duckeighty.test`)"
```

The inline default only kicks in when the env var is empty; exporting
`DUCKEIGHTY_PROJECT_NAME=feature-foo` still overrides it when worktree
isolation is needed.

## Project name normalization

- lowercase
- non-alphanumeric runs collapse to `-`
- trim leading/trailing `-`

Examples:

- `Feature/Foo.Bar` → `feature-foo-bar`
- `release-2026-Q1` → `release-2026-q1`

## Backend port

The integration defaults to `8080`. When the app listens on a different
port, change the value of `traefik.http.services.<router>.loadbalancer.server.port`
in the labels. Do not publish host ports on the app — Traefik handles
ingress via the `shared_ingress` network.

## Network contract

The override expects an externally-managed Docker network named
`shared_ingress`. `./duckeighty.sh up` creates it. If it is missing,
`docker compose up` fails with `network shared_ingress not found`.

## Why label list form is mandatory

Compose expands `${VAR}` inside label values but not inside label keys when
labels are written as a YAML mapping. duckeighty embeds
`${DUCKEIGHTY_PROJECT_NAME}` into the router and service IDs
(`traefik.http.routers.<project>-<service>....`), so the labels must be
written as a list of `"key=value"` strings to get interpolation on the
whole line.

## Wildcard subdomains under one project base

The base `*.duckeighty.test` cert and an exact `Host(...)` rule only handle a
single label (`<project>-<service>.duckeighty.test`). To receive arbitrary
subdomains under one base (`*.<project>.duckeighty.test`), change two things —
DNS already resolves any depth and needs nothing.

**Router rule** — use `HostRegexp` (Traefik v3 takes a raw Go regexp; the v2
`{name:pattern}` template syntax is gone). The doubled backslashes are YAML
escaping, so Traefik receives `\.`:

```yaml
labels:
  - "traefik.enable=true"
  - "traefik.docker.network=shared_ingress"
  - "traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.rule=HostRegexp(`^[a-z0-9-]+\\.${DUCKEIGHTY_PROJECT_NAME}\\.duckeighty\\.test$`)"
  - "traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.entrypoints=websecure"
  - "traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.tls=true"
  - "traefik.http.services.${DUCKEIGHTY_PROJECT_NAME}-web.loadbalancer.server.port=8080"
```

**Certificate** — X.509 `*` matches exactly one label, so the base cert can't
cover a second-level wildcard and `*.*.duckeighty.test` is invalid. The user
issues a dedicated cert from their duckeighty checkout (not the app repo):

```
./duckeighty.sh cert '*.<project>.duckeighty.test'
```

It writes `infra/certs/<base>.pem` and a
`infra/traefik/dynamic/cert-<base>.yaml` snippet; Traefik's file provider
(`watch: true`) loads it by SNI with no restart, and the base cert stays the
default. Run `cert` once per base — one per worktree base when worktrees each
expose their own wildcard.

## Container-to-container calls over `*.duckeighty.test`

Only the host resolves `*.duckeighty.test` — the `/etc/resolver` entry
installed by `duckeighty-init` applies to the macOS host, not to
containers. When a containerized app needs to call another
duckeighty-hosted service (common cases: OIDC discovery against a mock
IdP, webhook delivery to a mock collector, service-to-service HTTPS),
the caller fails twice:

1. **DNS**: the hostname does not resolve inside the container.
2. **TLS**: even once routed, the mkcert local CA is not in the
   container's trust store, so the cert is "signed by unknown
   authority".

Fix both on the **calling** service (not on the callee):

```yaml
services:
  app:
    # Route the duckeighty hostname back to the host, where Traefik (:443)
    # terminates TLS and forwards to the right container.
    extra_hosts:
      - "${DUCKEIGHTY_PROJECT_NAME}-oidc.duckeighty.test:host-gateway"
    # Trust the mkcert local CA so HTTPS verification succeeds.
    # Default path is the macOS CAROOT. On Linux set MKCERT_CAROOT
    # (usually ~/.local/share/mkcert).
    volumes:
      - type: bind
        source: ${MKCERT_CAROOT:-${HOME}/Library/Application Support/mkcert}/rootCA.pem
        target: /usr/local/share/ca-certificates/mkcert.crt
        read_only: true
```

List every callee hostname under `extra_hosts` — one entry per peer.
The CA mount is a one-time cost per service regardless of how many peers
it talks to.

Whether a bind-mounted CA is picked up automatically depends on the
image. Some base images run `update-ca-certificates` on boot, many do
not (e.g. `mcr.microsoft.com/devcontainers/base` — the Microsoft
devcontainer base image — does not). If in doubt, invoke it explicitly
at container start-up:

- plain compose: wrap the service command, e.g.
  `command: sh -c 'update-ca-certificates && exec <original>'`.
- devcontainer: add it to `postStartCommand` — see
  §"devcontainer-based projects" in [../SKILL.md](../SKILL.md).

A bind-mounted cert file only becomes trusted after this runs, so it
must complete before the first outbound HTTPS call.

## Dev-server allowed-hosts gotcha

Dev servers that validate the `Host` header will 403/400 requests
arriving via Traefik unless the duckeighty hostname is whitelisted:

- **Vite**: `server.allowedHosts` in `vite.config.ts`, or the
  `VITE_ALLOWED_HOSTS=.duckeighty.test` env var.
- **Next.js dev**: `allowedDevOrigins` in `next.config.js` on recent
  versions.
- **webpack-dev-server**: `devServer.allowedHosts: 'all'` or an explicit
  list.

Production builds served by a static file server do not have this
restriction — the trap is specific to dev-server-in-container setups,
which is the usual duckeighty workflow.
