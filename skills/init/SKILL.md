---
name: init
description: >-
  Bootstrap a host for duckeighty: clone the duckeighty repository locally
  if it is missing, trust the mkcert local CA, install the macOS
  /etc/resolver entry for *.duckeighty.test, and bring up the shared
  traefik + dnsmasq ingress stack. After one invocation per host, every
  app repo only needs the integrate skill to generate its
  docker-compose.local.yaml.
  TRIGGER: the user is new to duckeighty, has never run ./duckeighty.sh
  up, asks to "set up duckeighty" / "install the local HTTPS ingress",
  or the doctor skill reported several failing checks at once.
  SKIP: the user already has a working duckeighty checkout and a running
  ingress (run the doctor skill first if unsure).
allowed-tools:
  - Bash
  - Read
---

# duckeighty: init (one-time per-host ingress bootstrap)

This skill walks the user through the four steps needed to make
`https://*.duckeighty.test` resolvable and TLS-trusted on their machine.
The ingress stack is host-wide: one install per developer, shared by
every app repo they work in.

## Confirm prerequisites before starting

1. macOS. The current duckeighty resolver step writes to `/etc/resolver/`,
   which is macOS-specific.
2. Docker daemon is running (`docker version` succeeds).
3. `mkcert` is installed. If not:

   ```
   brew install mkcert nss
   ```

   Install it and confirm before proceeding.

## Step 1 — clone (or locate) duckeighty

Default checkout path: `${HOME}/.duckeighty`. Let the user override; just
make the chosen path explicit for every later step so doctor / init can
find it again.

```
CHECKOUT="${HOME}/.duckeighty"
if [ ! -d "$CHECKOUT/.git" ]; then
  git clone https://github.com/mackee/duckeighty "$CHECKOUT"
fi
cd "$CHECKOUT"
```

If the directory exists but is not a git clone, ask the user — do not
overwrite.

## Step 2 — install local CA and wildcard certificate

```
./duckeighty.sh setup-ca
```

This runs `mkcert -install` (installs the mkcert root CA into the system
keychain) and writes `infra/certs/duckeighty.test.pem` +
`infra/certs/duckeighty.test-key.pem`. Do not re-run on every init; only
run when certs are missing or the user explicitly asks to re-issue.

If `mkcert -install` asks for a password, that is the normal macOS
keychain prompt — proceed.

## Step 3 — install the macOS resolver entry (sudo)

```
./duckeighty.sh setup-resolver
```

This writes `/etc/resolver/duckeighty.test` pointing at `127.0.0.1:5354`.
It needs `sudo`. Tell the user the command and what it writes before
running it — do not silently escalate.

Browser restart is usually not required, but if the user opened
`https://*.duckeighty.test` before setup the browser may cache the
failure; suggest a tab reload.

## Step 4 — bring up the ingress stack

```
./duckeighty.sh up
```

This creates the external `shared_ingress` network (if missing) and runs
`docker compose -f infra/compose.yaml up -d`. After this, two containers
should be running with `restart: unless-stopped`:

- `infra-traefik-1` — reverse proxy + TLS terminator on 127.0.0.1:80 / 443
- `infra-dnsmasq-1` — DNS for `*.duckeighty.test` on 127.0.0.1:5354

Both survive reboots as long as Docker restarts.

## Step 5 — verify

Suggest running the doctor skill next, or manually:

```
"$CHECKOUT"/duckeighty.sh check probe.duckeighty.test
```

Expected output:

```
127.0.0.1
HTTP 404
```

The 404 means TLS + DNS + Traefik all work and the hostname simply has no
router yet — which is correct before any app is onboarded.

## After init

From any application repo with a `compose.yaml`, use the integrate skill
to generate `docker-compose.local.yaml`. The ingress stack stays running
in the background; no per-app changes under `infra/` are ever needed.

## Do not

- Do not re-run `setup-ca` on every init call. Re-issuing the CA forces
  the user to re-trust it in every browser. Only re-run when the certs
  are actually missing or expired.
- Do not run these commands from inside a random application repo — they
  must run in the duckeighty checkout (`$CHECKOUT`).
- Do not copy `infra/` into the user's app repo. The ingress is host-wide
  and shared; duplication breaks the port 80/443 assumption.
- Do not silently run `sudo`. Surface the command, explain what it writes,
  ask before proceeding.
