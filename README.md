# Security Gates on a CI/CD Pipeline

[![CI](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/ci.yml)

This project is a CI/CD pipeline built with **GitHub Actions** that takes two Node.js microservices from a commit all the way to **Amazon EKS**. The main idea is simple: **no code gets to the cluster unless it passes every security gate first.** If one gate fails, the run fails, nothing is built, and nothing is deployed.

---

## Pipeline diagram

![CI/CD pipeline](pipeline.png)

---

## How the pipeline works

There are five workflow files, and I kept CI and deployment completely separate:

- **[`ci.yml`](.github/workflows/ci.yml)** runs all the security gates, then builds the images, scans them and pushes them to ECR. It runs on every pull request, and on every push to `staging` or `production`.
- **[`deploy-staging.yml`](.github/workflows/deploy-staging.yml)** deploys to the `staging` namespace with Helm, then runs the smoke test and the k6 load test. It only starts when CI passes on a push to `staging`.
- **[`deploy-production.yml`](.github/workflows/deploy-production.yml)** says **what** goes **where**: which version, the `production` environment (that's where the approval comes from) and the `prod` namespace. It starts when CI passes on a push to `production`, or when I run it by hand.
- **[`deploy-strategy.yml`](.github/workflows/deploy-strategy.yml)** says **how** it's released: the canary steps, the health checks and the automatic rollback. `deploy-production.yml` calls it.
- **[`dora-metrics.yml`](.github/workflows/dora-metrics.yml)** reports the four DORA metrics after each deploy.

A deployment only starts when CI passed for that exact commit. Pull requests only run CI, so the code is built and scanned, but nothing is pushed to ECR or deployed. Each branch only deploys to its own namespace, and staging and production never trigger each other. I decide when testing is done, and then I merge into `production`. The image tag is the commit SHA, so the exact code that passed the gates is the exact image that gets deployed.

### Security gates in CI

```
lint ───────► unit tests ──┐
lint-manifests ────────────┤
SAST (Semgrep) ────────────┼──► build ──► Trivy scan ──► push to ECR
dependency audit ──────────┘
```

Lint, the manifest checks, SAST and the dependency audit start at the same time. Unit tests wait for lint. The build only starts if **every** one of them passed.

- **Lint and format check.** ESLint checks the code for mistakes, Prettier checks the formatting, hadolint checks the Dockerfiles, `helm lint --strict` checks the chart for staging and prod, and shellcheck checks the scripts. Any error **or warning** fails it (`--max-warnings 0`), so even a small mistake stops the run.
- **Unit tests with coverage.** All the unit tests for both services run with c8 measuring coverage. If one test fails, or coverage goes under **70%**, the run fails. The coverage table shows up in the run summary.
- **Security scan (SAST).** Semgrep scans the source code with its default and Node.js rule packs, looking for things like injection, XSS, weak crypto and hard-coded secrets. Any **high or critical** finding fails the run. All the findings also show up in [Code scanning](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/security/code-scanning).
- **Dependency audit.** `npm audit` checks every package in `package-lock.json` against the npm advisory database. Any **high or critical** advisory fails the run.
- **Docker build.** The Dockerfile is multi-stage: a build stage installs the packages, and a small runtime stage runs the app as a non-root user. If the build fails, the run fails.
- **Container image scan.** Trivy scans the finished image, both the Alpine OS packages and the npm packages inside it. Any **critical** vulnerability fails the run.
- **Push to the registry.** Only when everything above passed, the image is pushed to ECR with the commit SHA as its tag. This only happens on a push to `staging` or `production`, never on a pull request.

You can see every run here: [CI runs](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/ci.yml).

### Gates after the deploy

The checks don't stop at CI. Once a version is running, these also have to pass:

- **Smoke test** (staging and prod). [`smoke-test.sh`](scripts/smoke-test.sh) runs 11 checks through the public URL: the pages load, the APIs answer, the running version is the new SHA, orders can be created and read back (staging only), and HTTP redirects to HTTPS. If any check fails, the job fails. See it in the [Deploy staging runs](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/deploy-staging.yml).
- **k6 performance test** (staging). [`load-test.js`](tests/k6/load-test.js) ramps up to 20 requests per second for about a minute, browsing the products and placing orders like a shopper would. It fails if p95 goes over 500 ms, p99 over 1 s, errors over 1%, or checks under 99%. The results table goes into the run summary, and if k6 fails the staging run is red, which tells me not to merge into `production` yet. See the results in the [Deploy staging runs](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/deploy-staging.yml).
- **Manual approval** (prod). The run waits until I approve it in GitHub. If I don't, nothing is deployed.
- **Canary analysis and health check** (prod). Production is released as a canary: the new version starts next to the old one with no traffic, then the Gateway sends it **10%** of the traffic, then **50%**, and only then does everyone move over. [`canary-deploy.sh`](scripts/canary-deploy.sh) does each step, and [`health-check.sh`](scripts/health-check.sh) checks the live site every 10 seconds the whole time, 60 seconds at 10%, 60 seconds at 50% and 180 seconds after promotion, so the new version is watched for **5 minutes**. If 3 checks fail in a row, the pipeline rolls back by itself. During the canary the old pods never stopped running, so everyone is back on the old version in seconds, and only that small piece of traffic ever saw the bad one. To prove it works, a commit message with `[rollback-drill]` makes the health check fail on purpose, and the pipeline rolls itself back. See the canary steps, the approval and the rollback in the [Deploy production runs](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/deploy-production.yml).
- **Notification.** Every deploy ends by sending the result (success, failure or rolled back), the version, who pushed it and a link to the run to the job summary and by email.![email](email.png)
- **DORA metrics.** After every deploy, [`dora-metrics.yml`](.github/workflows/dora-metrics.yml) reads the deployment history and reports **deployment frequency**, **lead time for changes**, **change failure rate** and **time to restore**, each with its DORA rating. See it in the [DORA metrics runs](https://github.com/PreciousDipe/security-gates-on-ci-cd-pipeline/actions/workflows/dora-metrics.yml).

---

## Step-by-step deployment

### Set the region

```bash
cd infrastructure
export AWS_REGION=us-east-1
```

### Set up the S3 bucket for the Terraform state

```bash
terraform init && terraform apply
```

### Set up the pipeline role

Creates the IAM role that GitHub Actions signs in to with OIDC. `tf-init.sh` writes each layer's settings and connects it to the state bucket.

```bash
bash script/tf-init.sh namespace github-oidc
terraform -chdir=environment/namespace/github-oidc plan -out=tfplan
terraform -chdir=environment/namespace/github-oidc apply tfplan
terraform -chdir=environment/namespace/github-oidc output -raw role_arn
```

### Set up the networking

```bash
bash script/tf-init.sh namespace networking
terraform -chdir=environment/namespace/networking plan -out=tfplan
terraform -chdir=environment/namespace/networking apply tfplan
```

### Set up the EKS cluster

```bash
bash script/tf-init.sh namespace eks
terraform -chdir=environment/namespace/eks plan -out=tfplan
terraform -chdir=environment/namespace/eks apply tfplan

aws eks update-kubeconfig --region us-east-1 --name eks-microservice-platform
kubectl get nodes
```

### Set up the add-ons

```bash
export TF_VAR_acme_email='<your-email>'
bash script/tf-init.sh namespace platform
terraform -chdir=environment/namespace/platform plan -out=tfplan
terraform -chdir=environment/namespace/platform apply tfplan

kubectl -n gateway get gateway,certificate
```

### Cleanup

```bash
for ns in staging prod; do
  helm uninstall microservice-shop -n $ns
  kubectl -n $ns delete pvc -l app.kubernetes.io/name=postgres
done

cd infrastructure
terraform -chdir=environment/namespace/platform destroy
terraform -chdir=environment/namespace/eks destroy
terraform -chdir=environment/namespace/networking destroy
terraform -chdir=environment/namespace/github-oidc destroy
```
