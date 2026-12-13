name: agentgateway-platform
description: Install, configure or debug agentgateway in the Platform under course/platform (the gateway-api-crds, agentgateway-crds, agentgateway, agentgateway-routes and ingress ArgoCD Applications). Use when changing the model provider or route, the provider key, the tracing policy, the admin UI behind oauth2-proxy, the browser entry point http://<name>.localhost:8080, or when adding a route for a new UI.

# agentgateway in the Platform

For testing routes, MCP and policies in a lab use `course-lab-testing` (`references/agentgateway.md`); this skill is the install. Fields of agentgateway CRDs that this repo does not use are not described here: read the CRD (`kubectl explain`) or the chart at the version in `platform-lock.json`.

Pin since 2026-12-07: agentgateway `v1.8.1` and Gateway API `v1.7.0`. Status: `observed` on 2026-12-06 with agentgateway `v1.7.0` and Gateway API `v1.6.0`: both Gateways Programmed, the backend Accepted, one model call to Ollama Cloud, three browser sign-ins. On the new pins, `observed` 2026-12-07: install test PASS 51, the model call and the gateway span in Langfuse. CRD field paths and examples quoted below were read at `v1.7.0`. `AGENTS.md` wins on pins.

## How it is installed here

Files: `course/platform/apps/templates/wave0-foundations.yaml`, `wave6-kagent-gateway.yaml`, `apps/values.yaml` (`model`), `components/gateway-api/`, `components/agentgateway/`, `components/ingress/`, `components/observability/templates/referencegrant.yaml`, `bootstrap/bootstrap.sh` (the key), `kind/kind-config.yaml` (the host port).

| Wave | Application | What it does |
|---|---|---|
| 0 | `gateway-api-crds` | kustomize remote base: the Gateway API standard-channel `standard-install.yaml` at the tag in `components/gateway-api/kustomization.yaml`. Prune off, `Delete=false` |
| 0 | `agentgateway-crds` | chart `charts.agentgatewayCrds`, prune off, `Delete=false` |
| 6 | `agentgateway` | chart `charts.agentgateway`, release `agentgateway`, namespace `agentgateway-system`, no values: the controller and the GatewayClass `agentgateway` |
| 7 | `agentgateway-routes` | `components/agentgateway`: the Gateway `agentgateway-proxy` with its two listeners, the models, the virtual-key policy, the MCP backends and routes, the RemoteMCPServers and extra ModelConfigs in `kagent`, the tracing policy and the admin UI |
| 7 | `ingress` | `components/ingress`: the browser Gateway and one HTTPRoute per UI |

Two Gateways on one controller:

| Gateway | Faces | Details |
|---|---|---|
| `agentgateway-proxy` (routes from the same namespace) | everything an agent calls | Listener `llm` (port 80): `AgentgatewayModel` objects; the gateway serves `/v1/chat/completions`, `/v1/responses`, `/v1/messages` and `/v1/models` and picks the provider by the model name. Agents call `http://agentgateway-proxy.agentgateway-system.svc.cluster.local/v1`. Listener `mcp` (port 8080): one `AgentgatewayBackend` (`mcp`) and `HTTPRoute` per MCP server under `/mcp/<name>` |
| `platform-ingress` (port `access.hostPort`, hostname `*.localhost`, routes from all namespaces) | the learner's browser | Service `platform-ingress-nodeport` (NodePort `access.nodePort`), which kind maps to `127.0.0.1:8080`. Routes: `argocd`, `keycloak`, `kagent` (to oauth2-proxy), `langfuse`, `agentgateway` (to oauth2-proxy), and `gitea` when `localGitea` is true |

**Model provider.** `apps/values.yaml` has `model.providers` (`ollama`, `openai`, `anthropic`, `gemini`, `openrouter`), each with a backend `type` (`openai`, `anthropic`, `gemini`), an optional `host` and `pathPrefix`, and a default model. `bootstrap.sh` picks `model.provider` from the first key it finds (`OLLAMA_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, or `LLM_PROVIDER` to choose) and writes it to the Secret `agentgateway-system/llm-secret`, key `Authorization`. The backend reads it with `policies.auth.secretRef`. A provider with a `host` gets `port: 443` and `tls.sni` of that host.

Status of the three parts below: `observed` 2026-12-11 from scratch, install test PASS 60, FAIL 0 on the second pass.

**Models** (since 2026-12-11, `PROPOSAL-2026-12-11-gateway-llm-mcp-virtual-keys.md`). `gateway.yaml`: model `default`, `match.model: "*"`, the default provider. `extra-providers.yaml`: per extra provider `<name>` (exact default model) and `<name>-any` (`<name>/*`, prefix stripped by a `transformations` entry) plus the ModelConfig `<name>-model-config`. `claude.yaml`: model `claude`, `claude-*` to Anthropic, for the Claude Harness. The helper `agw.provider` maps `type` to `provider` and `host` + `pathPrefix` to `baseURL`. Models appear in the admin UI under Models and in `GET /v1/models`.

**Virtual keys.** `virtual-keys.yaml`: `AgentgatewayPolicy` `virtual-keys` on the Gateway, `traffic.apiKeyAuthentication`, `mode: Strict`, Secret `virtual-keys`; the key is read from `x-api-key` or `Authorization: Bearer` (a CEL `location.expression`, because the Claude runtime sends `x-api-key`). The `sso-secrets` Job (`components/sso`, step 7) makes both Secrets: `agentgateway-system/virtual-keys` (entry per client: JSON with `key` and `metadata.client`) and `kagent/agentgateway-virtual-keys` (`<client>` and `<client>-bearer`). Clients: `default`, the five provider names, `claude`, `mcp`, `langfuse` (Langfuse's LLM connection; its copy is `langfuse/langfuse-llm-connection`). The kagent chart's default ModelConfig names `default` (`providers.openAI.apiKeySecretRef` in `wave6-kagent-gateway.yaml`).

**MCP.** `mcp.yaml`: for `langfuse` (`langfuse-web.langfuse.svc:3000/api/public/mcp`, the project secret key from the Secret `agentgateway-system/langfuse-mcp-key`, made by the `sso-secrets` Job), `kagent-tools` (`kagent-tools.kagent.svc:8084/mcp`), `kagent-api` (`kagent-controller.kagent.svc:8083/mcp`) and, with `githubMcp.enabled`, `github` (`api.githubcopilot.com:443/mcp/`, token from the Secret `agentgateway-system/github-mcp-token`): a backend `mcp-<name>`, a route `/mcp/<name>` on the listener `mcp`, and a RemoteMCPServer in `kagent` (`langfuse`, `workflow-validator`, `argocd`, `kagent-tools`, `kagent-api-tools`, `github`, `gitea`) whose `headersFrom` sends `mcp-bearer`. The kagent chart still creates `kagent-tool-server` and `kagent-api` with direct URLs (no value turns them off or changes the URL); never reuse those two names, or two Applications fight over one object.

**Workflow validator.** `mcp.yaml` makes the Deployment, Service and NetworkPolicy `workflow-validator` in `kagent`: the workflow-agent image (`harnesses.workflowAgent.image`, the same pin as the Harness `workflow`) started as `/workflow-agent mcp`, port 8080, `/mcp`, stateless. It has no key of its own: the NetworkPolicy admits only the pods of `agentgateway-proxy` and allows no egress. Three tools: `validate_agent_system`, `dry_run_agent_system`, `get_agent_system_reference`. RemoteMCPServer `workflow-validator`. Source: `course/harness/workflow-agent/cmd/workflow-agent/validator.go`.

**Argo CD MCP.** `mcp.yaml` makes the Deployment and Service `argocd-mcp` in the namespace `argocd` (image `images.argocdMcp`: the course's build of `github.com/argoproj-labs/mcp-for-argocd` `v0.9.1`, same workflow as below; `http --stateless`, port 3000, `/mcp`). Outbound it uses `ARGOCD_API_TOKEN`, a token of the Argo CD account `agents` (`accounts.agents: apiKey` in `bootstrap/argocd/argocd-cm.yaml`; `argocd-rbac-cm`: `applications` `get` and `sync` only, so create, update and delete are refused by Argo CD). Inbound it listens on the pod address and demands `MCP_AUTH_TOKEN`, which agentgateway adds from the Secret `agentgateway-system/argocd-mcp-token`. `bootstrap.sh` makes the Secret `argocd/argocd-mcp` (`api-token`, `auth-token`) and the gateway's copy once, by logging in inside the `argocd-server` pod with the initial admin password; if that password was changed, it prints a line and the pod stays in `CreateContainerConfigError`. 16 tools `observed` 2026-12-11. RemoteMCPServer `argocd`.

**Gitea MCP** (only with `localGitea`): `mcp.yaml` also makes the Deployment and Service `gitea-mcp` in the namespace `gitea` (image `images.giteaMcp` in the lock file: the course's own build of upstream `gitea.com/gitea/gitea-mcp` `v1.13.0`, `ghcr.io/dimetron/agent-platform-course/gitea-mcp`, made by the learner repo workflow `mcp-images`; HTTP mode on 8080, `/mcp`, `GITEA_HOST` = the Gitea Service). The server holds no token: each request carries one, which the gateway adds from the Secret `agentgateway-system/gitea-mcp-token` (key `Authorization`, made once by `bootstrap.sh` with `gitea admin user generate-access-token`, scopes `write:repository,read:user`). The image sets a command and no entrypoint: the Deployment must name `/app/gitea-mcp` in `command`, or the flags replace the binary and the container fails with `exec: "-t": executable file not found`. 48 tools `observed`. To move to a newer gitea-mcp: change the tag and commit in that workflow, run it, and put the digest it prints in the lock file (a pin change).

**Tracing.** `AgentgatewayPolicy` `tracing` on `agentgateway-proxy`: gRPC to the Service `otel-opentelemetry-collector` in `observability`, port 4317, `randomSampling: "true"`. Since 2026-12-13 it also adds two attributes to the gateway's span of a model call: `gen_ai.input.messages` from the CEL value `llm.prompt` and `gen_ai.output.messages` from `llm.completion`. Phoenix's judge for the agents `claude` and `pi-go` reads them (`otel-collector`, default evaluators). Every prompt and answer that passes the gateway is therefore stored a second time in the trace store. The cross-namespace reference is allowed by the `ReferenceGrant` `tracing-from-agentgateway` in `observability`.

**Admin UI.** `AgentgatewayParameters` `agentgateway-proxy` sets `rawConfig.config.adminAddr: "0.0.0.0:15000"`; Service `agentgateway-admin`; a NetworkPolicy admits any pod on ports 80 and 8080 and only `agentgateway-ui-oauth2-proxy` on 15000; the oauth2-proxy Deployment (image `images.oauth2Proxy`) signs the learner in at Keycloak with the Secret `agentgateway-ui-oauth2-proxy`. In this (xDS, read-only) mode the UI has no MCP pages: MCP servers show under Routes only (`ui/src/components/Shell.tsx` at `v1.8.1`, `hasMcp: !dumpMode`).

**Request log**. The same `rawConfig` sets `config.logging.database.url: sqlite:///tmp/request-log.db` and `frontendPolicies.accessLog.database.llm` (value `requestLog.llm`: `full` or `metadata`). The UI pages `/ui/llm/logs` and `/ui/llm/analytics` then have data; the menu does not link them in this mode. The file is in the pod's `emptyDir`: the log is lost when the pod is replaced, and a change of `rawConfig` replaces the pod. No cost catalog is set, so Cost is empty. Do not move the gateway to standalone to get the fuller menu: the models, policies and routes are CRDs under ArgoCD.

## Rules that bite

1. **The gateway holds the provider keys; clients hold virtual keys.** A provider key is never in Git, in a ModelConfig or in `kagent`. To change the key or the provider, run `bootstrap.sh` again with the new variable; it rewrites the Secret and the root Application's `model.provider`. A virtual key opens the gateway only.
2. **One default provider, and extra providers beside it, all on one path.** Every ModelConfig uses the base URL `/v1`; the model name chooses the provider. `default` (`*`) serves `model.provider`. Each enabled entry of `model.extra` (set by `bootstrap.sh` when it finds more keys; `LLM_EXTRA_PROVIDERS`, `LLM_MODEL_<PROVIDER>`) renders two models, a Secret reference `llm-secret-<name>` and a ModelConfig. The more specific match wins over `*`.
3. **`host` and `pathPrefix` have no default in the component** (`components/agentgateway/values.yaml`): a default would leak into providers that use their own endpoint. Set them per provider in `apps/values.yaml` only.
4. **Ollama Cloud and OpenRouter are `type: openai` with another host.** They speak the OpenAI API; do not invent a provider type.
5. **A route for a new UI goes in `components/ingress/values.yaml` (`routes`)**, not in a new Gateway. The HTTPRoute is created in the Service's own namespace, so that namespace must exist and the `ingress` Application needs no ReferenceGrant.
6. **`*.localhost` is for the browser only**. Pods call Services. oauth2-proxy therefore runs with `--skip-oidc-discovery` and names the public login URL and the Service token and key URLs separately.
7. **The admin UI has no login of its own and listens on localhost by default.** Opening it to the pod network is safe only with the NetworkPolicy beside it; keep both in the same file. The UI is read-only in this mode.
8. **The Gateway API version is written in two places:** `components/gateway-api/kustomization.yaml` and `gatewayApi.version` in the lock file. kustomize cannot read the lock file; change both together.
9. **A cross-namespace `backendRef` needs a ReferenceGrant in the target namespace.** The tracing policy is the one case today.
10. **Two Platform clusters cannot run on one machine:** both need host port 8080, and the port is part of every issuer and redirect URL.
11. **One credential per origin for an agent**: kagent marks an Agent `Compatible=False`, "conflicting credentials for http://...:80 header authorization", when its ModelConfig key and an MCP server's header are different Secrets on the same scheme, host and port. That is why MCP has its own listener port, and why every RemoteMCPServer behind the gateway uses the same `mcp-bearer`.
12. **Everything on `agentgateway-proxy` needs a virtual key**, also a `curl` from a lab or a new route you add. Without one the answer is HTTP 401 from the gateway, before any provider is called. The clients with a key of their own are listed in the `sso-secrets` Job (`components/sso`): `default`, one per provider, `claude`, `mcp`, `langfuse` and, since 2026-12-12, `phoenix` (Phoenix's model provider at the gateway; its copy is the Secret `observability/phoenix-llm-provider`). A new client is a new name in that list; the Job runs only when the `sso-secrets` Application syncs.
13. **The `sso-secrets` Job is a hook: a change to its script runs only when that Application syncs.** On an existing cluster trigger a sync of `sso-secrets` after changing the list of clients.

## Known failures

- **Model call returns the provider's own 401:** the route, host and TLS work, the key is wrong or missing. Check `llm-secret` exists; never print it.
- **`AgentgatewayModel` not Accepted**: read `.status.parents[].conditions`; the listener must allow the kind `AgentgatewayModel` (`gateway.yaml`).
- **Every model or MCP call returns 401 from the gateway:** the caller sent no virtual key or a wrong one. Check that `kagent/agentgateway-virtual-keys` and `agentgateway-system/virtual-keys` exist (the `sso-secrets` Job) and that the policy `virtual-keys` is Accepted with the message "Policy accepted": an invalid CEL expression is reported in that message while the condition still says True, and then every call is refused.
- **`http://<name>.localhost:8080` refuses the connection:** `platform-ingress` is not Programmed, or the kind cluster was created without the port mapping (`kind/kind-config.yaml`), or another process holds 8080.
- **`agentgateway.localhost` login loop:** Secret `agentgateway-ui-oauth2-proxy` missing or the realm client secret changed (`keycloak-sso`).
- **No gateway span in Langfuse:** policy `tracing` not Accepted (ReferenceGrant missing, wrong Service name) or the collector is down (`otel-collector`).

## How to verify

Read-only, from the install test (steps 5, 5b, 5c):

```sh
C="--context kind-platform"
kubectl $C -n argocd get applications.argoproj.io gateway-api-crds agentgateway-crds agentgateway agentgateway-routes ingress
kubectl $C -n agentgateway-system wait --for=condition=Programmed gateway/agentgateway-proxy gateway/platform-ingress --timeout=180s
kubectl $C -n agentgateway-system get agentgatewaymodel,agentgatewaybackend,httproute
kubectl $C -n agentgateway-system get agentgatewaypolicy virtual-keys -o jsonpath='{.status.ancestors[0].conditions[?(@.type=="Accepted")].message}{"\n"}'   # must say: Policy accepted
kubectl $C -n kagent get remotemcpserver                               # kagent-tools, kagent-api-tools (and github): Accepted, URL names agentgateway-proxy
kubectl $C -n agentgateway-system get agentgatewaypolicy tracing -o jsonpath='{.status.ancestors[0].conditions[?(@.type=="Accepted")].status}{"\n"}'
kubectl $C get httproute -A
kubectl $C -n agentgateway-system get secret llm-secret -o jsonpath='{.metadata.name}{"\n"}'     # exists; do not read .data
curl -s -o /dev/null -w '%{http_code}\n' --max-time 10 http://keycloak.localhost:8080/realms/platform/.well-known/openid-configuration
```

Render without a cluster: `helm template t course/platform/components/agentgateway --set oauth2ProxyImage=x` and `helm template t course/platform/components/ingress`. A change is `TESTED` only after `task test` and a dated record in `research/dry-runs/` (`course-lab-testing`).
