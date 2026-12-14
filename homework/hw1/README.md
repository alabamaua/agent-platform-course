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
export <PROVIDER>_API_KEY=...      # one provider key, kept out of Git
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
2. **Timing:** the turn after the pause, resume included, took no more than one or two observer ticks, roughly 3 to 6 s. The turn did not have to boot a runtime, because it resumed from the snapshot.
3. **What survives:**
   - The conversation survives a suspend. "pelican" is in the Session history in PostgreSQL (`kagent-pg`), and the resumed agent reads it back from there.
   - Process memory does not survive. A word kept only in a Go variable of the runtime would be lost once the Actor is suspended.

## Cleanup

```bash
kubectl --context kind-platform delete agent hello -n kagent   # after L1.5
task down                                                       # kind delete cluster --name platform
```
