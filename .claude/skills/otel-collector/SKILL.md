name: otel-collector
description: Install, configure or debug the Platform's shared OpenTelemetry Collector under course/platform (the otel-collector ArgoCD Application). Use when changing receivers, processors, exporters or pipelines, adding a component that must send traces, changing the Langfuse exporter or its auth Secret, or when spans do not arrive.

# The OTel Collector in the Platform

Source: the files below, ADR-0006 (Langfuse receives all traces) and ADR-0011 (one shared collector, TaskStore spans dropped, content capture). The chart and version are `charts.otelCollector` in `platform-lock.json`; `AGENTS.md` wins on pins. Langfuse itself (ingestion rules, keys, ClickHouse) is the `langfuse-selfhost` skill. Collector settings this repo does not set are not described here: read the chart's `values.yaml` at the pinned version and the collector's own docs.

The Application and its checkpoints (`5c-collector`, `6-trace`) are in the install test, but no dated record in `research/dry-runs/` includes them yet.

## How it is installed here

Files: `course/platform/apps/templates/wave1-7-observability.yaml` (`otel-collector`), `components/sso/templates/secrets-job.yaml` (the auth Secret), `components/observability/templates/referencegrant.yaml`, and the senders: `apps/templates/wave6-kagent-gateway.yaml` (kagent), `components/agentgateway/templates/tracing.yaml` (the gateway).

| Item | Value |
|---|---|
| Application | `otel-collector`, wave 7, namespace `observability`, prune on |
| Chart | `opentelemetry-collector`, release `otel`, `mode: deployment`, one replica, requests 50m CPU and 128Mi, limit 512Mi |
| Image | `otel/opentelemetry-collector-contrib`, command `otelcol-contrib` (the `filter` processor is in contrib). The tag is the chart's `appVersion` |
| Address for senders | `otel-opentelemetry-collector.observability.svc.cluster.local`, **4317** gRPC and **4318** HTTP |
| Receivers | `otlp` only; `jaeger`, `zipkin`, `prometheus` and their ports are switched off |
| Processors | `memory_limiter` (80 %, spike 25 %), `filter/taskstore`, `batch` |
| Exporters | `otlphttp/langfuse` to `http://langfuse-web.langfuse.svc.cluster.local:3000/api/public/otel` with the headers `authorization: ${env:LANGFUSE_AUTH}` and `x-langfuse-ingestion-version: "4"`; `debug` (basic) |
| Pipelines | `traces` only: `otlp` -> `memory_limiter, filter/taskstore, batch` -> `otlphttp/langfuse, debug`. `metrics` and `logs` are null |
| Auth Secret | `observability/otlp-langfuse`, key `authorization` = `Basic base64(public-key:secret-key)` of the Langfuse project, written by the `sso-secrets` Job at wave 1 and read as the env var `LANGFUSE_AUTH` |

**The trace store** (`observability.provider` in `apps/values.yaml`, set by `bootstrap.sh` from `OBSERVABILITY_PROVIDER`; added 2026-12-12). One store, one exporter. The rows of the table above that name Langfuse (`otlphttp/langfuse`, `LANGFUSE_AUTH`, the Secret `otlp-langfuse`) hold only with `langfuse`.

| Provider | Applications | Chart (lock key) | Exporter | Route | MCP server for agents | Storage |
|---|---|---|---|---|---|---|
| `phoenix` (default) | `phoenix`, wave 2 (it needs only its namespace and takes about 30 s to start) | `arizephoenix/phoenix-helm` `15.0.0` (`charts.phoenix`) | `otlphttp/phoenix` to `http://phoenix-svc.observability.svc.cluster.local:6006` | `phoenix.localhost` to `phoenix-svc:6006` | RemoteMCPServer `phoenix`, `/mcp/phoenix` on the gateway to `phoenix-svc:6006/mcp`, no key | SQLite on the PVC `phoenix-data-pvc`, 5Gi |
| `langfuse` | `clickhouse-operator` (wave 1), `langfuse` (wave 7), the Cluster `langfuse-pg` in `postgres`, the bucket objects in `observability` | see `langfuse-selfhost` | `otlphttp/langfuse` | `langfuse.localhost` | RemoteMCPServer `langfuse`, `/mcp/langfuse` | ClickHouse, Keeper, PostgreSQL, Valkey, the bucket |
| `tempo` | `tempo`, wave 2 | `grafana-community/tempo` `3.2.2` (`charts.tempo`), single binary | `otlphttp/tempo` to `http://tempo.observability.svc.cluster.local:4318` | `tempo.localhost` to `tempo:3200` (query API, no UI) | none | StatefulSet volume `storage-tempo-0`, 5Gi, retention `observability.tempo.retention` (72h) |

Where the switch reaches: `apps/templates/wave1-7-observability.yaml` (Applications, exporter), `wave1-5-substrate.yaml` (`postgres` gets `langfuse`), `wave6-kagent-gateway.yaml` (`langfuseMcp.enabled`, `phoenixMcp.enabled` for `agentgateway-routes`; `traces.provider` for `agents`; the three route flags for `ingress`), `components/agentgateway/templates/mcp.yaml`, `components/agents/templates/agent-builder.yaml` (tools and instructions per store), `components/ingress/templates/gateway.yaml`. Rendered with `langfuse`, each component is the same as before the switch existed.

What bites:
- **Phoenix values are a `values:` string, not `valuesObject`.** ArgoCD drops a null from `valuesObject`; without `rollingUpdate: null` the chart renders `Recreate` together with rolling-update settings and the Deployment is refused.
- **Phoenix's MCP server: code mode is off** (`server.enableMcpCodeMode: false`). In code mode it lists 7 meta tools (`execute`, `search`, ...) and an agent must write Python; with it off it lists 167 tools one by one. Many delete things: an Agent gets a `tools:` list of names. `agent-builder` has `getProjects`, `listProjectSessions`, `getSession`, `listProjectTraces`, `getSpans`, `spanSearch`, `getSpan`.
- **A kagent Session id is Phoenix's `session_id`** (the agent's spans carry `session.id`); the gateway's model-call span is `POST /v1/chat/completions`.
- **Phoenix runs with auth off** (`enableAuth: false`), so the collector and the gateway need no key and the UI has no sign-in. The chart mounts its auth keys anyway and would generate random ones on every render; they are fixed, meaningless strings in the Application. Turning auth on needs real keys from a Secret outside Git, an API key for the exporter and for the MCP backend.
- **A provider change must not leave an Application OutOfSync.** The Application health check reports `Progressing` until `Synced`, and the root waits wave by wave. So the Cluster `langfuse-pg` carries `compare-options: IgnoreExtraneous` (prune is off in `postgres`), and `observability` has prune on. Before both, a change away from `langfuse` stopped the root at wave 2, then at wave 6, and the new store was never created.
- **Going back to `langfuse` on the same cluster:** the ClickHouse operator makes new Keeper credentials, the old Keeper volume refuses them and `langfuse-clickhouse-0-0-0` crash-loops with `Coordination error: Not authenticated`; `langfuse-web` then fails its migrations. Delete the PVCs `clickhouse-storage-volume-langfuse-clickhouse-0-0-0` and `clickhouse-storage-volume-langfuse-keeper-0-0` first (the delete itself was not run).
- **The Applications `langfuse` and `clickhouse-operator` are deleted with their resources on a change of provider**, although they carry `Delete=false`: that option did not stop the root's prune.
- **A failed first sync blocks the fix.** The child retries the old manifest and the root waits for the child's health, so a corrected push is not picked up. End the operation: `kubectl patch application platform -n argocd --type json -p '[{"op":"remove","path":"/operation"}]'` (and the child's, when it is the one retrying).
- **The Tempo chart needs its default `receivers` block**: removing `jaeger` breaks the chart's port templates. The repo `grafana/helm-charts` marks its `tempo` chart deprecated (it stops at Tempo 2.9.0); the pin is the `grafana-community` chart. No Grafana is installed.

Verify the store: `curl -s 'http://phoenix.localhost:8080/v1/projects/default/sessions?limit=5'`, or `curl -sG http://tempo.localhost:8080/api/search --data-urlencode 'q={ name = "POST /v1/chat/completions" }'`; the tool server: `kubectl get remotemcpserver phoenix -n kagent -o jsonpath='{.status.discoveredTools[*].name}'`. The install test asserts all of it for the provider it finds (`5c-phoenix-host`, `5c-trace-mcp`, `5c-trace-mcp-agent`, `6-trace`, `6-trace-linked`).

Who sends today: the kagent controller and every agent runtime (`config.telemetry.traces` and `config.runtimeDefaults.telemetry.traces`, gRPC to 4317), and agentgateway (`AgentgatewayPolicy` `tracing`, gRPC to 4317).

## Phoenix: the project, the model provider and evaluations (2026-12-12)

- **Project `kagent`.** Phoenix files a span under the project named by the resource attribute `openinference.project.name`, and under `default` without it. No sender sets it, so the collector does, for every sender: the processor `resource/phoenix-project` (only with `phoenix`) upserts it with `observability.phoenix.project` (`apps/values.yaml`, default `kagent`, the agents' namespace). It must be the same for every sender, because the spans of one trace come from kagent, the agent runtimes and agentgateway. The install test and the prompts of `agent-builder` and `evals-agent` get the same value (`traces.project`). Spans stored before the change stay in `default`.
- **Model provider.** `components/agents/templates/phoenix-llm-provider.yaml` (Application `agents`, only with `phoenix` and `agents.phoenixLlmProvider.enabled`): a ConfigMap and a PostSync Job that calls Phoenix's GraphQL API (`/graphql`, no auth here) and creates or patches the custom provider `agentgateway`: OpenAI SDK, `CHAT_COMPLETIONS`, base URL of the gateway, API key = the virtual key `phoenix` (Secret `observability/phoenix-llm-provider`, from the `sso-secrets` Job). Phoenix has no declarative object for a provider. Test it: the MCP tool `createChatCompletion` with the model `custom:<provider id>:<model name>`.
- **How Phoenix evaluates**: an *evaluator* is a definition (code or llm) and scores nothing; a *project evaluator* attaches it to a project with a target (`SPAN`, `TRACE`, `SESSION`), a filter and a sampling rate, and Phoenix then scores new data and writes an annotation named after the project evaluator. An annotation configuration is only for people annotating in the UI.
- **Default evaluators (2026-12-13).** `components/agents/templates/phoenix-evaluators.yaml` (Application `agents`, only with `phoenix`): a ConfigMap and a PostSync Job on Phoenix's REST API (`/v1/evaluators`, `/v1/prompts`, `/v1/projects/<project>/evaluators`). The list is `phoenixEvaluators.evaluators` in `components/agents/values.yaml`; the code and the judge prompts are files under `components/agents/files/phoenix-evaluators/` (`<name>.py`, or `<name>.system.md` and `<name>.user.md`). Four code evaluators and three LLM judges. `model_call_outcome` runs on the gateway's span of every model call (`span_kind == 'LLM' and 'POST /v1/' in name`) and is the only one that sees the agents `claude` and `pi-go`: their Harnesses send no `a2a.request` or `generate_content` span, and the gateway span carried status and token counts but no text. Since then the gateway's tracing policy adds `gen_ai.input.messages` (`llm.prompt`) and `gen_ai.output.messages` (`llm.completion`) to its span (`agentgateway-platform`, Tracing), and the judge `harness_answers_question` (`promptFrom: answers_question`) runs on it for these two: `claude` is the only caller of `POST /v1/messages` (final answer: `llm.finish_reason` `end_turn`), `pi-go` is matched by `'You are pi-go' in attributes['gen_ai']['input']['messages']`. **Never widen that filter to every `POST /v1/chat/completions`**: the judges' own calls are such spans and would be judged in turn. The Job creates what is missing, writes a new code or prompt version when Git differs, and sets the filter and the mapping from Git; it never changes `enabled` or the sampling rate of an attached evaluator and deletes nothing. The install test checks them (`5c-phoenix-evaluators`). Rules: (1) **a judge must map its variables from `metadata.attributes.gen_ai.input.messages`, `gen_ai.output.messages` and `gen_ai.system_instructions`**: the kagent ADK agents have no `input`/`output` on the LLM span at all and Phoenix derives them from `llm.*`, while the agents on the course's ADK Go harness set `output.value` to `{"model": "..."}`, and a judge on Phoenix's default `output` then called 71 of 119 answers "no" because it saw only the model's name. The `gen_ai.*` path is a JSON string for the first kind and a list for the second; `attributes.gen_ai...` without `metadata.` maps nothing. (2) **A judge at sampling 1 triples the model calls of every turn** (two judges), health pings included; the default is 0.1. (3) Phoenix's volume is deleted when the trace store changes away from Phoenix: the Job is what brings the evaluators back.
- **What bit, none of it visible in the tool schemas:**
  1. A code evaluator needs `sandbox_config_id` (`getSandboxConfigs`; `default-monty-python` worked) and a top-level `def evaluate(output=None, input=None, metadata=None)`; any other function name is refused with a 422 that says so.
  2. An LLM evaluator's prompt version must have `tools`: one function named exactly like the output config, with a `label` enum and an `explanation`. Without it the evaluator is created, scores nothing, and only Phoenix's log says `Evaluator prompts require tools`. LLM evaluators take only `CATEGORICAL` outputs.
  3. The root span of a kagent turn's trace is a gRPC span with no input or output, so a `TRACE` evaluator gets `input: null, output: null` (metadata only), and every small API call is a trace too. The text is on the span `generate_content <model>` (`span_kind` LLM): `input.messages`, `output.messages`.
  4. A turn with tools has several such spans; only the one with `llm.finish_reason` `stop` holds the answer. The filter that works: `span_kind == 'LLM' and 'generate_content' in name and attributes['llm']['finish_reason'] == 'stop'`. Tool calls: `span_kind == 'TOOL'`.
  5. Each project evaluator writes its own traces to a project named `project-evaluator-<id>`; a failed evaluation shows there.
  6. A judge is one model call per scored span. `task health` and `task test-agents` produce spans that are scored.
- `SESSION` evaluators were not tried.

## Add a sender

1. Point it at the Service above: gRPC `:4317` or HTTP `:4318`. Never at Langfuse directly: one collector is the decision.
2. If the sender names the Service from another namespace through a Gateway API `backendRef`, the `ReferenceGrant` in `components/observability/templates/referencegrant.yaml` must list the sender's kind and namespace. A plain OTLP client needs nothing.
3. If `observability` ever gets a default-deny NetworkPolicy, add an ingress rule for the sender. There is none today.
4. Add a checkpoint to the install test that counts the sender's spans in Langfuse (the `spans` helper in step 5c).

## Rules that bite

1. **Langfuse takes OTLP over HTTP only.** The exporter must be `otlphttp`, never `otlp` (gRPC). The exporter appends `/v1/traces` to the base path `/api/public/otel`.
2. **`x-langfuse-ingestion-version: "4"` must stay** or traces show up minutes late.
3. **The auth header is derived from the Langfuse project keys.** If `langfuse-init` changes, `otlp-langfuse` must be rewritten by the same Job run, and the collector restarted: it reads the Secret into an env var at start.
4. **`filter/taskstore` drops spans on purpose**: the per-chunk `TaskStoreService/` RPC spans push a trace past the 10 000-span cap. A "missing" TaskStore span is not a fault. `error_mode: ignore` keeps a bad OTTL match from failing the pipeline.
5. **Content is on the spans** when the sender captures it (kagent `captureContent: true`). The collector does not redact. For sensitive data switch capture off at the sender, or add a processor here and record the decision.
6. **A null in `config` removes a default of the chart.** `jaeger: null`, `metrics: null` and so on are deliberate: without them the chart's default receiver or pipeline comes back (check with `helm template` before removing one).
7. **`memory_limiter` is first in the pipeline** and the container has a 512Mi limit; raise both together.
8. **Metrics and logs go nowhere.** Adding a pipeline needs a backend and a decision; Langfuse takes traces only.

## Known failures

None was recorded in a dry run; these are `inferred` from the configuration. Confirm in the collector's log.

- **Exporter logs 401:** `otlp-langfuse` does not match the project keys (Langfuse was initialised with other keys, or the Secret is older than `langfuse-init`).
- **Exporter logs 404:** the endpoint path is wrong; it must end in `/api/public/otel`.
- **Exporter logs connection refused:** Langfuse web is not ready (it runs migrations at start); both are wave 7, so the collector retries until Langfuse is up.
- **Pod `CreateContainerConfigError`:** the Secret `otlp-langfuse` is missing; check the `sso-secrets` Job and that `observability` is in its `$namespaces` list.
- **Spans in the `debug` exporter's log but not in Langfuse:** the exporter, not the receiver, is the problem; see the first three.

## How to verify

Read-only; none prints the header.

```sh
C="--context kind-platform"
kubectl $C -n argocd get applications.argoproj.io otel-collector
kubectl $C -n observability rollout status deployment/otel-opentelemetry-collector --timeout=180s
kubectl $C -n observability get secret otlp-langfuse -o jsonpath='{.metadata.name}{"\n"}'
kubectl $C -n observability get svc otel-opentelemetry-collector          # ports 4317 and 4318
kubectl $C -n observability logs deploy/otel-opentelemetry-collector --tail=100 | grep -i -E "error|refused|401|404|langfuse"
kubectl $C -n observability get configmap -o name                        # the rendered collector config is in one of these
```

End to end, the install test's `6-trace` checkpoint: after one chat through the gateway, Langfuse's ClickHouse holds a span named `POST /v1/chat/completions` within 60 s. Render without a cluster: `helm template platform course/platform/apps -f course/platform/platform-lock.json --set repoURL=http://example/platform.git` and read the `otel-collector` Application. A change is `TESTED` only after `task test` and a dated record in `research/dry-runs/` (`course-lab-testing`).
