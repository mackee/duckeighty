# duckeighty

Duckeighty is a local HTTPS ingress layer for running multiple Docker Compose applications, and multiple worktrees of the same application, on a single machine without forcing the applications themselves to become multi-environment aware.

Duckeighty gives each exposed service a stable local URL in this form:

```text
https://{project_name}-{service_name}.duckeighty.test
```

Examples:

* `https://blog-main-web.duckeighty.test`
* `https://blog-feature-foo-web.duckeighty.test`
* `https://blog-feature-foo-admin.duckeighty.test`

The intended outcome is simple:

* each application service only needs to listen on `8080` inside its container
* the host does not need a growing list of published ports
* multiple worktrees can run at the same time
* existing Compose applications can opt in with a small local override file
* local HTTPS works without public tunnels

This document is written so that both humans and coding agents can implement and validate the system.

---

## What duckeighty does

Duckeighty provides:

* a shared local ingress stack built with Traefik
* local wildcard DNS for `*.duckeighty.test`
* local TLS using a local CA
* a reusable Docker network shared by many Compose projects
* a small per-application `docker-compose.local.yaml` override pattern

Duckeighty does **not** require applications to know about branches, worktrees, or multi-tenant routing. Applications only need to expose an HTTP service inside the container.

---

## How it works

At a high level, duckeighty works like this:

```text
Browser
  -> https://<project>-<service>.duckeighty.test
  -> local DNS resolves *.duckeighty.test to 127.0.0.1
  -> Traefik on the host-facing ingress stack
  -> shared Docker network (shared_ingress)
  -> target service on port 8080 inside a Compose project
```

The architecture has three parts:

1. **Ingress stack**

   * runs Traefik
   * runs local DNS
   * owns the shared Docker network used for ingress
   * terminates TLS using a locally trusted certificate

2. **Application stack**

   * remains a normal Docker Compose app
   * joins the shared ingress network through a local override file
   * adds Traefik labels describing the hostname and backend port

3. **Host setup**

   * trusts a local CA using `mkcert`
   * routes `duckeighty.test` DNS queries to the local DNS service

---

## Naming model

Duckeighty routes services by project name and service name.

Public hostname format:

```text
{project_name}-{service_name}.duckeighty.test
```

### Project name

The Compose project name is the environment boundary. In practice this comes from `COMPOSE_PROJECT_NAME` or `docker compose -p ...`.

Each worktree should use a distinct project name.

Examples:

* `main`
* `feature-foo`
* `feature-login-redesign`

### Service name

The service name is the key under `services:` in the Compose file.

Examples:

* `web`
* `admin`
* `api`

### Project name normalization

Project names should be normalized before being used in hostnames.

Normalization rules:

* lowercase everything
* replace `/` with `-`
* replace `.` with `-`
* optionally replace other non-alphanumeric characters with `-`
* collisions are allowed

Examples:

* `feature/foo` -> `feature-foo`
* `feature.foo` -> `feature-foo`
* `Feature/Foo.Bar` -> `feature-foo-bar`

A practical implementation should pass a normalized value separately, for example as `DUCKEIGHTY_PROJECT_NAME`.

---

## Expected repository layout

A minimal implementation may use a structure like this:

```text
.
├── README.md
├── infra/
│   ├── compose.yaml
│   ├── .env.example
│   ├── traefik/
│   │   ├── traefik.yaml
│   │   └── dynamic/
│   │       └── tls.yaml
│   ├── dns/
│   │   └── ...
│   └── certs/
├── templates/
│   ├── docker-compose.local.yaml
│   └── .env.example
├── scripts/
│   ├── setup-local-ca.sh
│   ├── setup-macos-resolver.sh
│   ├── normalize-project-name.sh
│   ├── ensure-network.sh
│   ├── up-ingress.sh
│   ├── render-hostname.sh
│   └── check-host.sh
└── examples/
    └── simple-app/
        ├── compose.yaml
        ├── docker-compose.local.yaml
        └── app/
```

The exact directory names may change, but the implementation should include:

* an ingress stack
* an application override template
* setup scripts
* at least one runnable example

---

## Ingress stack

The ingress stack is shared across many application stacks.

### Responsibilities

The ingress stack must:

* expose HTTP on `:80`
* expose HTTPS on `:443`
* resolve `*.duckeighty.test` locally
* load a certificate for `duckeighty.test` and `*.duckeighty.test`
* connect to a shared Docker network named `shared_ingress`

### Required services

At minimum, the ingress stack should contain:

* `traefik`
* one DNS service such as `dnsmasq` or `CoreDNS`

### Required Docker network

The shared network must be named:

```text
shared_ingress
```

This network is expected to be a user-defined Docker network that can be reused as an external network by many Compose projects.

---

## Application integration

Each application remains a normal Compose application. Duckeighty integration is added with a local override file.

### Assumptions

The initial implementation assumes:

* the application service listens on `8080`
* the application does not need host-level port publishing
* the application can join an extra Docker network

### Override responsibilities

The local override file should:

* attach the target service to `shared_ingress`
* add Traefik labels
* point Traefik to backend port `8080`

### Conceptual example

```yaml
services:
  web:
    expose:
      - "8080"
    networks:
      default: {}
      shared_ingress: {}
    labels:
      traefik.enable: "true"
      traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.rule: "Host(`${DUCKEIGHTY_PROJECT_NAME}-web.duckeighty.test`)"
      traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.entrypoints: "websecure"
      traefik.http.routers.${DUCKEIGHTY_PROJECT_NAME}-web.tls: "true"
      traefik.http.services.${DUCKEIGHTY_PROJECT_NAME}-web.loadbalancer.server.port: "8080"

networks:
  shared_ingress:
    external: true
    name: shared_ingress
```

This is only a pattern. A production-ready template should avoid accidental name collisions and make the variable contract explicit.

---

## Host setup

Duckeighty needs two host-side pieces:

* local CA trust
* local DNS routing for `duckeighty.test`

### Local CA

The recommended approach is `mkcert`.

The setup flow should:

1. ensure `mkcert` is installed
2. run `mkcert -install`
3. generate a certificate covering:

   * `duckeighty.test`
   * `*.duckeighty.test`
4. place the generated key and certificate where Traefik can read them

Expected output paths may look like this:

```text
infra/certs/duckeighty.test.pem
infra/certs/duckeighty.test-key.pem
```

### Local DNS on macOS

On macOS, the expected model is to use `/etc/resolver/duckeighty.test` so that only `duckeighty.test` queries are sent to the local DNS service.

Example resolver file:

```text
nameserver 127.0.0.1
port 5354
```

The actual port may vary depending on the DNS implementation.

The setup script should create or update this resolver file.

---

## Required scripts

A practical duckeighty implementation should include the following scripts.

### `normalize-project-name.sh`

Input:

* arbitrary project name

Output:

* normalized hostname-safe project name

Responsibilities:

* lowercase
* replace `/` and `.` with `-`
* optionally normalize other special characters

### `render-hostname.sh`

Input:

* project name
* service name

Output:

* `{project_name}-{service_name}.duckeighty.test`

Responsibilities:

* normalize the project name first
* return the final hostname

### `ensure-network.sh`

Responsibilities:

* ensure `shared_ingress` exists
* create it if missing
* be safe to run multiple times

### `setup-local-ca.sh`

Responsibilities:

* verify `mkcert`
* install the local CA
* generate wildcard certificates
* place certificate files in the expected location

### `setup-macos-resolver.sh`

Responsibilities:

* ensure `/etc/resolver` exists
* create or update `/etc/resolver/duckeighty.test`
* point it to the local DNS endpoint

### `up-ingress.sh`

Responsibilities:

* ensure `shared_ingress` exists
* start the ingress Compose stack
* print useful follow-up validation instructions

### `check-host.sh`

Responsibilities:

* verify DNS resolution for a hostname
* verify HTTPS connectivity
* optionally print certificate metadata

---

## Required Traefik behavior

The implementation must configure Traefik so that:

* Docker labels are used for dynamic routing
* only explicitly labeled services are exposed
* HTTPS entrypoint is used for public routes
* the local wildcard certificate is loaded through the file provider
* backend traffic is forwarded to port `8080`

Recommended Traefik behavior:

* `exposedByDefault=false`
* a `web` entrypoint on `:80`
* a `websecure` entrypoint on `:443`
* Docker provider enabled
* file provider enabled

---

## Required DNS behavior

The DNS service must answer local queries for:

* `*.duckeighty.test`
* optionally `duckeighty.test`

and return:

* `127.0.0.1`

The implementation may use either:

* `dnsmasq`
* `CoreDNS`

The initial version only needs one of them.

---

## Example usage

### 1. Set up local CA

```bash
./scripts/setup-local-ca.sh
```

### 2. Set up macOS resolver

```bash
./scripts/setup-macos-resolver.sh
```

### 3. Start ingress

```bash
./scripts/up-ingress.sh
```

### 4. Start an app under a project name

```bash
COMPOSE_PROJECT_NAME=feature/foo \
DUCKEIGHTY_PROJECT_NAME=$(./scripts/normalize-project-name.sh "feature/foo") \
docker compose -f compose.yaml -f docker-compose.local.yaml up -d
```

### 5. Access the service

```text
https://feature-foo-web.duckeighty.test
```

### 6. Start another worktree in parallel

```bash
COMPOSE_PROJECT_NAME=feature/bar \
DUCKEIGHTY_PROJECT_NAME=$(./scripts/normalize-project-name.sh "feature/bar") \
docker compose -f compose.yaml -f docker-compose.local.yaml up -d
```

Now both should coexist:

* `https://feature-foo-web.duckeighty.test`
* `https://feature-bar-web.duckeighty.test`

---

## Validation expectations

A correct implementation should make all of the following true:

1. The ingress stack starts successfully.
2. `shared_ingress` exists and is reusable.
3. The wildcard certificate is trusted by the browser.
4. `*.duckeighty.test` resolves locally to `127.0.0.1`.
5. An example app listening on `8080` becomes reachable through Traefik.
6. The same app can be started twice with two project names.
7. The two resulting hostnames route to two distinct environments.
8. The application itself does not need branch-aware or worktree-aware logic.

---

## Example implementation targets

A minimal complete implementation should include:

* one ingress stack under `infra/`
* one reusable application override template under `templates/`
* one simple example app under `examples/simple-app/`
* setup scripts under `scripts/`

The example app should:

* listen on `8080`
* return enough identifying information to distinguish environments
* be easy to run twice under different project names

---

## Testing guidance

A coding agent implementing duckeighty should verify at least the following.

### Script-level checks

* project name normalization works as documented
* hostname rendering matches the naming model
* setup scripts are idempotent when practical

### End-to-end checks

1. start ingress
2. start one example app
3. resolve `foo-web.duckeighty.test`
4. verify HTTPS works
5. start the same example app under a second project name
6. verify that the second hostname reaches the second environment

### Manual checks

* no browser certificate warning
* `curl https://foo-web.duckeighty.test` succeeds
* stopping an app does not stop ingress
* stopping ingress does not destroy app stacks

---

## References

The following projects and ideas are directly relevant to duckeighty.

### sptth

`sptth` is a strong conceptual reference for this project.

Repository:

* `https://github.com/Jxck/sptth`

Why it matters:

* it combines local DNS, local CA, and local reverse proxying
* it demonstrates the value of using real-looking local hostnames instead of `localhost`
* it validates the general shape of the problem duckeighty is solving

Duckeighty differs in one key way: it is designed specifically around **Docker Compose applications**, **shared Docker networking**, and **multiple concurrent worktrees**.

### mkcert

Repository:

* `https://github.com/FiloSottile/mkcert`

Why it matters:

* it provides a practical local CA workflow
* it avoids public certificate issuance for local-only environments
* it is a good fit for browser-trusted local HTTPS

### Traefik Docker provider

Documentation:

* `https://doc.traefik.io/traefik/providers/docker/`

Why it matters:

* duckeighty relies on label-driven routing
* services can be exposed without publishing host ports individually

### Docker Compose project isolation

Documentation:

* `https://docs.docker.com/compose/how-tos/project-name/`
* `https://docs.docker.com/compose/how-tos/networking/`

Why it matters:

* worktree separation depends on distinct Compose project names
* shared ingress depends on a reusable external Docker network

---

## Implementation notes for coding agents

When implementing duckeighty, prefer these choices:

* keep the ingress stack separate from application stacks
* treat `shared_ingress` as a reusable external network
* generate a normalized `DUCKEIGHTY_PROJECT_NAME` outside Compose
* keep applications simple and assume backend port `8080`
* implement one working end-to-end example before generalizing further

The most important property of duckeighty is this:

> Applications should remain ordinary HTTP services. Duckeighty absorbs HTTPS, wildcard DNS, project separation, and host-based routing outside the applications.

---

## Use from an AI coding agent

Duckeighty ships three skills that follow the open SKILL.md spec, so they
work across Claude Code, Cursor, Codex, Gemini CLI, Antigravity, and any
other agent that supports the format:

| Skill                   | Purpose                                                                                                         |
| :---------------------- | :-------------------------------------------------------------------------------------------------------------- |
| `duckeighty-init`       | One-time per-host bootstrap: clone duckeighty, install mkcert CA, install the macOS resolver, start ingress.    |
| `duckeighty-doctor`     | Read-only diagnosis: which of network / traefik / dnsmasq / resolver / DNS / CA / HTTPS is actually working.    |
| `duckeighty-integrate`  | Per-app: generate `docker-compose.local.yaml` so the app routes through `*.duckeighty.test`.                    |

The names are prefixed to avoid collisions with generic `init` / `doctor`
skills shipped by other tools or by the host agent itself.

### Install via `gh skill` (recommended, cross-agent)

```bash
# Claude Code, user scope (also: --agent cursor / --agent codex / --agent gemini)
gh skill install mackee/duckeighty duckeighty-init      --agent claude-code --scope user
gh skill install mackee/duckeighty duckeighty-doctor    --agent claude-code --scope user
gh skill install mackee/duckeighty duckeighty-integrate --agent claude-code --scope project

# Agent-agnostic fallback (writes to .agents/skills/<name>/)
gh skill install mackee/duckeighty duckeighty-init      --scope user
gh skill install mackee/duckeighty duckeighty-doctor    --scope user
gh skill install mackee/duckeighty duckeighty-integrate --scope project
```

`duckeighty-init` and `duckeighty-doctor` are host-wide operations, so
installing them at `user` scope is the natural fit. `duckeighty-integrate`
is per-app, so `project` scope keeps it with the repo it's used in.

### Install via Claude Code plugin marketplace (Claude Code only)

```
/plugin marketplace add mackee/duckeighty
/plugin install duckeighty@duckeighty
```

Claude Code additionally namespaces plugin-installed skills under the
plugin name: `/duckeighty:duckeighty-init`, `/duckeighty:duckeighty-doctor`,
`/duckeighty:duckeighty-integrate`.

### Typical flow

1. `duckeighty-init` — once per developer machine.
2. `duckeighty-integrate` — once per app repo, creates
   `docker-compose.local.yaml`. Added to `.git/info/exclude` by default
   so it stays out of `git status`.
3. `duckeighty-doctor` — any time a URL 404s, NXDOMAINs, or TLS fails,
   to find the single next command to run.

The canonical templates that `duckeighty-integrate` emits live under
`skills/duckeighty-integrate/references/` so they travel with the skill
regardless of distribution path.
