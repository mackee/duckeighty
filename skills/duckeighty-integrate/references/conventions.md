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
