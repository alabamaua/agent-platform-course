name: platform-foundations
description: Install, configure or debug the base of the Platform under course/platform - the kind cluster, ArgoCD itself, the in-cluster Gitea, the root Application, and the namespaces, cert-manager and metrics-server ArgoCD Applications. Use when changing bootstrap.sh, the kind config, platform-lock.json, the namespace list, cert-manager or metrics-server, or when the install stops before any component comes up.

# Platform foundations

The rules for writing Applications (waves, hooks, prune, health checks) are the `argocd-platform` skill; this skill is what is installed before and underneath the components. `AGENTS.md` wins on pins.

Status: the bootstrap, Gitea and the root Application were `observed` on 2026-12-04 and 2026-12-06 (macOS arm64, Local deploy). `cert-manager` and `metrics-server` joined later and were first run on 2026-12-07 (upgraded cluster). The runs of 2026-12-04 and 2026-12-06 used ArgoCD `v3.6.3`. Pins since 2026-12-07: ArgoCD `v3.6.4`, cert-manager `v1.21.3`, Gateway API `v1.7.0`, tools image `alpine/k8s:1.37.3`; the install test passed 51 checks on them on an upgraded cluster, never from scratch. A Codespace and the Kubernetes 1.35 fallback were never run.

## What is installed, and by whom

Files: `course/platform/bootstrap/` (`bootstrap.sh`, `health.sh`, `argocd/` (the kustomize overlay for ArgoCD), `gitea.yaml`, `push-to-gitea.sh`, `install-kubectl-ate.sh`, `install-kagent-cli.sh`, `kagent-cli.sh`), `kind/`, `platform-lock.json`, `Taskfile.yml`, `apps/` (the app-of-apps chart), `apps/templates/wave0-foundations.yaml`, `components/namespaces/`.

| Step | By | What |
|---|---|---|
| kind cluster `platform` | `bootstrap.sh` | node image `kind.nodeImage`, config `kind/kind-config.yaml`: API server on 127.0.0.1, host port 8080 on 127.0.0.1 mapped to NodePort 30080, parallel image pulls. Then `proxy_arp=1` on every node (gVisor needs it) |
| ArgoCD | `bootstrap.sh` | one server-side apply of `kubectl kustomize bootstrap/argocd`: the upstream `install.yaml` at `argocd.version` (downloaded with curl into a temporary copy of the folder) plus the patches `argocd-cm.yaml` (URL, Dex connector, the account `agents`, three health checks), `argocd-cmd-params-cm.yaml` (`server.insecure`), `argocd-rbac-cm.yaml` (`platform-admins` is admin, the role `agents`), `argocd-dex-server.yaml` (Dex waits for the Keycloak realm; startup, liveness and readiness probes, which upstream does not set) and `restart-on-config.yaml` (a checksum of the three ConfigMaps on the pod templates of the server and the controller). The pods start once, already configured; nothing is patched or restarted afterwards. `ARGOCD_RENDER_ONLY=1 ./bootstrap/bootstrap.sh` prints the manifests and needs no cluster. Gitea is applied right after, so both pull their images at the same time, and only `argocd-server` and Redis are waited for (the token for agents needs a login) |
| Gitea (only without `PLATFORM_REPO_URL`) | `bootstrap.sh` | `gitea.yaml` with image `images.gitea`, namespace `gitea`; admin `platform` with a random password in the Secret `gitea/gitea-admin`; `push-to-gitea.sh` pushes the working tree as one commit to `platform/platform`, branch `main` |
| Provider key | `bootstrap.sh` | Secret `agentgateway-system/llm-secret` from the shell or an env file (`agentgateway-platform`) |
| Root Application `platform` | `bootstrap.sh` | source path `apps`, values file `../platform-lock.json`, parameters `repoURL`, `targetRevision`, `localGitea`, `model.provider`, `model.name`; automated sync with prune and self-heal |
| Application `namespaces`, wave -1 | ArgoCD | every namespace of the Platform, prune off, `Delete=false` |
| Application `cert-manager`, wave 0 | ArgoCD | chart `charts.certManager`, release `cert-manager`, `crds.enabled: true`, prune off, `Delete=false`. Only the ClickHouse operator's webhook certificate needs it today |
| Application `metrics-server`, wave 0 | ArgoCD | one file (`metricsServer.file`) from kagent's own repository at the pinned tag (`metricsServer.repo`, `path`, `revision`); nothing is copied into this repo. Namespace `kube-system`, prune on |

Everything after this is a component with its own skill (the table in `argocd-platform`).

Day-to-day commands are tasks in `course/platform/Taskfile.yml`: `task up`, `status`, `watch`, `push`, `urls`, `password`, `test`, `test-fresh`, `down`.

## The terminal UI in front of `bootstrap.sh`

`bootstrap/bootstrap-tui.sh` builds and starts the Go program in `course/platform/tui` (Bubble Tea v2; skill `bubbletea-tui`). The program asks for the choices, runs `bootstrap.sh` with them as environment variables, shows its `==> n/4` steps and output, then polls the Applications until all are Synced and Healthy. It holds no install logic: a new option goes into `bootstrap.sh` first, then into the form. `bootstrap.sh` itself did not change and stays the path for scripts, CI and the install test. `task up-tui` starts it; `--watch` skips the install.

**`task health` (2026-12-12).** `bootstrap/health.sh` builds the same program and starts it as `platform-tui health` (`tui/health.go` the run, `health_model.go` the dashboard, `health_plain.go` the report). It checks the Applications, the pods and the Agents, then pings every Agent in parallel through one port-forward to `svc/kagent-controller` with the pinned kagent CLI; an Agent with no answer inside `SLA` (default 120 s) fails. Without a terminal it prints the report only, so it also works in a script. What bit: the Agent resource is `agents.api.kagent.dev`; an older `kagent` on `PATH` (0.7.x has `--kagent-url`, not `--api-url`) makes every Session fail with an empty error, so the version is checked first; a Session refuses its delete right after a turn (`resource conflict` while it writes its checkpoint), so the delete is tried again.

**Agents and Argo CD (2026-12-11).** `bootstrap.sh` gives Argo CD an account `agents` (API tokens only; RBAC: read and sync Applications) and makes its token once (Secrets `argocd/argocd-mcp`, `agentgateway-system/argocd-mcp-token`) for the Argo CD MCP server (`agentgateway-platform`). A plain assignment from a pipe that ends in `head` kills the script under `set -euo pipefail` (exit 141): build random values with `head -c N /dev/urandom | od …`.

**Agents and the Platform repo (2026-12-11).** With the Gitea in the cluster, `bootstrap.sh` makes one Gitea access token for agents (Secret `agentgateway-system/gitea-mcp-token`, only if it is missing) and `push-to-gitea.sh` first copies agent files committed in Gitea (`components/agents/custom/`, added or changed after the last snapshot commit) into the working tree, then replaces the repo with the working tree as before. See `kagent-platform` (custom agents) and `agentgateway-platform` (Gitea MCP).

## Rules that bite

1. **`platform-lock.json` is the one place for versions.** Charts, images, ArgoCD, kind and the host port are read from it by `bootstrap.sh` and by the app-of-apps (as a Helm values file). Two versions cannot be read from it and are written twice: the Gateway API tag (`components/gateway-api/kustomization.yaml`) and the Keycloak operator `?ref=` (`components/keycloak-operator/kustomization.yaml`).
2. **A namespace exists in exactly one place:** `components/namespaces/namespaces.yaml`, and every Application has `CreateNamespace=false`. Two exceptions are created by `bootstrap.sh` because they are needed before ArgoCD syncs: `argocd` and `agentgateway-system` (for the key), plus `gitea`. A new component adds its namespace to the file first.
3. **A namespace's labels are part of the install.** `kagent` carries `ate.dev/api-access: "true"`; without it the Substrate API's NetworkPolicy shuts kagent out.
4. **Sync waves between Applications wait only because of the health check in `bootstrap/argocd/argocd-cm.yaml`**. It also reports an Application `Progressing` until it is `Synced`, and `Progressing` instead of `Degraded` while the child's own sync is still running: a child that passes through `Degraded` while its parts start otherwise fails the root's sync, which then waits out a retry backoff. Do not remove it when editing the file.
5. **ArgoCD's configuration is a kustomize overlay that only `bootstrap.sh` applies.** A change in `bootstrap/argocd/` reaches a running cluster when `bootstrap.sh` runs again; the server and the controller then restart because the checksum annotation changes. It is not an Application: ArgoCD does not reconcile its own configuration, and drift in `argocd-cm` is not shown. An `argocd` Application over the same overlay is the next step and needs a decision (the overlay must then hold `install.yaml` or fetch it).
6. **Every download has a timeout** (`kubectl apply -f https://...` timed out on TLS twice on 2026-12-04). `curl --connect-timeout 15 --max-time 120`, then `kubectl apply -f <file>`.
7. **Gitea is a mirror of the working tree, not a history.** `push-to-gitea.sh` force-pushes one new commit and leaves out `.git`, `bin` and `.env`. After any edit under `course/platform`, `task push`, or ArgoCD keeps the old tree.
8. **ArgoCD reads Gitea without a credential** (a public repo inside the cluster) at `http://gitea.gitea.svc.cluster.local:3000/platform/platform.git`. Gitea is not on SSO and has no Actions runner.
9. **One Platform cluster per machine.** Host port 8080 is part of every issuer and redirect URL; the install test fails fast when the port is taken.
10. **kind changes the current kubectl context.** `bootstrap.sh` does not put it back; every command in the skills names `--context kind-platform`.
11. **cert-manager has no issuer and no certificate of ours.** Do not write a lab as if TLS for the UIs exists; the entry point is plain http on localhost.
12. **metrics-server comes from another repository at a tag.** A kagent pin move changes that manifest too; read it before the move.

## Known failures

- **`bootstrap.sh` stops at "tool not found":** `task tools`, then lab L1.0 (`course/Day1/PREREQUISITES.md`).
- **`kind create cluster` fails on the port:** something holds 127.0.0.1:8080, often another Platform cluster. `task down` on the other one.
- **The root Application is `Unknown` or "repository not found":** the push to Gitea did not happen or `PLATFORM_REPO_URL` is wrong. `kubectl get application platform -n argocd -o jsonpath='{.status.conditions}'`.
- **Later waves start while an earlier Application is still working:** the Application health check is missing from `argocd-cm` (the patch was not applied, or was overwritten).
- **An Application's sync fails with "namespaces ... not found":** the namespace is not in `components/namespaces/namespaces.yaml` (`CreateNamespace=false` everywhere).
- **`kubectl top` says metrics are not available:** `metrics-server` is not ready yet; the install test records this as information, not as a failure.

## How to verify

```sh
C="--context kind-platform"
kind get clusters                                                    # platform
kubectl $C get nodes -o wide
kubectl $C -n argocd get applications.argoproj.io platform namespaces cert-manager metrics-server
kubectl $C -n argocd get applications.argoproj.io                    # everything Synced and Healthy; `task status` prints the same
kubectl $C get ns kagent --show-labels
kubectl $C -n cert-manager get deploy; kubectl $C -n kube-system get deploy metrics-server
kubectl $C -n argocd get configmap argocd-cm -o jsonpath='{.data.resource\.customizations\.health\.argoproj\.io_Application}' | head -3
```

Render the whole app-of-apps without a cluster: `helm template platform course/platform/apps -f course/platform/platform-lock.json --set repoURL=http://example/platform.git | grep -c '^kind: Application'`. The end-to-end check is `task test` (existing cluster) or `task test-fresh` (new cluster, deleted at the end); only a dated record in `research/dry-runs/` makes a change `TESTED` (`course-lab-testing`).
