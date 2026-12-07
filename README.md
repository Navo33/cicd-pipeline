# cicd-pipeline

[![Pipeline](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml/badge.svg?branch=main)](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml)

GitHub Actions pipeline in clearly named stages. Feature branches and `dev` only get **integration checks** (lint, unit tests, Docker build check). A **merge to `main`** releases: build and publish the image, deploy to staging, smoke test, acceptance tests, then wait for review approval before production. Every stage is its own job, so the Actions graph shows exactly where a run is or failed. The image is built once per `main` commit, and production gets that same image.

## Branch strategy

| Event | Stages that run |
|---|---|
| PR into `dev` or `main`, push to `dev` | 1 Trigger, 2 Lint + Unit tests, 3 Build (check only, nothing is published) |
| Merge / push to `main` | 1–3 → 4 Publish → 5 Deploy to staging → 6 Smoke test → 7 Acceptance tests → 8 Mark `staging-passed-<sha>` (or **Roll back**) → 9 Review approval, then release to production |

```bash
git checkout -b feature/x dev
# ...work, commit, push...
gh pr create --base dev --fill                       # integration checks run on the PR
gh pr merge                                          # dev: checks only, nothing deployed
gh pr create --base main --head dev --title "Release"
gh pr merge                                          # main: staging deploy, tests, then review gate
```

Any merge method works: the image is built from the commit that lands on `main`.

## Pipeline

```mermaid
flowchart LR
    T[1 Trigger] --> L[2 Lint]
    T --> U[2 Unit tests]
    L --> B[3 Build image]
    U --> B
    B -- merge to main --> P[4 Publish to GHCR<br/>:sha]
    P --> D[5 Deploy to staging]
    D --> S[6 Smoke test<br/>/health = sha]
    S --> A[7 Acceptance tests<br/>HTTP + Playwright]
    A -- pass --> M[8 Mark staging-passed-sha]
    D -. fail .-> R[Roll back staging]
    S -. fail .-> R
    A -. fail .-> R
    M --> G{{Review approval<br/>env: production}} --> PR[9 Release<br/>retag release-sha]
```

Branches: `feature/*` → PR → `dev` (checks only) → PR → `main` (staging, then production after review).

### Stage by stage

| # | Stage (job) | Runs on | What & why |
|---|---|---|---|
| 1 | **Trigger** | everything | Logs the event, branch and commit so every run is traceable, and computes the lowercased GHCR image name once for all later stages. |
| 2 | **Lint** | everything | Checkout → install (`pnpm install --frozen-lockfile`, pnpm cache) → `pnpm lint`. The frozen lockfile makes builds reproducible. |
| 2 | **Unit tests** | everything | Same setup → `pnpm test`. Runs in parallel with lint, so neither waits for the other. |
| 3 | **Build** | everything | `docker build` with `APP_VERSION=<commit SHA>` baked in, so the running app can prove which build it is. On PRs and `dev` it is only a build check: a broken Dockerfile or frontend build fails before it reaches `main`. |
| 4 | **Publish** | merge to `main` | Pushes exactly the image built in stage 3 to `ghcr.io/<owner>/<repo>:<sha>`. A SHA tag is immutable and traceable, unlike `latest`. |
| 5 | **Deploy to staging** | merge to `main` | Environment `staging`. Records the version staging runs now (rollback target), then runs `scripts/deploy-staging.sh` with the image published in stage 4: no rebuild. |
| 6 | **Smoke test** | merge to `main` | `scripts/smoke-test.sh` polls `/health` for up to 5 minutes until it reports this commit's SHA, proving the *new* version is live, not an old one still answering. |
| 7 | **Acceptance tests** | merge to `main` | `pnpm test:acceptance` with `STAGING_URL` set: HTTP checks, then Playwright user journeys in Chromium. A failing journey uploads screenshots and traces. |
| 8 | **Mark staging-passed** | after 7 passes | Adds the tag `staging-passed-<sha>` to the same image (same digest). Production releases from this tag. |
| – | **Roll back staging** | only if 5, 6 or 7 fails | Redeploys the version staging ran before this deploy and smoke-tests it. The failed stage keeps the run **red**, and production is never offered. |
| 9 | **Release** | after 8 | Environment `production` with a required reviewer, so the run waits for **Approve**. Then retags the image `release-<sha>` and echoes that the production deploy is out of scope. **Build once, deploy many**: production never rebuilds. |

Merges to `main` are released one at a time. While a run waits for review, the next merge's run queues behind it; approve or reject the waiting one to let it through.

## Staging targets

The tests only know `STAGING_URL`, and all deploy logic lives in `scripts/deploy-staging.sh`. The target comes from the `staging` environment's settings, first match wins:

| Target | Configure | How it deploys |
|---|---|---|
| **VM over SSH** (current: AWS EC2) | Secret `STAGING_SSH_KEY`; variables `STAGING_SSH_HOST`, `STAGING_SSH_KNOWN_HOSTS`, `STAGING_URL`; optional `STAGING_SSH_USER` (`deploy`), `STAGING_PORT` (`3000`), `STAGING_CONTAINER` (`staging-app`) | SSHes in, lends the VM the run's temporary registry token, `docker pull` + `docker run`, then logs out. |
| Render | Secret `RENDER_DEPLOY_HOOK`, variable `STAGING_URL` (and no `STAGING_SSH_HOST`) | POSTs the deploy hook with `imgURL=<image:sha>`. |
| Local | nothing set | `docker run` on your own machine (not used by the workflow). |

The smoke test waits for `/health` to report the new SHA, and rollback uses the same script, so both work for any target.

### Server requirements

- Ubuntu with Docker, and a `deploy` user in the `docker` group
- SSH key login only (no passwords). GitHub's runners have changing IPs, so port 22 must accept connections from anywhere
- The app port (default 3000) open

### Reusing this for another repository

Create a key pair for that repo, add the public key to `~deploy/.ssh/authorized_keys` on the server, then:

```bash
ssh-keyscan -t ed25519 <server-ip> > known_hosts
./scripts/setup-staging-repo.sh <owner/repo> <server-ip> <private-key-file> known_hosts 3001
```

Check the scanned fingerprint against the server before trusting it. Two repos on one server need different ports (the last argument) and container names (set from the repo name by the script); open the new port in the firewall.

## Swapping in the real app

The pipeline is app-agnostic. The real app only has to provide:

1. `pnpm lint`, `pnpm test`, `pnpm test:acceptance` scripts in `package.json`
2. A committed `pnpm-lock.yaml`
3. A `Dockerfile` that accepts `ARG APP_VERSION` and serves on `$PORT` (default `3000`)
4. `GET /health` returning `{"status":"ok","version":"<APP_VERSION>"}` (static sites: serve a build-time `health.json`)
5. Acceptance tests that read their target from `process.env.STAGING_URL`

Replace `src/`, `tests/`, `Dockerfile` and `package.json` with the real app's. Leave `.github/workflows/pipeline.yml` and `scripts/` unchanged.

## Sample app (placeholder frontend)

React 19 + Vite, served by nginx. It shows the deployed commit SHA by fetching `/health`.

| Piece | How |
|---|---|
| Build | `pnpm build` → `vite build`, then `scripts/write-health.mjs` writes `dist/health.json` = `{status:"ok", version:<APP_VERSION>}` |
| Image | Multi-stage `Dockerfile`: `node:22-alpine` builds, `nginxinc/nginx-unprivileged` (non-root) serves `dist/` |
| `/health` | nginx maps `/health` to `health.json`, so a static site still satisfies the pipeline's health contract |
| Port | nginx listens on `$PORT` (default 3000; Render injects its own), via `nginx/default.conf.template` |
| Unit tests | Vitest + jsdom + Testing Library (`tests/unit`) |
| Acceptance tests | `fetch` against `STAGING_URL`: page shell, JS bundle, SPA route fallback, `/health` |

```bash
pnpm install
pnpm lint
pnpm test
docker build --build-arg APP_VERSION=local -t app .
docker run -d -p 3000:3000 app
STAGING_URL=http://localhost:3000 pnpm test:acceptance
```

Frontends need dev dependencies to build, so the Dockerfile installs with `pnpm install --frozen-lockfile` in the build stage; only the compiled `dist/` reaches the final image.
