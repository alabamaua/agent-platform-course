# L1.1 — Cluster, ArgoCD and the Production install

Ukrainian: [README.uk.md](README.uk.md). Before you start: [L1.0](../L1.0-tools/README.md). The Platform repo: [`course/platform/`](../../../platform/README.md).

## Goal

A kind cluster on your machine, and ArgoCD installing the Platform from the Platform repo in sync-wave order. At the end every `Application` is `Synced` and `Healthy`, you can say what each wave did, and one Keycloak login opens ArgoCD, the kagent UI, the agentgateway UI and Langfuse.

## Part A — cluster and ArgoCD (one command)

```bash
cd course/platform
export OLLAMA_API_KEY=...        # or OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY: one is enough
./bootstrap/bootstrap.sh         # the same as: task up
```

Keep the key in your shell or in `course/platform/.env` (see `.env.example`; Git ignores it). It never goes into a file in Git.

The script does the only imperative steps of the Platform, in about a minute:

1. `kind create cluster --name platform` on `kindest/node:v1.37.0` with [`kind/kind-config.yaml`](../../../platform/kind/kind-config.yaml). No feature gates: Kubernetes 1.37 serves `ClusterTrustBundle` and `PodCertificateRequest` from `certificates.k8s.io/v1`. The config maps port `8080` of your machine (`127.0.0.1` only) into the cluster.
2. `sysctl -w net.ipv4.conf.all.proxy_arp=1` on each node. gVisor pod-to-pod traffic needs it and kind does not set it.
3. ArgoCD `v3.6.4`, with a health check for `Application` (so a sync wave waits for the wave before it), health checks for the Keycloak Operator's objects, and the SSO settings.
4. **Gitea** in the namespace `gitea`, and a push of your working tree to it. ArgoCD reads the Platform repo from this Gitea.
5. The Secret `llm-secret` in `agentgateway-system` from your provider key. `LLM_PROVIDER` picks the provider when you have more than one key; see [the Platform README](../../../platform/README.md). Without a key the Platform still installs, but no agent can reach a model.
6. The root `Application` named `platform`, which points at `apps/` in the Platform repo.

kind switches your current `kubectl` context to `kind-platform`. Every command below names the context.

## Part B — watch the waves

```bash
kubectl --context kind-platform get applications -n argocd -w      # or: task watch
```

| Wave | Applications | What they bring |
|---|---|---|
| -1 | `namespaces` | every namespace of the Platform |
| 0 | `kagent-crds`, `substrate-crds`, `gateway-api-crds`, `agentgateway-crds`, `cnpg-operator`, `keycloak-operator`, `cert-manager`, `metrics-server` | CRDs and operators |
| 1 | `substrate-bootstrap`, `sso-secrets` | two Jobs that create what must never be in Git: Substrate's CA pools and JWT pool; the OIDC client secrets, the learner's password and the gateway's virtual keys. Both create only what is missing |
| 2 | `substrate-podcert`, `postgres`, `phoenix` | the pod-certificate controller; the CloudNativePG Clusters `kagent-pg`, `substrate-pg` and `keycloak-pg`; Phoenix, the trace store (it needs nothing else, so it starts early) |
| 3 | `trust-bundle-gate` | a Job that waits for the three live ClusterTrustBundles |
| 4 | `substrate-atelet` | the `atelet` DaemonSet |
| 5 | `substrate`, `keycloak` | the Substrate control plane, its gateways, RustFS and the bucket `ate-snapshots`; Keycloak and the realm `platform` (it needs only waves 1 and 2, and starts here so that the Substrate waves do not wait for it) |
| 6 | `kagent`, `agentgateway`, `observability` | the kagent controller and UI, the WorkerPool `kagent-default`, three Harnesses; the gateway controller; the bucket for Langfuse |
| 7 | `agentgateway-routes`, `ingress`, `otel-collector` | the Gateway `agentgateway-proxy` with the models, the MCP routes and the virtual keys; the Gateway `platform-ingress` with one route per UI; the OTel Collector |
| 8 | `agents` | the Platform's own Agent, `agent-builder` |

That is 25 Applications and the root `platform`: 26 lines. `phoenix` is the trace store. With `OBSERVABILITY_PROVIDER=langfuse` its place is taken by `clickhouse-operator` (wave 1) and `langfuse` (wave 7), and `postgres` adds the Cluster `langfuse-pg`: one line more. With `tempo` its place in wave 2 is taken by `tempo`. Options you turned on add more (`harnesses`, `tailscale-operator`, `tailscale`).

A first install downloads several gigabytes. On a fast connection it took four and a half to five and a half minutes from the start of the script until every Application was Healthy (three runs on 2026-12-12, macOS arm64); allow ten. The node then uses about 6 GiB of memory.

## Part C — sign in

Every UI is at `http://<name>.localhost:8080`. Your browser resolves `*.localhost` to your own machine: nothing to configure and no port-forward to keep open.

```bash
kubectl --context kind-platform get secret platform-realm-secrets -n keycloak -o jsonpath='{.data.LEARNER_PASSWORD}' | base64 -d    # or: task password
```

| Open | Sign in | You see |
|---|---|---|
| `http://argocd.localhost:8080` | **Log in via Keycloak**, user `learner` | the Applications. You are admin because `learner` is in the group `platform-admins` |
| `http://kagent.localhost:8080` | **Sign in with SSO**; Keycloak does not ask again | the kagent UI with your name |
| `http://agentgateway.localhost:8080` | nothing to do: the Keycloak session is reused | the gateway's admin UI: listeners, routes, models, policies |
| `http://phoenix.localhost:8080` | none | Phoenix, where the traces arrive (with `OBSERVABILITY_PROVIDER=langfuse`: `http://langfuse.localhost:8080`, the button **Keycloak**) |
| `http://gitea.localhost:8080/platform/platform` | none needed to read | the Platform repo that ArgoCD reads |

That is single sign-on: one login at Keycloak, four applications. ArgoCD asks Keycloak through its own Dex, the kagent UI and the agentgateway UI are behind oauth2-proxy, and Langfuse asks Keycloak itself.

The kagent **controller** API is not behind this login; SSO protects the UI path. Day 3 comes back to that.

## Part D — verify

```bash
k="kubectl --context kind-platform"
$k get applications -n argocd                            # every line Synced / Healthy
$k get secrets -n podcertificate-controller-system       # 3 CA pools
$k get secrets -n ate-system | grep -E 'pool|ca-certs'   # 2 CA pools, the JWT pool, actor-id-ca-certs
$k get clusters.postgresql.cnpg.io -A                    # 4 Clusters, "Cluster in healthy state"
$k get keycloak,keycloakrealmimport -n keycloak
$k get workerpools,harnesses,modelconfigs -n kagent
$k get gateway,httproute -A
kubectl ate get actors -a kagent --context kind-platform   # the Substrate CLI; one Actor per Session
```

In zsh write `kubectl --context kind-platform` in full, or use `task status`.

All of it at once: `CLUSTER=platform REUSE=1 ../e2e/test-day1-install.sh` (the same as `task test`).

## Part E — change Git, watch the sync

From here on you change the Platform by changing its repo. Try it with a label. In `course/platform/components/namespaces/namespaces.yaml` add one line under the labels of the namespace `kagent`:

```yaml
  labels:
    ate.dev/api-access: "true"
    course/lab: day1
```

```bash
./bootstrap/push-to-gitea.sh        # or: task push
kubectl --context kind-platform get namespace kagent --show-labels
```

ArgoCD notices the new commit within three minutes; **Refresh** on the Application `namespaces` makes it immediate. Remove the line and push again: the label goes away.

## Expected output

```
NAME                  SYNC STATUS   HEALTH STATUS
agentgateway          Synced        Healthy
agentgateway-crds     Synced        Healthy
agentgateway-routes   Synced        Healthy
agents                Synced        Healthy
...
platform              Synced        Healthy
...
trust-bundle-gate     Synced        Healthy

NAME             DESIRED   REPLICAS   READY   SANDBOXCONFIG    RESOLVED
kagent-default   1         1          1       gvisor-default   True
```

`default-model-config` shows the provider `OpenAI` for every provider: kagent always speaks the OpenAI chat API to the gateway, and the gateway talks to your provider.

## Checkpoint

ArgoCD at `http://argocd.localhost:8080`, signed in as `learner`, with every `Application` `Synced` and `Healthy`; or the install test with no `FAIL` line.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `kind create cluster` fails with "port is already allocated" | Something on your machine uses `127.0.0.1:8080`. Find it with `lsof -iTCP:8080 -sTCP:LISTEN`, stop it and run the script again. Two Platform clusters on one machine are not possible |
| `bootstrap.sh` stops at "ArgoCD" | A download stalled. Run it again: every step is safe to repeat |
| `platform` shows `ComparisonError … failed to list refs` | ArgoCD cannot read the Platform repo. `kubectl --context kind-platform get pods -n gitea`, then `./bootstrap/push-to-gitea.sh` |
| "Log in via Keycloak" returns an error right after the install | ArgoCD's Dex starts only when the Keycloak realm answers. `kubectl --context kind-platform get pods -n argocd -l app.kubernetes.io/name=argocd-dex-server`; when the pod is `1/1`, try again |
| The browser cannot open `kagent.localhost` | Use Chrome, Edge or Firefox. From a terminal, `curl -s -o /dev/null -w '%{http_code}\n' http://keycloak.localhost:8080/realms/platform` must print `200` |
| An `Application` in waves 1 to 5 stays `Progressing` | `kubectl get clustertrustbundles`; `kubectl logs job/substrate-bootstrap -n ate-system`. **Never** delete the pool Secrets: every certificate they signed stops working |
| gVisor pods cannot reach each other | `docker exec platform-control-plane sysctl net.ipv4.conf.all.proxy_arp` must print `1` |
| Pods are evicted or the node is slow | Docker needs 12 GiB of memory or more: **Settings → Resources** in Docker Desktop |
| The sync is still red after ten minutes of looking | Do [L1.2](../L1.2-kagent-install/README.md), and build the Production install again before Day 3 |

## Cleanup

`kind delete cluster --name platform` (or `task down`) removes everything: the databases, the realm and the Gitea repository included.
