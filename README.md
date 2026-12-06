# cicd-pipeline

[![CI/CD Pipeline](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml/badge.svg?branch=dev)](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml)

GitHub Actions CI/CD pipeline: **CI on every PR and push, CD to staging on merge to `dev`, and a manual production approval gate on merge to `main`**. Images are built once on `dev`, and only images that passed staging can be promoted.

## Branch strategy

| Event | What runs |
|---|---|
| PR into `dev` or `main` | CI steps 1–6 (lint, unit tests, Docker build check; no publish) |
| Push / merge to `dev` | CI 1–7 (adds build + publish) → **CD Staging** (deploy, smoke, acceptance, tag `staging-passed-<sha>` or roll back) |
| Push / merge to `main` | CI 1–5 → **Verify release candidate** → **Promote to Production** (waits for manual approval) |

```bash
git checkout -b feature/x dev
# ...work, commit, push...
gh pr create --base dev --fill                      # CI runs on the PR
gh pr merge --merge                                 # merge → deployed to staging
gh pr create --base main --head dev --title "Release"
gh pr merge --merge                                 # merge commit (not squash) → production gate
```

Use a **merge commit** for `dev` → `main`. The production gate reads the merge commit's second parent (`HEAD^2`), which is the exact `dev` commit that passed staging. A squash would create a new SHA with no `staging-passed` image, and the gate would refuse it.

## Pipeline

```mermaid
flowchart TB
    F([feature/*]) -- PR --> DEVPR
    DEVPR{{PR into dev}} -- merge --> DEV([push to dev])
    DEV -- PR --> MAINPR{{PR into main}}
    MAINPR -- merge commit --> MAIN([push to main])

    subgraph CI["CI · every PR and push"]
        direction LR
        CI1[1 Trigger] --> CI2[2 Checkout] --> CI3[3 Install deps] --> CI4[4 Lint] --> CI5[5 Unit tests]
        CI5 -. push to dev only .-> CI6[6 Build image<br/>APP_VERSION=sha] --> CI7[7 Publish to GHCR<br/>:sha]
    end

    DEVPR --> CI1
    MAINPR --> CI1
    DEV --> CI1
    MAIN --> CI1

    subgraph STG["CD · Staging (env: staging)"]
        direction LR
        S1[1 Pull exact image] --> S2[2 Deploy] --> S3[3 Smoke test<br/>/health = sha] --> S4[4 Acceptance tests] --> S5[5 Tag<br/>staging-passed-sha]
        S2 -. fail .-> RB[5 Roll back to<br/>previous image]
        S3 -. fail .-> RB
        S4 -. fail .-> RB
    end

    subgraph PROD["CD · Production gate"]
        direction LR
        P1[1 Resolve dev sha<br/>HEAD^2 or HEAD] --> P2[2 Verify<br/>staging-passed-sha exists] --> AP{{Manual approval<br/>env: production}} --> P3[3 Retag release-sha<br/>deploy placeholder]
    end

    CI7 --> S1
    CI5 -- push to main --> P1
    S5 -. image .-> P2
```

### CI (job `ci`)

| # | Step | What & why |
|---|---|---|
| 1 | Trigger | Logs the event, branch and commit so every run is traceable. |
| 2 | Checkout | Fetches the exact commit being tested. |
| 3 | Install deps | `pnpm install --frozen-lockfile` with the pnpm store cached. The frozen lockfile makes builds reproducible and fails if `package.json` and the lockfile drift. |
| 4 | Lint | `pnpm lint` (ESLint). The cheapest check, so it runs first. |
| 5 | Unit tests | `pnpm test` (Vitest + supertest, in-process, no network). Fast feedback on logic. |
| 6 | Build Docker image | **PRs and pushes to `dev`.** Builds with `APP_VERSION=<commit SHA>` baked in, so the running app can prove which build it is. On a PR this is only a build check (a broken Dockerfile or frontend build fails the PR); nothing is published. |
| 7 | Publish to GHCR | **Push to `dev` only.** Pushes `ghcr.io/<owner>/<repo>:<sha>` (lowercased). A SHA tag is immutable and traceable, unlike `latest`. |

PRs run steps 1–6 but never step 7: unmerged code gets built, so build errors surface before merge, but no image is published. Pushes to `main` also run only 1–5, because production promotes the image already verified on staging instead of building a new one.

### CD · Staging (job `deploy-staging`, GitHub Environment `staging`)

Runs only after CI succeeds on a push to `dev`. The environment only allows the `dev` branch.

| # | Step | What & why |
|---|---|---|
| 1 | Use exact CI image | `docker pull` of the SHA tag CI pushed, with no rebuild. The artifact that was tested is the artifact that gets deployed. |
| 2 | Deploy to staging | `scripts/deploy-staging.sh <image>`. Today this runs the container on the runner (`-p 3000:3000`). |
| 3 | Smoke test | `scripts/smoke-test.sh` polls `/health` for up to 5 minutes until it reports this commit's SHA. That proves the *new* version is live, not an old one still answering. |
| 4 | Acceptance tests | `pnpm test:acceptance` with `STAGING_URL` set. Real HTTP calls exercise a user flow: create item → appears in list → fetch by id, plus invalid input → 400. |
| 5a | On success: tag | Adds the tag `staging-passed-<sha>` to the same image in GHCR (no rebuild, same digest). That tag is the proof production checks for. |
| 5b | On failure: roll back | Redeploys the image from the last successful `dev` run and smoke-tests it. The job still stays **red**, so the failure is visible. |

### CD · Production gate (push to `main`)

Two jobs, so a bad candidate fails *before* anyone is asked to approve it:

| Job | # | Step | What & why |
|---|---|---|---|
| Verify Release Candidate | 1 | Resolve dev commit | For a merge commit uses `HEAD^2` (the merged `dev` head), otherwise `HEAD`. |
| | 2 | Verify `staging-passed-<sha>` | Fails if the tag isn't in GHCR. Only images that passed staging can be promoted: **build once, deploy many**, never rebuild on `main`. |
| Promote to Production (env `production`, required reviewer) | 3a | Retag `release-<sha>` | Runs only after a reviewer approves. Tags the verified image as a release, again with no rebuild. |
| | 3b | Deploy placeholder | Echoes that the production deploy is out of scope. |

## Staging targets

The tests only know `STAGING_URL`, and all deploy logic lives in `scripts/deploy-staging.sh`. The target is picked from the `staging` environment's settings (Settings → Environments → staging), first match wins:

| Target | Configure | How it deploys |
|---|---|---|
| **Render** (current) | Secret `RENDER_DEPLOY_HOOK`, variable `STAGING_URL=https://<service>.onrender.com` | POSTs the deploy hook with `imgURL=ghcr.io/...:<sha>`, so Render runs the exact image CI built. The service must be **image-backed** with GHCR registry credentials. |
| VM over SSH | Variables `STAGING_SSH_HOST`, `STAGING_SSH_USER`, `STAGING_URL=http://<vm-ip>:3000` | SSHes in, runs `docker pull` + `docker run`. Add an SSH key step (e.g. `webfactory/ssh-agent`) before **2. Deploy to staging**; the VM needs `docker login ghcr.io`. |
| Runner (fallback) | nothing set | `docker run -p 3000:3000` on the GitHub runner; `STAGING_URL` defaults to `http://localhost:3000`. |

The smoke test waits for `/health` to report the new SHA, so asynchronous deploys like Render's are covered: the job only moves on once the new version is actually live. Rollback uses the same script, so it redeploys the previous image to whichever target is active.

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
