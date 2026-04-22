---
name: doctor
description: >-
  Diagnose whether the duckeighty local HTTPS ingress is correctly set up
  on this host. Checks the shared_ingress Docker network, traefik and
  dnsmasq containers, the macOS /etc/resolver entry, local CA trust, DNS
  resolution for *.duckeighty.test, and HTTPS reachability of traefik.
  Produces a checklist and the one command needed to fix whatever failed.
  Does not mutate any state.
  TRIGGER: the user reports that a *.duckeighty.test URL returns 404,
  NXDOMAIN, a TLS error, or connection refused; asks to check whether
  duckeighty is running; asks to debug the ingress; or is about to use
  the integrate skill and wants to confirm the stack is up first.
  SKIP: issues unrelated to the ingress path (e.g. the user is debugging
  application logic, not routing / DNS / TLS).
allowed-tools:
  - Bash
  - Read
---

# duckeighty: doctor

Run the checks below in order. For each, run the exact command, judge the
result, and note the single fix command if it fails. At the end, produce
a compact table (check / status / fix) and point the user to the single
next action.

This skill only diagnoses. Do not run `setup-ca`, `setup-resolver`, or
`up` from here — direct the user to the init skill or the manual command.

When a fix command is `./duckeighty.sh …`, the user needs to run it from
their duckeighty checkout. Resolve that path before printing the fix, in
this order: `$DUCKEIGHTY_CHECKOUT`, `ghq list --full-path github.com/mackee/duckeighty`,
`~/src/github.com/mackee/duckeighty`, `~/ghq/github.com/mackee/duckeighty`,
`~/.duckeighty`. If none match, tell the user to run the init skill
first instead of guessing.

## 1. Docker is usable

```
docker version --format '{{.Server.Version}}'
```

Fails → "Start Docker Desktop (or your Docker daemon) and re-run."

## 2. `shared_ingress` network exists

```
docker network inspect shared_ingress >/dev/null 2>&1 && echo ok || echo missing
```

`missing` → "Run `./duckeighty.sh up` from the duckeighty checkout. It
creates the network before `compose up`."

## 3. Traefik is running and joined to `shared_ingress`

```
docker ps --filter 'name=traefik' --format '{{.Names}}\t{{.Networks}}\t{{.Status}}'
```

Expect at least one row whose Networks column contains `shared_ingress`.
If traefik is not running → same fix as #2. If it is running but not on
`shared_ingress`, the user's ingress compose has diverged from upstream.

## 4. dnsmasq is running

```
docker ps --filter 'ancestor=dockurr/dnsmasq' --format '{{.Names}}\t{{.Status}}'
```

Expect one running container. Not running → `./duckeighty.sh up`.

## 5. macOS resolver entry

```
test -f /etc/resolver/duckeighty.test && cat /etc/resolver/duckeighty.test
```

Expect:

```
nameserver 127.0.0.1
port 5354
```

Missing or wrong → "Run `./duckeighty.sh setup-resolver` (sudo required,
one-time)."

## 6. DNS actually answers

```
dig +short @127.0.0.1 -p 5354 probe.duckeighty.test
```

Expect `127.0.0.1`. Empty or timeout → dnsmasq is not listening on
5354/udp on 127.0.0.1. Check `docker logs <dnsmasq container>`; confirm
the published ports in `infra/compose.yaml` are intact.

## 7. Local CA is trusted

```
mkcert -CAROOT
ls "$(mkcert -CAROOT)/rootCA.pem" 2>/dev/null
```

Both must succeed. Missing → `./duckeighty.sh setup-ca`.
If `mkcert` itself is missing, ask the user to install it:
`brew install mkcert nss`.

## 8. HTTPS path reaches Traefik

```
curl -sI https://no-such-app.duckeighty.test/ | head -1
```

A `HTTP/2 404` response from Traefik is the happy path: DNS + TLS both
work, and the hostname just has no matching router yet. Other failures:

- `curl: (6) Could not resolve host` → step 5 or 6 failed
- TLS / certificate errors → step 7 failed, or the user did not restart
  the browser / shell after installing the CA
- `curl: (7) Failed to connect` → step 3 failed, or ports 80/443 are
  occupied by another process

## Report format

```
check                          status    fix
1. docker daemon               OK        —
2. shared_ingress network      OK        —
3. traefik container           OK        —
4. dnsmasq container           OK        —
5. /etc/resolver/…             MISSING   ./duckeighty.sh setup-resolver
6. DNS resolution              FAIL      (after step 5)
7. mkcert local CA             OK        —
8. HTTPS reaches traefik       FAIL      (after step 5)
```

End with the single first command the user should run. Do not dump all
per-step fixes when one upstream fix unblocks the rest.
