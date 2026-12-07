# cicd-pipeline

[![Pipeline](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml/badge.svg?branch=dev)](https://github.com/Navo33/cicd-pipeline/actions/workflows/pipeline.yml)

GitHub Actions pipeline in clearly named stages: **trigger → lint and unit tests → build → publish → deploy to staging → smoke test → acceptance tests → tag → (on `main`) verify → manual approval → promote**. Every stage is its own job, so the Actions graph shows exactly where a run is or failed. Images are built once on `dev`, and only images that passed staging can be promoted.

## Branch strategy

| Event | Stages that run |
|---|---|
| PR into `dev` or `main` | 1 Trigger, 2 Lint + Unit tests, 3 Build (check only, nothing is published) |
| Push / merge to `dev` | 1–4 (adds **Publish** to GHCR) → 5 Deploy to staging → 6 Smoke test → 7 Acceptance tests → 8 Tag `staging-passed-<sha>`, or **Roll back** on failure |
| Push / merge to `main` | 1 Trigger, 2 Lint + Unit tests → 9 Verify image passed staging → 10 Manual approval, then promote |

```bash
git checkout -b feature/x dev
# ...work, commit, push...
gh pr create --base dev --fill                      # trigger, lint, tests, build check run on the PR
gh pr merge --merge                                 # merge → full run, deployed to staging
gh pr create --base main --head dev --title "Release"
gh pr merge --merge                                 # merge commit (not squash) → verify + approval gate
```

Use a **merge commit** for `dev` → `main`. The verify stage reads the merge commit's second parent (`HEAD^2`), which is the exact `dev` commit that passed staging. A squash would create a new SHA with no `staging-passed` image, and the gate would refuse it.

## Pipeline

```mermaid
flowchart LR
    T[1 Trigger] --> L[2 Lint]
    T --> U[2 Unit tests]
    T --> Q[2 Code scan<br/>SonarQube]
    Q --> B[3 Build image]
    L --> B[3 Build image]
    U --> B
    B -- push to dev --> P[4 Publish to GHCR<br/>:sha]
    P --> D[5 Deploy to staging]
    D --> S[6 Smoke test<br/>/health = sha]
    S --> A[7 Acceptance tests]
    A -- pass --> M[8 Tag staging-passed-sha]
    D -. fail .-> R[Roll back staging]
    S -. fail .-> R
    A -. fail .-> R

    L -- push to main --> V[9 Verify staging-passed-sha exists]
    U -- push to main --> V
    M -. image .-> V
    V --> G{{Manual approval<br/>env: production}} --> PR[10 Retag release-sha<br/>deploy placeholder]
```

Branches: `feature/*` → PR → `dev` (deploys to staging) → PR (merge commit) → `main` (production gate).

### Stage by stage

| # | Stage (job) | Runs on | What & why |
|---|---|---|---|
| 1 | **Trigger** | everything | Logs the event, branch and commit so every run is traceable, and computes the lowercased GHCR image name once for all later stages. |
| 2 | **Lint** | everything | Checkout → install (`pnpm install --frozen-lockfile`, pnpm cache) → `pnpm lint`. The frozen lockfile makes builds reproducible. |
| 2 | **Unit tests** | everything | Same setup → `pnpm test`. Runs in parallel with lint, so neither waits for the other. |
| 2 | **Code scan** | PRs into `dev`, push to `dev` | SonarQube Cloud reads the source for bugs, security issues, duplication and test coverage, and fails the run if the quality gate fails. Skipped with a notice until configured. |
| 3 | **Build** | PRs, push to `dev` | `docker build` with `APP_VERSION=<commit SHA>` baked in, so the running app can prove which build it is. On a PR it is only a build check: a broken Dockerfile or frontend build fails the PR before merge. |
| 4 | **Publish** | push to `dev` | Pushes exactly the image built in stage 3 to `ghcr.io/<owner>/<repo>:<sha>`. A SHA tag is immutable and traceable, unlike `latest`. |
| 5 | **Deploy to staging** | push to `dev` | Environment `staging`. Records the previous good image (rollback target), then runs `scripts/deploy-staging.sh` with the image published in stage 4: no rebuild. |
| 6 | **Smoke test** | push to `dev` | `scripts/smoke-test.sh` polls `/health` for up to 5 minutes until it reports this commit's SHA, proving the *new* version is live, not an old one still answering. |
| 7 | **Acceptance tests** | push to `dev` | `pnpm test:acceptance` with `STAGING_URL` set: HTTP checks, then Playwright user journeys in Chromium. A failing journey uploads screenshots and traces. |
| 8 | **Mark staging-passed** | after 7 passes | Adds the tag `staging-passed-<sha>` to the same image (same digest). That tag is the proof production looks for. |
| – | **Roll back staging** | only if 5, 6 or 7 fails | Redeploys the image from the last successful `dev` run and smoke-tests it. The failed stage keeps the run **red**. |
| 9 | **Verify** | push to `main` | Resolves the merged `dev` commit (`HEAD^2` for a merge commit, else `HEAD`) and fails unless `staging-passed-<sha>` exists. **Build once, deploy many**: never rebuild on `main`. |
| 10 | **Release** | push to `main` | Environment `production` with a required reviewer, so it waits for **Approve**. Then retags the verified image `release-<sha>` and echoes that the production deploy is out of scope. |

Verify runs as its own stage *before* the approval wait, so a bad candidate fails before anyone is asked to approve it.

## SonarQube Cloud setup

1. Sign in at sonarcloud.io with GitHub and import this repository.
2. In the project: turn **Automatic Analysis** off, and set the main branch to `dev`.
3. Create a token and add it as the repository secret `SONAR_TOKEN`.
4. Add repository variables `SONAR_ORG` and `SONAR_PROJECT_KEY` (shown on the project's Information page).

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
