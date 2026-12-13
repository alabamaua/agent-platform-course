#!/usr/bin/env bash
# Day 1 install, end to end: a fresh kind cluster -> ArgoCD -> the Production install from course/platform
# -> every checkpoint of labs L1.1, L1.3 and L1.4 as an assertion -> a test Agent that reaches Ready.
#
# One run writes one ledger (STATUS<TAB>CHECKPOINT<TAB>DETAIL) and an evidence folder under $WORK.
# Exit code 0 only when no checkpoint FAILed. SKIP is not a pass: a skipped checkpoint was not checked.
#
#   ./test-day1-install.sh                 # fresh cluster "platform-e2e", deleted at the end
#   KEEP_CLUSTER=1 ./test-day1-install.sh  # keep the cluster for a look around
#   CLUSTER=platform REUSE=1 ./test-day1-install.sh   # check a Platform that is already installed
#   OLLAMA_API_KEY=... KAGENT_CLI=/path/to/kagent ./test-day1-install.sh   # also run the chat checkpoint
#   ENV_FILE=/path/to/.env KAGENT_CLI=/path/to/kagent ./test-day1-install.sh  # the same, key from an env file
#
# It needs host port 8080 (platform-lock.json access.hostPort) for http://<name>.localhost:8080; a second
# cluster made by bootstrap.sh already holds that port, so stop it first or test it with REUSE=1.
#
# It checks the Applications of the default install, with the trace store the root Application names
# (observability.provider: phoenix by default, or langfuse, or tempo), and that store's sign of life, its
# route, its MCP server (phoenix and langfuse have one) and the trace of the chat. Optional ones (harnesses,
# tailscale-operator, tailscale) may stand beside them and are not asserted.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM="$(cd "$HERE/../../../platform" && pwd)"
LOCK="$PLATFORM/platform-lock.json"
CLUSTER="${CLUSTER:-platform-e2e}"
CTX="kind-$CLUSTER"
RUN_ID="day1-install-$(date +%Y%m%d-%H%M%S)"
WORK="${WORK:-${TMPDIR:-/tmp}/$RUN_ID}"
SYNC_TIMEOUT_S="${SYNC_TIMEOUT_S:-1500}"       # all Applications Synced and Healthy
AGENT_READY_TIMEOUT_S="${AGENT_READY_TIMEOUT_S:-900}"   # first Agent: image pulls plus the golden snapshot
KAGENT_CLI="${KAGENT_CLI:-kagent}"
CODEWORD="PONG-DAY1"
PORT="$(jq -er .access.hostPort "$LOCK")"
REALM="$(jq -er .access.realm "$LOCK")"
mkdir -p "$WORK/objects"
LEDGER="$WORK/results.txt"; : > "$LEDGER"
fails=0

k() { kubectl --context "$CTX" "$@"; }
lock() { jq -er "$1" "$LOCK"; }
step() { printf '\n==> %s\n' "$*"; }
record() { # status checkpoint detail
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$LEDGER"
  printf '  %-5s %-28s %s\n' "$1" "$2" "$3"
  [[ "$1" == FAIL ]] && fails=$((fails + 1))
  return 0
}
# check <checkpoint> <detail on pass> <command...>: PASS when the command succeeds, FAIL with its output otherwise.
check() {
  local name="$1" detail="$2" out; shift 2
  if out="$("$@" 2>&1)"; then record PASS "$name" "$detail"; else record FAIL "$name" "$(printf '%s' "$out" | tail -n 3 | tr '\n' ' ' | cut -c1-300)"; fi
}
count() { k get "$@" --no-headers 2>/dev/null | wc -l | tr -d ' '; }

cleanup() {
  [[ -n "${PF_PID:-}" ]] && kill "$PF_PID" 2>/dev/null
  [[ -n "${INGRESS_PF_PID:-}" ]] && kill "$INGRESS_PF_PID" 2>/dev/null
  if [[ -z "${KEEP_CLUSTER:-}" && -z "${REUSE:-}" ]]; then
    step "teardown: kind delete cluster --name $CLUSTER"
    kind delete cluster --name "$CLUSTER" >/dev/null 2>&1
  else
    echo; echo "cluster $CLUSTER kept (context $CTX)"
  fi
  # kind switches the current kubectl context to the new cluster; put the caller's context back.
  if [[ -n "${PREV_CONTEXT:-}" ]] && kubectl config get-contexts -o name | grep -qx "$PREV_CONTEXT"; then
    kubectl config use-context "$PREV_CONTEXT" >/dev/null
  fi
}
trap cleanup EXIT

# ---------------------------------------------------------------- 0. preflight
step "0 preflight"
PREV_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
missing=""
for tool in docker kind kubectl jq git curl; do command -v "$tool" >/dev/null || missing="$missing $tool"; done
if [[ -n "$missing" ]]; then
  record FAIL 0-tools "missing:$missing (pinned versions: platform-lock.json, lab L1.0)"; cat "$LEDGER"; exit 1
fi
{
  echo "date: $(date '+%Y-%m-%d %H:%M:%S %Z')"; echo "host: $(uname -srm)"
  echo "docker: $(docker info --format 'server {{.ServerVersion}}, {{.NCPU}} CPUs, {{.MemTotal}} bytes RAM' 2>&1)"
  echo "kind: $(kind version)"; echo "kubectl: $(kubectl version --client 2>/dev/null | head -n1)"
  echo "kagent CLI: $("$KAGENT_CLI" version --client 2>/dev/null | head -n1 || echo absent)"
  echo "OLLAMA_API_KEY: $([[ -n "${OLLAMA_API_KEY:-}" ]] && echo set || echo not set); ENV_FILE: ${ENV_FILE:-none}"
  echo "disk free: $(df -h "${TMPDIR:-/tmp}" | tail -n1 | awk '{print $4}')"
} > "$WORK/preflight.txt"
cat "$WORK/preflight.txt" | sed 's/^/  /'
docker info >/dev/null 2>&1 || { record FAIL 0-docker "Docker daemon is not running"; cat "$LEDGER"; exit 1; }
mem_gib=$(( $(docker info --format '{{.MemTotal}}') / 1073741824 ))
if (( mem_gib < 8 )); then record FAIL 0-docker-ram "${mem_gib} GiB; the run needs at least 8 GiB"; cat "$LEDGER"; exit 1; fi
record PASS 0-preflight "tools present; Docker ${mem_gib} GiB"
kind_have="$(kind version | awk '{print $2}')"
[[ "$kind_have" == "$(lock .kind.version)" ]] && record PASS 0-kind-version "$kind_have" ||
  record WARN 0-kind-version "have $kind_have, lock file says $(lock .kind.version)"

# ---------------------------------------------------------------- 1. bootstrap
step "1 bootstrap ($PLATFORM/bootstrap/bootstrap.sh)"
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER" && [[ -z "${REUSE:-}" ]]; then
  record FAIL 1-cluster "cluster $CLUSTER already exists; delete it, or set REUSE=1 to test it as it is"; cat "$LEDGER"
  KEEP_CLUSTER=1; exit 1
fi
if [[ -z "${REUSE:-}" ]] && (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
  record FAIL 1-host-port "port $PORT on 127.0.0.1 is in use (another Platform cluster or a port-forward?); the new cluster needs it"
  cat "$LEDGER"; KEEP_CLUSTER=1; exit 1
fi
start=$SECONDS
if [[ -n "${REUSE:-}" ]]; then
  record INFO 1-bootstrap "REUSE=1: bootstrap not run, testing the existing cluster"
else
  if CLUSTER="$CLUSTER" "$PLATFORM/bootstrap/bootstrap.sh" > "$WORK/bootstrap.log" 2>&1; then
    record PASS 1-bootstrap "cluster, ArgoCD $(lock .argocd.version) and the root Application in $((SECONDS - start))s"
  else
    record FAIL 1-bootstrap "$(tail -n 3 "$WORK/bootstrap.log" | tr '\n' ' ' | cut -c1-300)"; cat "$LEDGER"; exit 1
  fi
fi
node_version="$(k get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}')"
record INFO 1-kubernetes "node $node_version"
check 1-podcert-apis "clustertrustbundles and podcertificaterequests are served" \
  bash -c "kubectl --context $CTX api-resources --api-group=certificates.k8s.io -o name | grep -q clustertrustbundles &&
           kubectl --context $CTX api-resources --api-group=certificates.k8s.io -o name | grep -q podcertificaterequests"
arp_ok=1
for node in $(kind get nodes --name "$CLUSTER"); do
  [[ "$(docker exec "$node" sysctl -n net.ipv4.conf.all.proxy_arp)" == 1 ]] || arp_ok=0
done
(( arp_ok )) && record PASS 1-proxy-arp "net.ipv4.conf.all.proxy_arp=1 on every node" || record FAIL 1-proxy-arp "not set on every node"

# ---------------------------------------------------------------- 2. the sync
step "2 ArgoCD sync (up to ${SYNC_TIMEOUT_S}s)"
expected_apps="agentgateway agentgateway-crds agentgateway-routes agents cert-manager cnpg-operator gateway-api-crds ingress kagent kagent-crds keycloak keycloak-operator metrics-server namespaces observability otel-collector platform postgres sso-secrets substrate substrate-atelet substrate-bootstrap substrate-crds substrate-podcert trust-bundle-gate"
# The trace store (observability.provider of the root Application) decides which Applications exist.
obs_provider="$(k get application platform -n argocd -o json 2>/dev/null | jq -r '[.spec.source.helm.parameters[]? | select(.name == "observability.provider") | .value][0] // "phoenix"' 2>/dev/null)"
obs_provider="${obs_provider:-phoenix}"
case "$obs_provider" in
  langfuse) expected_apps+=" clickhouse-operator langfuse"; trace_mcp=langfuse ;;
  phoenix)  expected_apps+=" phoenix"; trace_mcp=phoenix ;;
  *)        expected_apps+=" $obs_provider"; trace_mcp="" ;;
esac
deadline=$((SECONDS + SYNC_TIMEOUT_S)); pending="?"
while (( SECONDS < deadline )); do
  apps="$(k get applications -n argocd -o json 2>/dev/null)"
  pending="$(for a in $expected_apps; do
      jq -r --arg a "$a" '[.items[] | select(.metadata.name == $a)][0] |
        if . == null then "\($a)=absent"
        elif .status.sync.status == "Synced" and .status.health.status == "Healthy" then empty
        else "\($a)=\(.status.sync.status // "?")/\(.status.health.status // "?")" end' <<<"$apps"
    done | tr '\n' ' ')"
  [[ -z "$pending" ]] && break
  printf '  %4ss waiting: %s\n' "$((SECONDS - start))" "$pending"
  sleep 20
done
k get applications -n argocd -o wide > "$WORK/applications.txt" 2>&1
k get applications -n argocd -o yaml > "$WORK/objects/applications.yaml" 2>&1
if [[ -z "$pending" ]]; then
  record PASS 2-sync "$(wc -w <<<"$expected_apps" | tr -d " ") Applications Synced and Healthy, $((SECONDS - start))s after the test started"
else
  record FAIL 2-sync "not Synced/Healthy after ${SYNC_TIMEOUT_S}s: $pending"
fi
waves="$(k get applications -n argocd -o json | jq -r '[.items[] | select(.metadata.name != "platform") |
  {w: (.metadata.annotations["argocd.argoproj.io/sync-wave"] | tonumber), n: .metadata.name}] | group_by(.w) |
  map("w\(.[0].w): \(map(.n) | join(","))") | join(" | ")')"
record INFO 2-waves "$waves"

# ---------------------------------------------------------------- 3. Agent Substrate
step "3 Agent Substrate"
pools=0
for s in service-dns-ca-pool pod-identity-ca-pool postgres-ca-pool; do k get secret "$s" -n podcertificate-controller-system >/dev/null 2>&1 && pools=$((pools + 1)); done
for s in actor-id-ca-pool egress-mitm-ca-pool actor-id-jwt-pool actor-id-ca-certs; do k get secret "$s" -n ate-system >/dev/null 2>&1 && pools=$((pools + 1)); done
[[ $pools == 7 ]] && record PASS 3-ca-pools "5 CA pools, the JWT pool and actor-id-ca-certs exist" || record FAIL 3-ca-pools "$pools of 7 Secrets exist"
check 3-api-authentication "ConfigMap ate-api-authentication carries the cluster issuer" \
  bash -c "kubectl --context $CTX get configmap ate-api-authentication -n ate-system -o jsonpath='{.data.authentication\.yaml}' | grep -q 'issuer: https://'"
live="$(k get clustertrustbundles -o json | jq '[.items[] | select((.spec.signerName | test("podcert.ate.dev/identity$")) and .metadata.labels["podcert.ate.dev/canarying"] == "live")] | length')"
[[ "$live" == 3 ]] && record PASS 3-trust-bundles "3 live pod-certificate trust bundles" || record FAIL 3-trust-bundles "$live of 3 live"
for d in ate-api-server ate-controller ate-idp-server atenet-router atenet-egress k8s-credential-provider rustfs; do
  check "3-deploy-$d" "available" k rollout status "deployment/$d" -n ate-system --timeout=120s
done
check 3-atelet "DaemonSet rolled out" k rollout status daemonset/atelet -n ate-system --timeout=120s
check 3-podcert-controller "available" k rollout status deployment/podcertificate-controller -n podcertificate-controller-system --timeout=120s
check 3-bucket "Job rustfs-bucket-init completed (bucket ate-snapshots)" k wait --for=condition=complete job/rustfs-bucket-init -n ate-system --timeout=120s
helm_atelet="$(k get daemonset atelet -n ate-system -o jsonpath='{.metadata.labels.app\.kubernetes\.io/instance}{.metadata.annotations.argocd\.argoproj\.io/tracking-id}')"
record INFO 3-atelet-owner "${helm_atelet:-no instance label or tracking id}"

# ---------------------------------------------------------------- 4. PostgreSQL (CNPG)
step "4 PostgreSQL on CloudNativePG"
pg_clusters="kagent/kagent-pg ate-system/substrate-pg keycloak/keycloak-pg"; [[ "$obs_provider" != langfuse ]] || pg_clusters+=" langfuse/langfuse-pg"
for c in $pg_clusters; do
  ns="${c%/*}"; name="${c#*/}"
  phase="$(k get cluster.postgresql.cnpg.io "$name" -n "$ns" -o jsonpath='{.status.phase}' 2>/dev/null)"
  [[ "$phase" == "Cluster in healthy state" ]] && record PASS "4-cluster-$name" "$phase" || record FAIL "4-cluster-$name" "phase: ${phase:-absent}"
done
dsn=0
for s in kagent/kagent-postgres-owner kagent/kagent-postgres-readwrite ate-system/substrate-postgres-owner ate-system/substrate-postgres-readwrite; do
  k get secret "${s#*/}" -n "${s%/*}" >/dev/null 2>&1 && dsn=$((dsn + 1))
done
[[ $dsn == 4 ]] && record PASS 4-connection-secrets "4 connection Secrets exist" || record FAIL 4-connection-secrets "$dsn of 4 exist"
bundled="$(count pods -A -l app=postgres)"
[[ "$bundled" == 0 ]] && record PASS 4-no-bundled-postgres "no bundled postgres pod: every database is a CloudNativePG Cluster" || record FAIL 4-no-bundled-postgres "$bundled bundled postgres pod(s)"

# ---------------------------------------------------------------- 5. kagent and the gateway
step "5 kagent and agentgateway"
for d in kagent-controller kagent-ui; do check "5-deploy-$d" "available" k rollout status "deployment/$d" -n kagent --timeout=180s; done
ready="$(k get workerpool kagent-default -n kagent -o jsonpath='{.status.readyReplicas}' 2>/dev/null)"
[[ "${ready:-0}" -ge 1 ]] && record PASS 5-workerpool "kagent-default has $ready ready worker(s)" || record FAIL 5-workerpool "kagent-default ready=${ready:-0}"
harnesses="$(k get harnesses -n kagent -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | sort | tr '\n' ' ')"
# The three Harnesses of the kagent chart must exist; an optional one (pi-go) may stand beside them.
missing=""; for h in claude-default codex-default kagent-default; do [[ " $harnesses" == *" $h "* ]] || missing+="$h "; done
[[ -z "$missing" ]] && record PASS 5-harnesses "$harnesses" || record FAIL 5-harnesses "missing: $missing, found: $harnesses"
base="$(k get modelconfig default-model-config -n kagent -o jsonpath='{.spec.openAI.baseUrl}' 2>/dev/null)"
[[ "$base" == *agentgateway-proxy.agentgateway-system* ]] && record PASS 5-modelconfig "default-model-config calls $base" || record FAIL 5-modelconfig "baseUrl: ${base:-absent}"
check 5-gateway "Gateway agentgateway-proxy is Programmed" k wait --for=condition=Programmed gateway/agentgateway-proxy -n agentgateway-system --timeout=180s
model_ok="$(k get agentgatewaymodel default -n agentgateway-system -o json 2>/dev/null | jq -r '[.status.parents[]?.conditions[]? | select(.type == "Accepted") | .status] | first // "absent"')"
[[ "$model_ok" == True ]] && record PASS 5-model "AgentgatewayModel default is Accepted" || record FAIL 5-model "AgentgatewayModel default Accepted: $model_ok"
# Virtual keys: the Gateway refuses a call without one, on the model listener and on the MCP listener.
vk_ok="$(k get agentgatewaypolicy virtual-keys -n agentgateway-system -o json 2>/dev/null | jq -r '[.status.ancestors[]?.conditions[]? | select(.type == "Accepted") | "\(.status) \(.message)"] | first // "absent"')"
[[ "$vk_ok" == "True Policy accepted" ]] && record PASS 5-virtual-keys "AgentgatewayPolicy virtual-keys Accepted" || record FAIL 5-virtual-keys "policy virtual-keys: $vk_ok"
# kubectl directly, not the k function: a function in the background leaves kubectl running after the kill.
kubectl --context "$CTX" port-forward -n agentgateway-system svc/agentgateway-proxy 18480:80 18481:8080 > "$WORK/gateway-pf.log" 2>&1 & GW_PF_PID=$!
sleep 3
vk="$(k get secret agentgateway-virtual-keys -n kagent -o jsonpath='{.data.default}' 2>/dev/null | base64 -d 2>/dev/null)"
code_nokey="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1:18480/v1/models)"
code_key="$(curl -s -o "$WORK/gateway-models.json" -w '%{http_code}' --max-time 10 -H "Authorization: Bearer $vk" http://127.0.0.1:18480/v1/models)"
code_mcp="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST http://127.0.0.1:18481/mcp/kagent-tools)"
unset vk; kill "$GW_PF_PID" 2>/dev/null
[[ "$code_nokey" == 401 && "$code_key" == 200 && "$code_mcp" == 401 ]] &&
  record PASS 5-gateway-closed "no key: HTTP 401 for models and for MCP; with a virtual key: /v1/models HTTP 200" ||
  record FAIL 5-gateway-closed "models without a key $code_nokey (want 401), with a key $code_key (want 200), MCP without a key $code_mcp (want 401)"
mcp_bad="$(k get remotemcpserver kagent-tools kagent-api-tools $trace_mcp argocd workflow-validator -n kagent -o json 2>/dev/null | jq -r '[.items[] | select(([.status.conditions[]? | select(.type == "Accepted" and .status == "True")] | length) == 0) | .metadata.name] | join(" ")')"
mcp_url="$(k get remotemcpserver kagent-tools -n kagent -o jsonpath='{.spec.url}' 2>/dev/null)"
[[ -z "$mcp_bad" && "$mcp_url" == *agentgateway-proxy* ]] && record PASS 5-mcp-through-gateway "RemoteMCPServers kagent-tools, kagent-api-tools, ${trace_mcp:+$trace_mcp, }argocd and workflow-validator discovered their tools through $mcp_url" ||
  record FAIL 5-mcp-through-gateway "not Accepted: ${mcp_bad:-none}; url: ${mcp_url:-absent}"

check 5-agent-builder "Agent agent-builder is Ready (kagent-tools, kagent-api-tools${trace_mcp:+ and $trace_mcp} as tools)" k wait --for=condition=Ready agent/agent-builder -n kagent --timeout="${AGENT_READY_TIMEOUT_S}s"
check 5-default-agents "Agents k8s-agent (components/agents/custom), llm-router and writer-critics (Demo Workflows) are Ready" k wait --for=condition=Ready agent/k8s-agent agent/llm-router agent/writer-critics -n kagent --timeout="${AGENT_READY_TIMEOUT_S}s"
# The GitHub option (GITHUB_TOKEN) brings three monitor agents.
if k get remotemcpserver github -n kagent >/dev/null 2>&1; then
  check 5-monitor-agents "Agents monitor-kagent, monitor-substrate and monitor-adk are Ready" k wait --for=condition=Ready agent/monitor-kagent agent/monitor-substrate agent/monitor-adk -n kagent --timeout="${AGENT_READY_TIMEOUT_S}s"
else
  record INFO 5-monitor-agents "the GitHub MCP server is not installed (GITHUB_TOKEN is not set): no monitor agents"
fi
# AgentBuilder creates agents through Git when the Gitea in the cluster is there: it must have no tool that writes to the cluster.
if k get deployment gitea -n gitea >/dev/null 2>&1; then
  ab_write="$(k get agent agent-builder -n kagent -o json 2>/dev/null | jq -r '[.spec.template.inline.tools[] | select(.mcp.server.name == "kagent-tools") | .mcp.tools[] | select(test("apply|patch|create|delete"))] | join(" ")')"
  [[ -z "$ab_write" ]] && record PASS 5-agent-builder-gitops "agent-builder has no cluster-writing tool; it has the Gitea and Argo CD tools" || record FAIL 5-agent-builder-gitops "agent-builder still has: $ab_write"
fi
# The pi-go option (HARNESS_PI_GO=true) brings its own Agent.
if k get harness pi-go -n kagent >/dev/null 2>&1; then
  check 5-pi-go-agent "Agent pi-go on the pi-go Harness is Ready" k wait --for=condition=Ready agent/pi-go -n kagent --timeout="${AGENT_READY_TIMEOUT_S}s"
else
  record INFO 5-pi-go-agent "the pi-go Harness is not installed (HARNESS_PI_GO is not set)"
fi
# The Gitea MCP server exists only with the Gitea in the cluster (no PLATFORM_REPO_URL).
if k get deployment gitea -n gitea >/dev/null 2>&1; then
  gitea_mcp="$(k get remotemcpserver gitea -n kagent -o json 2>/dev/null | jq -r '[.status.conditions[]? | select(.type == "Accepted") | "\(.status) \(.message)"] | first // "absent"')"
  [[ "$gitea_mcp" == True* ]] && record PASS 5-gitea-mcp "RemoteMCPServer gitea through agentgateway: ${gitea_mcp#True }" || record FAIL 5-gitea-mcp "RemoteMCPServer gitea: $gitea_mcp"
else
  record INFO 5-gitea-mcp "no Gitea in the cluster: the Gitea MCP server is not installed"
fi
# ---------------------------------------------------------------- 5b. identity and the way in
step "5b Keycloak, SSO and the UIs on http://<name>.localhost:$PORT"
check 5b-keycloak "Keycloak is Ready" k wait --for=condition=Ready keycloak/keycloak -n keycloak --timeout=300s
check 5b-realm "realm import is Done" k wait --for=condition=Done keycloakrealmimport/"$REALM" -n keycloak --timeout=300s
check 5b-ingress "Gateway platform-ingress is Programmed" k wait --for=condition=Programmed gateway/platform-ingress -n agentgateway-system --timeout=180s
for d in kagent/kagent-oauth2-proxy agentgateway-system/agentgateway-ui-oauth2-proxy argocd/argocd-dex-server argocd/argocd-server; do
  k rollout status "deployment/${d#*/}" -n "${d%/*}" --timeout=180s >/dev/null 2>&1
done
issuer="http://keycloak.localhost:$PORT/realms/$REALM"
# A cluster made without the host port mapping (an older one, tested with REUSE=1) gets a port-forward instead.
if ! curl -fsS --max-time 5 -o /dev/null "$issuer/.well-known/openid-configuration" 2>/dev/null; then
  kubectl --context "$CTX" port-forward -n agentgateway-system svc/platform-ingress-nodeport "$PORT:$PORT" > "$WORK/ingress-port-forward.log" 2>&1 & INGRESS_PF_PID=$!
  sleep 3
  record INFO 5b-access "no host port mapping on this cluster: using a port-forward to platform-ingress"
fi
got="$(curl -fsS --max-time 10 "$issuer/.well-known/openid-configuration" 2>"$WORK/issuer.err" | jq -r .issuer 2>/dev/null)"
[[ "$got" == "$issuer" ]] && record PASS 5b-issuer "$issuer answers from the host" || record FAIL 5b-issuer "got '${got:-nothing}': $(tail -n1 "$WORK/issuer.err" | cut -c1-200)"
learner_pw="$(k get secret platform-realm-secrets -n keycloak -o jsonpath='{.data.LEARNER_PASSWORD}' 2>/dev/null | base64 -d)"
jars="$WORK/cookies"; mkdir -p "$jars"

# Without a session each UI must send the browser to Keycloak (or to kagent's own login page), never show itself.
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://kagent.localhost:$PORT/api/agents")"
[[ "$code" == 401 || "$code" == 403 || "$code" == 302 ]] && record PASS 5b-kagent-closed "kagent API without a session: HTTP $code" || record FAIL 5b-kagent-closed "kagent API without a session: HTTP $code"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://agentgateway.localhost:$PORT/ui/")"
[[ "$code" == 302 ]] && record PASS 5b-agentgateway-closed "agentgateway UI without a session: HTTP 302 to Keycloak" || record FAIL 5b-agentgateway-closed "agentgateway UI without a session: HTTP $code"

if "$HERE/sso-login.sh" "http://kagent.localhost:$PORT/oauth2/start?rd=%2F" learner "$learner_pw" "$jars/kagent" > "$WORK/sso-kagent.txt" 2>&1 &&
   who="$(curl -fsS --max-time 10 -b "$jars/kagent" "http://kagent.localhost:$PORT/oauth2/userinfo" | jq -er .preferredUsername)" &&
   curl -fsS --max-time 10 -b "$jars/kagent" -o /dev/null "http://kagent.localhost:$PORT/api/agents"; then
  record PASS 5b-sso-kagent "signed in to the kagent UI as $who; the API answers with the session"
else
  record FAIL 5b-sso-kagent "$(tail -n 2 "$WORK/sso-kagent.txt" | tr '\n' ' ' | cut -c1-240)"
fi
if "$HERE/sso-login.sh" "http://agentgateway.localhost:$PORT/oauth2/start?rd=%2Fui%2F" learner "$learner_pw" "$jars/agentgateway" > "$WORK/sso-agentgateway.txt" 2>&1 &&
   curl -fsS --max-time 10 -b "$jars/agentgateway" -o /dev/null "http://agentgateway.localhost:$PORT/ui/"; then
  record PASS 5b-sso-agentgateway "signed in to the agentgateway UI as learner"
else
  record FAIL 5b-sso-agentgateway "$(tail -n 2 "$WORK/sso-agentgateway.txt" | tr '\n' ' ' | cut -c1-240)"
fi
if "$HERE/sso-login.sh" "http://argocd.localhost:$PORT/auth/login?return_url=http%3A%2F%2Fargocd.localhost%3A$PORT%2F" learner "$learner_pw" "$jars/argocd" > "$WORK/sso-argocd.txt" 2>&1 &&
   info="$(curl -fsS --max-time 10 -b "$jars/argocd" "http://argocd.localhost:$PORT/api/v1/session/userinfo")" &&
   [[ "$(jq -r .loggedIn <<<"$info")" == true ]] &&
   apps_seen="$(curl -fsS --max-time 10 -b "$jars/argocd" "http://argocd.localhost:$PORT/api/v1/applications" | jq '.items | length')" &&
   (( apps_seen > 0 )); then
  record PASS 5b-sso-argocd "ArgoCD through Dex and Keycloak: $(jq -r .username <<<"$info"), groups $(jq -c .groups <<<"$info"), sees $apps_seen Applications"
else
  record FAIL 5b-sso-argocd "$(tail -n 2 "$WORK/sso-argocd.txt" | tr '\n' ' ' | cut -c1-200) ${info:-}"
fi
if k get namespace gitea >/dev/null 2>&1; then
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://gitea.localhost:$PORT/platform/platform")"
  [[ "$code" == 200 ]] && record PASS 5b-gitea "the Platform repo is readable at gitea.localhost" || record FAIL 5b-gitea "HTTP $code for /platform/platform"
fi
rm -rf "$jars"
# The realm locks an account after repeated wrong passwords (read with the Keycloak admin, never printed).
kc_user="$(k get secret keycloak-initial-admin -n keycloak -o jsonpath='{.data.username}' | base64 -d)"
kc_pass="$(k get secret keycloak-initial-admin -n keycloak -o jsonpath='{.data.password}' | base64 -d)"
kc_token="$(curl -s --max-time 10 -d grant_type=password -d client_id=admin-cli --data-urlencode "username=$kc_user" \
  --data-urlencode "password=$kc_pass" "http://keycloak.localhost:$PORT/realms/master/protocol/openid-connect/token" | jq -r '.access_token // empty')"
realm_json="$(curl -s --max-time 10 -H "authorization: Bearer $kc_token" "http://keycloak.localhost:$PORT/admin/realms/$REALM")"
[[ "$(jq -r .bruteForceProtected <<<"$realm_json" 2>/dev/null)" == true ]] && record PASS 5b-realm-bruteforce "realm $REALM locks accounts after repeated failures" ||
  record FAIL 5b-realm-bruteforce "bruteForceProtected is not true on realm $REALM"
[[ "$(jq -r .registrationAllowed <<<"$realm_json" 2>/dev/null)" != true ]] && record PASS 5b-realm-no-signup "realm $REALM has no self-registration" ||
  record FAIL 5b-realm-no-signup "registrationAllowed is true on realm $REALM"
unset kc_pass kc_token realm_json

# ---------------------------------------------------------------- 5c. traces: OTel Collector and the trace store
step "5c observability"
check 5c-collector "OTel Collector available" k rollout status deployment/otel-opentelemetry-collector -n observability --timeout=180s
if [[ "$obs_provider" == langfuse ]]; then
check 5c-langfuse-web "Langfuse web available" k rollout status deployment/langfuse-web -n langfuse --timeout=600s
check 5c-langfuse-worker "Langfuse worker available" k rollout status deployment/langfuse-worker -n langfuse --timeout=300s
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://langfuse.localhost:$PORT/api/public/health")"
[[ "$code" == 200 ]] && record PASS 5c-langfuse-host "Langfuse answers at langfuse.localhost" || record FAIL 5c-langfuse-host "HTTP $code for /api/public/health"
# Only the learner user may exist: a self-service sign-up must be refused.
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST "http://langfuse.localhost:$PORT/api/auth/signup" -H 'content-type: application/json' \
  -d "{\"name\":\"probe\",\"email\":\"probe-$RANDOM@example.invalid\",\"password\":\"Probe-Passw0rd-$RANDOM!\"}")"
[[ "$code" != 200 ]] && record PASS 5c-langfuse-signup-closed "self sign-up refused (HTTP $code)" || record FAIL 5c-langfuse-signup-closed "a new account was created (HTTP 200)"
# Sign-in through Keycloak: what the button "Keycloak" on Langfuse's login page does (NextAuth: a CSRF token,
# a POST that answers with Keycloak's login URL, then the same form as the other UIs).
lf="http://langfuse.localhost:$PORT"; mkdir -p "$jars"; : > "$jars/langfuse"
csrf="$(curl -fsS --max-time 10 -c "$jars/langfuse" -b "$jars/langfuse" "$lf/api/auth/csrf" 2>/dev/null | jq -r '.csrfToken // empty' 2>/dev/null)"
kc_url="$(curl -sS --max-time 15 -o /dev/null -w '%{redirect_url}' -c "$jars/langfuse" -b "$jars/langfuse" \
  --data-urlencode "csrfToken=$csrf" --data-urlencode "callbackUrl=$lf/" "$lf/api/auth/signin/keycloak" 2>"$WORK/sso-langfuse.txt")"
if [[ "$kc_url" == "$issuer/"* ]] && "$HERE/sso-login.sh" "$kc_url" learner "$learner_pw" "$jars/langfuse" >> "$WORK/sso-langfuse.txt" 2>&1 &&
   who="$(curl -fsS --max-time 10 -b "$jars/langfuse" "$lf/api/auth/session" | jq -er '.user.email')"; then
  record PASS 5c-sso-langfuse "signed in to Langfuse through Keycloak as $who"
else
  record FAIL 5c-sso-langfuse "login URL '${kc_url:0:80}'; $(tail -n 2 "$WORK/sso-langfuse.txt" | tr '\n' ' ' | cut -c1-200)"
fi
rm -rf "$jars"   # session cookies are credentials: not kept as evidence
# The LLM connection to agentgateway, made by the Job langfuse-llm-connection (components/agents).
lf_pk="$(k get secret langfuse-init -n langfuse -o jsonpath='{.data.public-key}' 2>/dev/null | base64 -d)"
lf_sk="$(k get secret langfuse-init -n langfuse -o jsonpath='{.data.secret-key}' 2>/dev/null | base64 -d)"
llm_conn="$(curl -fsS --max-time 10 -u "$lf_pk:$lf_sk" "$lf/api/public/llm-connections" 2>/dev/null |
  jq -r '[.data[] | select(.provider == "agentgateway") | "\(.baseURL) with \(.customModels | length) model(s)"] | first // empty' 2>/dev/null)"
unset lf_pk lf_sk
[[ "$llm_conn" == *agentgateway-proxy* ]] && record PASS 5c-langfuse-llm-connection "Langfuse LLM connection agentgateway: $llm_conn" ||
  record FAIL 5c-langfuse-llm-connection "no LLM connection named agentgateway in Langfuse (Job langfuse-llm-connection in langfuse)"
elif [[ "$obs_provider" == phoenix ]]; then
  rm -rf "$jars"
  check 5c-phoenix "Phoenix available" k rollout status deployment/phoenix -n observability --timeout=600s
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://phoenix.localhost:$PORT/")"
  projects="$(curl -fsS --max-time 10 "http://phoenix.localhost:$PORT/v1/projects" 2>/dev/null | jq -r '[.data[].name] | join(",")' 2>/dev/null)"
  [[ "$code" == 200 && "$projects" == *default* ]] && record PASS 5c-phoenix-host "Phoenix answers at phoenix.localhost (UI HTTP 200, projects: $projects)" ||
    record FAIL 5c-phoenix-host "UI HTTP $code, projects: ${projects:-none}"
  # The default evaluators (components/agents, phoenix-evaluators.yaml): each one attached to the traces project.
  attached="$(curl -fsS --max-time 10 "http://phoenix.localhost:$PORT/v1/projects/kagent/evaluators?limit=1000" 2>/dev/null | jq -r '[.data[].name] | sort | join(",")' 2>/dev/null)"
  missing=""; for e in answer_substance session_turn_integrity tool_call_failed model_call_outcome answers_question follows_instructions harness_answers_question; do [[ ",$attached," == *",$e,"* ]] || missing+="$e "; done
  [[ -z "$missing" ]] && record PASS 5c-phoenix-evaluators "project kagent has the default evaluators ($attached)" ||
    record FAIL 5c-phoenix-evaluators "missing on project kagent: ${missing}(Job phoenix-evaluators in observability; attached: ${attached:-none})"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://langfuse.localhost:$PORT/")"
  [[ "$code" == 404 ]] && record PASS 5c-one-store "no route langfuse.localhost (HTTP 404): Phoenix is the only trace store" || record FAIL 5c-one-store "langfuse.localhost answers HTTP $code"
else
  rm -rf "$jars"
  check 5c-tempo "Tempo available" k rollout status statefulset/tempo -n observability --timeout=600s
  ready="$(curl -s --max-time 10 "http://tempo.localhost:$PORT/ready" | tr -d '[:space:]')"
  [[ "$ready" == ready ]] && record PASS 5c-tempo-host "Tempo answers at tempo.localhost (/ready)" || record FAIL 5c-tempo-host "/ready said '${ready:0:60}'"
fi
# The trace store's own MCP server, behind the gateway: its RemoteMCPServer must list read tools.
if [[ -n "$trace_mcp" ]]; then
  mcp_tools="$(k get remotemcpserver "$trace_mcp" -n kagent -o json 2>/dev/null | jq -r '[.status.discoveredTools[]?.name]' 2>/dev/null)"
  want_tool="$([[ "$trace_mcp" == phoenix ]] && echo getSpans || echo listObservations)"
  [[ "$(jq -r --arg t "$want_tool" 'index($t) != null' <<<"${mcp_tools:-[]}")" == true ]] &&
    record PASS 5c-trace-mcp "RemoteMCPServer $trace_mcp ($(k get remotemcpserver "$trace_mcp" -n kagent -o jsonpath='{.spec.url}')): $(jq length <<<"$mcp_tools") tools, among them $want_tool" ||
    record FAIL 5c-trace-mcp "RemoteMCPServer $trace_mcp has no tool $want_tool ($(jq length <<<"${mcp_tools:-[]}") tools)"
  builder_mcp="$(k get agent agent-builder -n kagent -o json 2>/dev/null | jq -r '[.. | objects | select(has("mcp")) | .mcp.server.name] | unique | join(",")')"
  [[ ",$builder_mcp," == *",$trace_mcp,"* ]] && record PASS 5c-trace-mcp-agent "agent-builder has the tool server $trace_mcp" || record FAIL 5c-trace-mcp-agent "agent-builder's tool servers: $builder_mcp"
else
  record INFO 5c-trace-mcp "observability.provider $obs_provider has no MCP server: agents cannot read traces"
fi
tools_env="$(k get deployment kagent-tools -n kagent -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}={.value}{"\n"}{end}' 2>/dev/null)"
if grep -qx 'OTEL_TRACING_ENABLED=true' <<<"$tools_env" && grep -q '^OTEL_EXPORTER_OTLP_ENDPOINT=.*otel-opentelemetry-collector' <<<"$tools_env"; then
  record PASS 5c-tools-tracing "kagent-tools sends spans to the OTel Collector"
else
  record FAIL 5c-tools-tracing "kagent-tools tracing: $(grep -E '^OTEL_(TRACING_ENABLED|EXPORTER_OTLP_ENDPOINT)=' <<<"$tools_env" | tr '\n' ' ')"
fi
acc="$(k get agentgatewaypolicy tracing -n agentgateway-system -o jsonpath='{.status.ancestors[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null)"
[[ "$acc" == True ]] && record PASS 5c-gateway-tracing "AgentgatewayPolicy tracing Accepted" || record FAIL 5c-gateway-tracing "Accepted=${acc:-absent}"
mem="$(k top node --no-headers 2>/dev/null | awk '{print $4}')"
record INFO 5c-node-memory "node memory with the trace store $obs_provider: ${mem:-metrics-server not ready}"
# spans NAME: how many spans with this name Langfuse stored (its ClickHouse table events_core)
chq() { # one ClickHouse query against Langfuse's store
  local pw; pw="$(k get secret langfuse-ch -n langfuse -o jsonpath='{.data.password}' | base64 -d)"
  k exec -n langfuse langfuse-clickhouse-0-0-0 -- clickhouse-client --password "$pw" -q "$1" 2>/dev/null | tr -d '[:space:]'
}
spans() { chq "SELECT count() FROM default.events_core WHERE name LIKE '$1'"; }

# ---------------------------------------------------------------- 6. a real Agent
step "6 test Agent (up to ${AGENT_READY_TIMEOUT_S}s for the golden snapshot)"
k apply -f "$HERE/e2e-agent.yaml" > "$WORK/agent-apply.txt" 2>&1 || record FAIL 6-agent-apply "$(tail -n 2 "$WORK/agent-apply.txt" | tr '\n' ' ')"
t0=$SECONDS
if k wait --for=condition=Ready agent/e2e-hello -n kagent --timeout="${AGENT_READY_TIMEOUT_S}s" > "$WORK/agent-wait.txt" 2>&1; then
  record PASS 6-agent-ready "Agent e2e-hello Ready in $((SECONDS - t0))s: $(k get agent e2e-hello -n kagent -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}')"
else
  record FAIL 6-agent-ready "$(k get agent e2e-hello -n kagent -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.message}; {end}' 2>&1 | cut -c1-300)"
fi
k get agent e2e-hello -n kagent -o yaml > "$WORK/objects/agent.yaml" 2>&1

cli_version="$("$KAGENT_CLI" version --client 2>/dev/null | jq -r '.kagent_version // empty' 2>/dev/null)"
want_cli="$(lock .charts.kagent.version)"
if [[ "$cli_version" != "$want_cli" ]]; then
  record SKIP 6-session "kagent CLI $want_cli needed, found '${cli_version:-none}' (set KAGENT_CLI)"
  record SKIP 6-chat "no kagent CLI at $want_cli"
else
  port=18083
  kubectl --context "$CTX" port-forward svc/kagent-controller -n kagent "$port:8083" > "$WORK/port-forward.log" 2>&1 & PF_PID=$!   # kubectl directly: see the gateway checkpoint
  # Wait until the forward is really listening; a fixed sleep lost the race once (2026-12-07).
  for _ in $(seq 1 30); do grep -q 'Forwarding from' "$WORK/port-forward.log" 2>/dev/null && break; sleep 1; done
  sleep 2
  kagent_cli() { "$KAGENT_CLI" --api-url "http://localhost:$port" --gateway-url "http://localhost:$port" -n kagent "$@"; }
  sid="$(kagent_cli agent session create --agent e2e-hello --output-format json 2> "$WORK/session.err" | jq -r '.session.id // empty')"
  if [[ -n "$sid" ]]; then
    record PASS 6-session "Session created; a Substrate Actor started from the golden snapshot"
  else
    record FAIL 6-session "$(tail -n 2 "$WORK/session.err" | tr '\n' ' ' | cut -c1-300)"
  fi
  # The chat runs when the cluster holds the provider key (bootstrap.sh writes it from OLLAMA_API_KEY or ENV_FILE).
  provider="$(k get agentgatewaymodel default -n agentgateway-system -o jsonpath='{.metadata.annotations.platform/provider}' 2>/dev/null)"
  record INFO 6-provider "model provider: ${provider:-unknown}, model $(k get modelconfig default-model-config -n kagent -o jsonpath='{.spec.model}' 2>/dev/null)"
  if ! k get secret llm-secret -n agentgateway-system >/dev/null 2>&1; then
    record SKIP 6-chat "no Secret llm-secret (no provider key was given to the bootstrap): the model call was not tested"
  elif [[ -n "$sid" ]]; then
    chat_t0="$(date +%s)"
    reply="$(kagent_cli agent invoke --session "$sid" --task "Reply with exactly this word and nothing else: $CODEWORD" 2>&1)"
    printf '%s\n' "$reply" > "$WORK/chat.txt"
    [[ "$reply" == *"$CODEWORD"* ]] && record PASS 6-chat "reply contains $CODEWORD (model reached through agentgateway)" ||
      record FAIL 6-chat "no codeword in reply: $(printf '%s' "$reply" | tail -n 2 | tr '\n' ' ' | cut -c1-240)"
    # The gateway sends a span per model call to the collector, the collector to the trace store (batches, a few seconds).
    case "$obs_provider" in
      langfuse)
        n=0; for _ in $(seq 1 12); do n="$(spans 'POST /v1/chat/completions%')"; [[ "${n:-0}" -gt 0 ]] && break; sleep 5; done
        [[ "${n:-0}" -gt 0 ]] && record PASS 6-trace "Langfuse holds $n gateway span(s) for /v1/chat/completions" ||
          record FAIL 6-trace "no gateway span in Langfuse 60s after the chat"
        agent_spans="$(spans '%invoke_agent%')"
        record INFO 6-trace-agent "agent runtime spans in Langfuse: ${agent_spans:-0} (kagent runtime telemetry; not asserted)"
        # One chat is one trace: the controller, the agent runtime and the gateway share its trace id.
        svcs="$(chq "SELECT arrayStringConcat(arraySort(groupUniqArray(service_name)), ',') FROM default.events_core WHERE trace_id IN (SELECT trace_id FROM default.events_core WHERE name LIKE 'POST /v1/chat/completions%')")"
        [[ "$svcs" == *agentgateway* && "$svcs" == *kagent-controller* && "$svcs" == *e2e-hello* ]] &&
          record PASS 6-trace-linked "one trace holds spans from $svcs" || record FAIL 6-trace-linked "services in the chat trace: ${svcs:-none}" ;;
      phoenix)
        # Phoenix groups the spans of a kagent Session under the Session id: the Session's trace must hold
        # the agent's span and the gateway's span of the model call.
        # The Session and its trace's spans are asked for by id: the lists return 100 Sessions, oldest first,
        # and the newest 1000 spans, so on a Platform with more than that this chat was not among them.
        px="http://phoenix.localhost:$PORT"; n=0; names=""
        # The project the collector files every span under (observability.phoenix.project, apps/values.yaml).
        px_project="$(k get application platform -n argocd -o json 2>/dev/null | jq -r '[.spec.source.helm.parameters[]? | select(.name == "observability.phoenix.project") | .value][0] // "kagent"')"
        for _ in $(seq 1 12); do
          tid="$(curl -fsS --max-time 10 "$px/v1/sessions/$sid" 2>/dev/null | jq -r '.data.traces[0].trace_id // empty' 2>/dev/null)"
          if [[ -n "$tid" ]]; then
            names="$(curl -fsS --max-time 10 "$px/v1/projects/$px_project/spans?trace_id=$tid&limit=1000" 2>/dev/null | jq -r --arg t "$tid" '[.data[] | select(.context.trace_id == $t) | .name] | unique | join("; ")' 2>/dev/null)"
            n="$(grep -c 'POST /v1/chat/completions' <<<"$names")"
          fi
          [[ "${n:-0}" -gt 0 ]] && break; sleep 5; done
        [[ "${n:-0}" -gt 0 ]] && record PASS 6-trace "Phoenix holds the gateway span for /v1/chat/completions in trace $tid of this Session" ||
          record FAIL 6-trace "no gateway span in Phoenix for Session $sid 60s after the chat (trace '${tid:-none}')"
        [[ "$names" == *invoke_agent* && "$names" == *"POST /v1/chat/completions"* ]] &&
          record PASS 6-trace-linked "one trace holds the agent's and the gateway's spans: ${names:0:200}" || record FAIL 6-trace-linked "spans in the chat trace: ${names:-none}" ;;
      *)
        tq() { curl -fsS --max-time 10 -G "http://tempo.localhost:$PORT/api/search" --data-urlencode 'q={ name = "POST /v1/chat/completions" }' \
          --data-urlencode "start=$(( chat_t0 - 5 ))" --data-urlencode "end=$(( $(date +%s) + 60 ))" --data-urlencode limit=20 2>/dev/null; }
        n=0; for _ in $(seq 1 12); do found="$(tq)"; n="$(jq '.traces | length' <<<"$found" 2>/dev/null)"; [[ "${n:-0}" -gt 0 ]] && break; sleep 5; done
        [[ "${n:-0}" -gt 0 ]] && record PASS 6-trace "Tempo holds $n trace(s) with a gateway span for /v1/chat/completions since this chat started" ||
          record FAIL 6-trace "no trace with a gateway span in Tempo 60s after the chat"
        svcs="$(for t in $(jq -r '.traces[].traceID' <<<"${found:-{\}}" 2>/dev/null); do curl -fsS --max-time 10 "http://tempo.localhost:$PORT/api/traces/$t" 2>/dev/null |
          jq -r '[.batches[].resource.attributes[] | select(.key == "service.name") | .value.stringValue] | unique | join(",")' 2>/dev/null; done | grep e2e-hello | head -n1)"
        [[ "$svcs" == *agentgateway* && "$svcs" == *e2e-hello* ]] &&
          record PASS 6-trace-linked "one trace holds spans from $svcs" || record FAIL 6-trace-linked "no trace in Tempo with spans of both the gateway and e2e-hello" ;;
    esac
  fi
fi

# ---------------------------------------------------------------- 7. evidence and footprint
step "7 evidence"
k get pods -A -o wide > "$WORK/pods.txt" 2>&1
k get workerpools,harnesses,modelconfigs,agents -A -o yaml > "$WORK/objects/kagent-objects.yaml" 2>&1
k get clusters.postgresql.cnpg.io -A -o yaml > "$WORK/objects/cnpg-clusters.yaml" 2>&1
k logs -n kagent deploy/kagent-controller --tail=400 > "$WORK/controller.log" 2>&1
k logs -n ate-system daemonset/atelet -c atelet --tail=400 > "$WORK/atelet.log" 2>&1
k logs -n ate-system deploy/ate-api-server -c ate-api-server --tail=400 > "$WORK/ate-api-server.log" 2>&1
not_ok="$(k get pods -A --no-headers 2>/dev/null | awk '$4 != "Running" && $4 != "Completed"' | wc -l | tr -d ' ')"
[[ "$not_ok" == 0 ]] && record PASS 7-pods "every pod is Running or Completed" || record FAIL 7-pods "$not_ok pod(s) in another state (see pods.txt)"
node="$(kind get nodes --name "$CLUSTER" | head -n1)"
record INFO 7-footprint "node memory $(docker stats --no-stream --format '{{.MemUsage}}' "$node" 2>/dev/null); Docker disk used (all containers) $(docker exec "$node" df -h / | awk 'NR==2 {print $3}')"
record INFO 7-duration "$((SECONDS - start))s from bootstrap to here"

echo; echo "ledger: $LEDGER"; echo "evidence: $WORK"
echo "PASS $(grep -c '^PASS' "$LEDGER")  FAIL $(grep -c '^FAIL' "$LEDGER")  SKIP $(grep -c '^SKIP' "$LEDGER")  WARN $(grep -c '^WARN' "$LEDGER")"
(( fails == 0 ))
