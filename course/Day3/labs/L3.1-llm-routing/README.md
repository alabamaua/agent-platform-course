# L3.1 — Multi-provider routing and failover in agentgateway

Runs on the Platform from Day 1; installs nothing. Ukrainian: [README.uk.md](README.uk.md).

## Goal
One model endpoint for all agents; the gateway holds the provider keys, maps aliases to models and fails over when a provider is unhealthy. Time: 45 min.

## Part A — aliases (standalone)
1. `export OPENAI_API_KEY=... ANTHROPIC_API_KEY=...` (never in a file).
2. Start the binary: `agentgateway -f gateway-aliases.yaml` (listener `:4000`).
3. `./test.sh` step 1. Expect HTTP 200 and a completion containing `pong` for model `smart`. For Anthropic use model `anthropic/<model id>`; the prefix is stripped by a CEL expression.
4. Re-point `smart` to `provider: anthropic` in the file and restart: clients and kagent need no change. That is the point of an alias.

## Part B — failover (standalone, route form)
1. Stop the gateway; start `agentgateway -f gateway-failover.yaml`.
2. Run `test.sh` step 1: the primary (group 0) answers.
3. Restart with a wrong `OPENAI_API_KEY`. Call three or more times: the primary returns 401 (counted as unhealthy by the `unhealthyExpression`), is evicted for 60 s after 3 consecutive failures, then group 1 answers.

## Part C — failover in Kubernetes mode
1. agentgateway is already running from Day 1; do not install it again. Check it with the commands in [../README.md](../README.md) ("Nothing to install: check what Day 1 left running"). Only the `Gateway` object (`k8s/00-gateway.yaml`, step 3) is new. Provider keys reach the cluster as Secrets; with ArgoCD the Secret itself must not be committed.
2. `export OPENAI_API_KEY ANTHROPIC_API_KEY; ./k8s/01-secrets.sh`.
3. `kubectl apply -f k8s/00-gateway.yaml -f k8s/02-failover-backend.yaml`.
4. `kubectl -n agentgateway-system get agentgatewaybackend,agentgatewaypolicy,httproute` and read the `Accepted` conditions.
5. `kubectl -n agentgateway-system port-forward deployment/agentgateway-proxy 4000:80`, then `./test.sh`.
6. Replace `openai-secret` with a wrong value (command in `test.sh`) and repeat.
7. Point kagent at the gateway: `kubectl apply -f k8s/03-kagent-modelconfig.yaml`; create an Agent that uses `gateway-llm` and send one message.

## Checkpoint
- [ ] Alias `smart` answers through the gateway without a provider key in kagent.
- [ ] With the primary broken, the same request still succeeds; you can say which provider answered and why (eviction after N failures, for D seconds).
- [ ] `kubectl get modelconfig gateway-llm` shows the object accepted.
