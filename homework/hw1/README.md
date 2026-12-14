# HW1: Day 1 labs (Platform install and first Agent)

Evidence for the Day 1 labs in [`course/Day1/labs`](../../course/Day1/labs/README.md), run on 2026-12-14 on macOS arm64 against the kind cluster `kind-platform`.

| Lab | Status | Evidence |
|---|---|---|
| L1.0 tools | Done | [L1.0-tools.txt](L1.0-tools.txt) |
| L1.1 Production install | Done | [L1.1-argo.txt](L1.1-argo.txt), [L1.1-ns-labels.txt](L1.1-ns-labels.txt), [argo.png](argo.png), [kagent.png](kagent.png) |
| L1.2 Simple install | Skipped | This is the fallback lab. L1.1 finished, so it was not needed |
| L1.3 agentgateway | Done | [L1.3-gtw.txt](L1.3-gtw.txt) |
| L1.4 hello agent | Done (terminal part) | [L1.4-hello-agent.txt](L1.4-hello-agent.txt), [L1.4-chat_output.txt](L1.4-chat_output.txt) |
| L1.5 suspend and resume | Done | [L1.5-observe.txt](L1.5-observe.txt) |
| L1.6 ADK Go hello | Not done | Optional |
| Install test (`task test`) | **PASS 64, FAIL 0** | [L1-e2e-test.txt](L1-e2e-test.txt) |

## Install test: one-shot proof

**Ran:** at 21:45, after the labs, against the existing cluster:

```bash
cd course/platform
task test          # CLUSTER=platform REUSE=1 ../Day1/labs/e2e/test-day1-install.sh
```

**Result:** `PASS 64  FAIL 0  SKIP 0  WARN 0` ([L1-e2e-test.txt](L1-e2e-test.txt)). It covers every checkpoint of L1.1, L1.3 and L1.4:

- **L1.1:**
  - 26 Applications are Synced/Healthy, in the expected sync waves. ArgoCD itself sees 27, counting the root `platform`.
  - Substrate has its CA pools, trust bundles, the `atelet` DaemonSet and the bucket `ate-snapshots`.
  - The 3 CloudNativePG Clusters are healthy.
  - SSO works for ArgoCD, kagent and agentgateway as `learner` in the group `platform-admins`.
- **L1.3:**
  - `default-model-config` calls the gateway.
  - Without a key, models and MCP both get `401`. With a virtual key, `/v1/models` answers `200`.
  - The MCP servers discover their tools through the gateway.
- **L1.4:**
  - The test Agent was `Ready` in 7 s, from its golden snapshot.
  - Its chat went through the gateway (provider `anthropic`, model `claude-haiku-5-5`).
  - **Phoenix holds the trace** `756e01ec44cf090641bcca98f6f712c7`. One trace links the agent spans (`invoke_agent`, `generate_content claude-haiku-5-5`) with the gateway spans (`POST /v1/chat/completions` → `api.anthropic.com`).
- **Observability:**
  - Phoenix is the only trace store: `langfuse.localhost` answers 404. So where the lab text says Langfuse, the trace is in Phoenix at `http://phoenix.localhost:8080`.

---

## L1.0: Tools

**Ran:**

```bash
cd course/Day1/labs/L1.0-tools
./check-tools.sh
```

**Result:** every required tool reports `ok`:

- docker 29.10.1
- kind v0.33.0
- kubectl v1.37.1
- go 1.27.5
- kubectl-ate
- kagent CLI 1.0.1
- task 3.54.0
- helm v4.3.0

The port check reports `8080 ... is in use`. That is expected, because the Platform cluster was already running when the check ran.

## L1.1: Production install

**Ran:**

```bash
cd course/platform
export ANTHROPIC_API_KEY=...      # provider key (the install test reports provider anthropic); kept out of Git
task up                            # ./bootstrap/bootstrap.sh: kind cluster, ArgoCD, Gitea, llm-secret, root Application
task watch                         # kubectl --context kind-platform get applications -n argocd -w
```

**Result:**

- Every Application is `Synced` / `Healthy` ([L1.1-argo.txt](L1.1-argo.txt)).
  - That makes 27 Applications: the 26 of the default install, plus `harnesses` from the optional Claude and pi-go Harnesses.
  - `substrate-podcert` and `metrics-server` appear twice because `-w` prints a row again when the Application is updated.
- The ArgoCD UI shows the same state ([argo.png](argo.png)): ArgoCD v3.6.4, **Healthy 27**, **Synced 27**, OutOfSync 0, Degraded 0.
  - The Helm charts are pinned: agentgateway v1.8.1, cert-manager v1.21.3, cnpg 0.29.2.
  - The Git Applications read `main` from the in-cluster Gitea.
- **SSO (Part C):** after one Keycloak login, the kagent UI shows the user `learner` ([kagent.png](kagent.png)). It lists 6 Agents, among them `agent-builder` (Harness `kagent-default`) and `claude` (Harness `claude-default`), all `Ready`.

**Part E: change Git, watch the sync.** I added `course/lab: day1` to the labels of the namespace `kagent` in `course/platform/components/namespaces/namespaces.yaml`, then:

```bash
task push                          # ./bootstrap/push-to-gitea.sh
kubectl --context kind-platform get namespace kagent --show-labels
```

```
kagent   Active   44m   ate.dev/api-access=true,course/lab=day1,kubernetes.io/metadata.name=kagent
```

ArgoCD synced the commit from Gitea, and the label appeared on the live namespace ([L1.1-ns-labels.txt](L1.1-ns-labels.txt)). Afterwards I removed the line from the working tree, so the committed `namespaces.yaml` is unchanged.

## L1.3: agentgateway

**Ran:**

```bash
k="kubectl --context kind-platform"
$k get gateway,agentgatewaymodel,agentgatewaybackend,agentgatewaypolicy -n agentgateway-system
$k get modelconfig claude-model-config -n kagent -o yaml | sed -n '/^spec:/,/^status:/p'
$k get remotemcpservers -n kagent
cd course/Day1/labs/L1.3-agentgateway && ./test.sh
```

**Result** ([L1.3-gtw.txt](L1.3-gtw.txt)):

- **Gateways:** `agentgateway-proxy` and `platform-ingress` both show `PROGRAMMED True`.
- **Models:** `claude` matches `claude-*`, and `default` matches `*`.
- **Backends:** 6 `mcp-*` backends (argocd, gitea, kagent-api, kagent-tools, phoenix, workflow-validator), all `ACCEPTED True`.
- **Policies:** `tracing` and `virtual-keys` are both accepted and attached.
- **ModelConfig `claude-model-config`:**
  - `baseUrl` is the gateway (`http://agentgateway-proxy.agentgateway-system.svc.cluster.local`).
  - The key comes from `apiKeySecret: agentgateway-virtual-keys` / `claude`, which is a virtual key, not the provider key.
  - The model is `claude-haiku-5-5`.
- **RemoteMCPServers:** all 8 are `ACCEPTED True`, and most of them route through `agentgateway-proxy:8080/mcp/<name>`.
- **`test.sh`:**

```
1. models, no key:        HTTP 401   (expect 401)
2. MCP, no key:           HTTP 401   (expect 401)
3. models, virtual key:   18 model names
4. chat, virtual key, model claude-haiku-5-5:
Hello there, friend. Welcome aboard!
```

**Checkpoint met:** the gateway answered 401 twice without a key, and the model answered with the virtual key. The provider key was never used directly.

## L1.4: Hello Agent

**Ran:**

```bash
cd course/Day1/labs/L1.4-hello-agent
kubectl --context kind-platform apply -f hello.yaml
kubectl --context kind-platform get agent hello -n kagent -w     # READY True
./chat.sh
kubectl ate get actors -a kagent --context kind-platform
```

**Result:**

- The Agent `hello` is `READY True` ([L1.4-hello-agent.txt](L1.4-hello-agent.txt)).
- `chat.sh` created the Session `01a275ff-42a1-799d-9595-53e54e90ce34` and the agent answered both messages ([L1.4-chat_output.txt](L1.4-chat_output.txt)). In the second answer it confirmed the word **"pelican"**.
- `kubectl ate get actors` shows one Actor per Session. Both use the template `kagent/hello-496e8b206f2b`, and both are `ACTOR_STATE_SUSPENDED` with no worker between turns:
  - `session-01a275ff-…` is the Session from `chat.sh`.
  - `session-01a27602-…` is a second chat.

**Trace in Phoenix (step 5)** ([L1.4-phoenix-trace.txt](L1.4-phoenix-trace.txt)). This Platform's trace store is Phoenix, not Langfuse. Open `http://phoenix.localhost:8080` and go to project `kagent` → Sessions → `01a275ff-42a1-799d-9595-53e54e90ce34`. From a terminal, the same data comes from the Phoenix REST API:

```bash
curl -s http://phoenix.localhost:8080/v1/sessions/01a275ff-42a1-799d-9595-53e54e90ce34 | jq '.data.traces[].trace_id'
curl -s 'http://phoenix.localhost:8080/v1/projects/kagent/spans?trace_id=<TRACE_ID>&limit=1000'
```

The Session holds **11 traces, one per chat turn**: the 2 turns of `chat.sh`, the L1.5 turns, and some extra turns in between.

Every turn is **one trace** that connects all three layers, so the model call went through the gateway. Here is the first `chat.sh` turn, trace `4c1b90ab632f89175467821c9f2d9857`:

```
lf.a2a.v1.A2AService/SendStreamingMessage   kagent controller -> agent (A2A)
  a2a.request
    invoke_agent hello                      agent runtime, session.id=01a275ff-...
      generate_content claude-haiku-5-5
        HTTP POST
          POST /v1/chat/completions         agentgateway-system/agentgateway-proxy, listener llm,
                                            2195/75 tokens, TTFT 526 ms, 828 ms, $0.000257
            POST api.anthropic.com:443      HTTP 200: only the gateway talks to the provider
```

**Checkpoint met:**
- The agent answers in the terminal.
- Phoenix shows that Session's trace, with the span `POST /v1/chat/completions` from `agentgateway-proxy`.

## L1.5: Suspend and resume

**Ran:** I started the observer in one terminal and chatted on the L1.4 Session from `course/platform` in a second terminal:

```bash
./observe.sh 01a275ff-42a1-799d-9595-53e54e90ce34                                   # terminal 1
task chat SESSION=01a275ff-42a1-799d-9595-53e54e90ce34 TASK="What word did I ask you to remember?"
task chat SESSION=01a275ff-42a1-799d-9595-53e54e90ce34 TASK="Repeat it once more."
task chat SESSION=01a275ff-42a1-799d-9595-53e54e90ce34 TASK="Repeat it once more. and wait 2 sec"
```

**Result** ([L1.5-observe.txt](L1.5-observe.txt)):

- The agent answered "pelican" on every turn: *"The word you asked me to remember is 'pelican.'"*, then *"Pelican."*
- The observer showed `ACTOR_STATE_SUSPENDED worker: <none>` between turns. During a turn it showed one line of `ACTOR_STATE_RUNNING worker: kagent/kagent-default-7965d96fb5-xcxgd`, at 21:36:36 and again at 21:37:04, and the Actor was suspended again on the next line.

**Checkpoint note:**

1. **Observer:** the Actor is suspended with no worker while idle. A message resumes it onto the `kagent-default` worker for one observer tick (about 3 s), and it is suspended again as soon as the turn ends. `RESUMING` was never caught because it is shorter than the 3 s interval.
2. **Timing:** the Phoenix traces measure each L1.5 turn, resume included, from the first span to the last ([L1.4-phoenix-trace.txt](L1.4-phoenix-trace.txt)).

   | Turn (EET) | Trace | Duration |
   |---|---|---|
   | 21:36:35, "What word did I ask you to remember?" | `7fbacb30…` | 1.5 s |
   | 21:36:48, "Repeat it once more." | `6d3c00d7…` | 1.0 s |
   | 21:37:02, "… and wait 2 sec" | `187cfc7a…` | 4.3 s |

   - In trace `7fbacb30…`, the gap between the controller's A2A span and the agent's `a2a.request` is 0.4 s (35.575 → 35.977). That is most likely the resume of the Actor from its snapshot. No runtime had to boot.
   - The "Repeat it once more." turn lasted 1.0 s, shorter than one observer tick, so the observer never caught it on a worker. The two longer turns each show up as one `RUNNING` line.
   - The lab asks for a one-minute pause before asking again; this turn came about 12 s after the previous one.
3. **What survives:**
   - The conversation survives a suspend. "pelican" is in the Session history in PostgreSQL (`kagent-pg`), and the resumed agent reads it back from there.
   - Process memory does not survive. A word kept only in a Go variable of the runtime would be lost once the Actor is suspended.

## Cleanup

```bash
kubectl --context kind-platform delete agent hello -n kagent   # after L1.5
task down                                                       # kind delete cluster --name platform
```
