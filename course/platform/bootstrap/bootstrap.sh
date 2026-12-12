#!/usr/bin/env bash
# Production install bootstrap (ADR-0002): the only imperative steps of the Platform.
#   1. kind cluster on the pinned node image, proxy ARP on each node
#   2. ArgoCD at the pinned version
#   3. the provider key as a Secret (from your shell, never from Git)
#   4. the root Application; from here on ArgoCD installs everything, in sync-wave order
#
# Usage:  PLATFORM_REPO_URL=https://github.com/<you>/<platform-repo>.git ./bootstrap/bootstrap.sh
#         ./bootstrap/bootstrap.sh            # no URL: Gitea in the cluster serves this working tree
#         ENV_FILE=/path/to/.env ./bootstrap/bootstrap.sh   # take the provider key from an env file
#         LLM_PROVIDER=gemini ./bootstrap/bootstrap.sh           # choose the provider when several keys are set
# Status: see the Day 1 lab L1.1 README for what a recorded run has proven.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK="$ROOT/platform-lock.json"
CLUSTER="${CLUSTER:-platform}"
CTX="kind-$CLUSTER"
KIND_CONFIG="${KIND_CONFIG:-$ROOT/kind/kind-config.yaml}"
PLATFORM_REPO_URL="${PLATFORM_REPO_URL:-}"
PLATFORM_REPO_REVISION="${PLATFORM_REPO_REVISION:-HEAD}"

for tool in docker kind kubectl jq git curl; do
  command -v "$tool" >/dev/null || { echo "error: $tool not found (versions: see platform-lock.json and lab L1.0)" >&2; exit 1; }
done
lock() { jq -er "$1" "$LOCK"; }
k() { kubectl --context "$CTX" "$@"; }
step() { printf '\n==> %s\n' "$*"; }

# ArgoCD and its configuration as one set of manifests (bootstrap/argocd/kustomization.yaml): the
# upstream manifest, the three ConfigMaps (URL, Dex connector, health checks, plain http, RBAC) and the
# Dex patch. Applied in one go, the pods start once, already configured; a later run restarts the
# server and the controller only when the configuration changed (the checksum annotation).
# install.yaml is downloaded with curl first: kubectl's own URL fetch timed out on the TLS handshake in
# the 2026-12-04 run.
render_argocd() {
  local dir checksum
  dir="$(mktemp -d)"
  cp "$ROOT"/bootstrap/argocd/*.yaml "$dir/"
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 -o "$dir/install.yaml" \
    "https://raw.githubusercontent.com/argoproj/argo-cd/$(lock .argocd.version)/manifests/install.yaml"
  checksum="$(cat "$ROOT"/bootstrap/argocd/argocd-*cm.yaml | cksum | cut -d' ' -f1)"
  sed -i.bak -e "s|ARGOCD_VERSION|$(lock .argocd.version)|" -e "s|CONFIG_CHECKSUM|\"$checksum\"|" \
    "$dir/argocd-dex-server.yaml" "$dir/restart-on-config.yaml"
  rm -f "$dir"/*.bak
  kubectl kustomize "$dir"
  rm -rf "$dir"
}
# ARGOCD_RENDER_ONLY=1: print those manifests and stop; no cluster is needed or touched.
if [[ -n "${ARGOCD_RENDER_ONLY:-}" ]]; then render_argocd; exit 0; fi

step "1/4 kind cluster '$CLUSTER' on $(lock .kind.nodeImage)"
if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  kind create cluster --name "$CLUSTER" --image "${KIND_NODE_IMAGE:-$(lock .kind.nodeImage)}" --config "$KIND_CONFIG" --wait 180s
fi
# gVisor pod-to-pod traffic needs proxy ARP on the node; kind does not set it (book setup-kind.sh:38).
for node in $(kind get nodes --name "$CLUSTER"); do
  # NODE_MEMORY (for example 10g): cap the node container's memory, to try the Platform as on a smaller
  # machine. The kubelet still reports the host's memory, so this limits what the pods can use together,
  # not what the scheduler places. Unset: no cap.
  if [[ -n "${NODE_MEMORY:-}" ]]; then
    docker update --memory "$NODE_MEMORY" --memory-swap "$NODE_MEMORY" "$node" >/dev/null
    echo "    node $node: memory capped at $NODE_MEMORY"
  fi
  docker exec "$node" sysctl -q -w net.ipv4.conf.all.proxy_arp=1
  # kube-proxy needs inotify instances. On WSL the limit can be 128 and kube-proxy then crashes
  # (reported by a learner on WSL, 2026-12-10). Raise it when it is lower than 512; never lower it.
  inotify="$(docker exec "$node" sysctl -n fs.inotify.max_user_instances 2>/dev/null || echo 0)"
  if [[ "$inotify" -lt 512 ]]; then
    docker exec --privileged "$node" sysctl -q -w fs.inotify.max_user_instances=512 ||
      echo "warning: could not raise fs.inotify.max_user_instances on $node (it is $inotify)" >&2
  fi
done

step "2/4 ArgoCD $(lock .argocd.version)"
for _ in $(seq 1 30); do k get --raw=/readyz >/dev/null 2>&1 && break; sleep 2; done
k create namespace argocd --dry-run=client -o yaml | k apply -f - >/dev/null
render_argocd | k apply -n argocd --server-side --force-conflicts -f - >/dev/null
# Gitea starts now too, so its image is pulled while ArgoCD comes up (it is set up further down).
if [[ -z "$PLATFORM_REPO_URL" ]]; then
  sed "s|GITEA_IMAGE|$(lock .images.gitea)|" "$ROOT/bootstrap/gitea.yaml" | k apply -f - >/dev/null
fi
# Only the server and Redis are waited for: the next lines log in to make a token. The repo server, the
# controller and Dex come up on their own; Dex waits for Keycloak, which ArgoCD installs later.
for d in argocd-server argocd-redis; do k rollout status "deployment/$d" -n argocd --timeout=300s >/dev/null; done

# The Argo CD MCP server for agents (behind agentgateway). Two secrets, made once and never in Git:
# an Argo CD API token of the account "agents", and the key agentgateway must show the MCP server.
if ! k get secret argocd-mcp -n argocd >/dev/null 2>&1; then
  argocd_token="$(k get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d |
    k exec -i -n argocd deploy/argocd-server -- sh -c 'read -r pw
      argocd login localhost:8080 --plaintext --username admin --password "$pw" >/dev/null 2>&1 &&
      argocd account generate-token --account agents' | tail -n1 | tr -d '[:space:]')"
  if [[ -n "$argocd_token" ]]; then
    mcp_key="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"   # 48 hex characters
    k create secret generic argocd-mcp -n argocd --from-literal=api-token="$argocd_token" --from-literal=auth-token="$mcp_key" >/dev/null
    k create namespace agentgateway-system --dry-run=client -o yaml | k apply -f - >/dev/null
    k create secret generic argocd-mcp-token -n agentgateway-system --from-literal=Authorization="$mcp_key" \
      --dry-run=client -o yaml | k apply -f - >/dev/null
    unset mcp_key
  else
    echo "    no Argo CD token for agents (the admin password was changed?): the Argo CD MCP server will not start"
  fi
  unset argocd_token
fi

if [[ -z "$PLATFORM_REPO_URL" ]]; then
  step "    no PLATFORM_REPO_URL: Gitea in the cluster serves this working tree"
  k rollout status deployment/gitea -n gitea --timeout=300s >/dev/null
  # The admin account is created once; its password stays in a Secret in the cluster, never in Git.
  if ! k get secret gitea-admin -n gitea >/dev/null 2>&1; then
    k create secret generic gitea-admin -n gitea --from-literal=username=platform \
      --from-literal=password="$(LC_ALL=C tr -dc 'a-f0-9' </dev/urandom | head -c 32)" >/dev/null
  fi
  gitea_pass="$(k get secret gitea-admin -n gitea -o jsonpath='{.data.password}' | base64 -d)"
  if ! k exec -n gitea deploy/gitea -- gitea admin user list | grep -qw platform; then
    k exec -n gitea deploy/gitea -- gitea admin user create --admin --username platform \
      --password "$gitea_pass" --email platform@localhost --must-change-password=false >/dev/null
  fi
  CLUSTER="$CLUSTER" "$ROOT/bootstrap/push-to-gitea.sh"
  # A Gitea token for agents (the Gitea MCP server behind agentgateway): repository access only. It is
  # made once and lives only in the Secret agentgateway-system/gitea-mcp-token; the gateway adds it.
  k create namespace agentgateway-system --dry-run=client -o yaml | k apply -f - >/dev/null
  if ! k get secret gitea-mcp-token -n agentgateway-system >/dev/null 2>&1; then
    k create secret generic gitea-mcp-token -n agentgateway-system --from-literal=Authorization="$(
      k exec -n gitea deploy/gitea -- gitea admin user generate-access-token --username platform \
        --token-name "agents-$(date +%s)" --scopes write:repository,read:user --raw | tail -n1 | tr -d '[:space:]')" >/dev/null
  fi
  PLATFORM_REPO_URL="http://gitea.gitea.svc.cluster.local:3000/platform/platform.git"
  PLATFORM_REPO_REVISION=main
  LOCAL_GITEA=true
fi

step "3/4 model provider and key"
# One provider for every agent. The key comes from your shell, or from an env file (KEY=value lines):
#   ENV_FILE=$HOME/Agentgateway/.env ./bootstrap/bootstrap.sh      default: .env in this folder, if it exists
# LLM_PROVIDER picks the provider; without it the first provider whose key is found is used, in this order.
# LLM_MODEL overrides the provider's default model (apps/values.yaml, model.providers).
providers="ollama:OLLAMA_API_KEY openai:OPENAI_API_KEY anthropic:ANTHROPIC_API_KEY gemini:GEMINI_API_KEY openrouter:OPENROUTER_API_KEY"
ENV_FILE="${ENV_FILE:-$ROOT/.env}"
from_env_file() { # VAR: the last VAR=value line of ENV_FILE, quotes removed
  [[ -r "$ENV_FILE" ]] || return 0
  sed -n "s/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}$1=//p" "$ENV_FILE" | tail -n1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"
}
key_for() { # VAR: the value from the shell, else from ENV_FILE
  local v="${!1:-}"
  [[ -n "$v" ]] || v="$(from_env_file "$1")"
  printf '%s' "$v"
}
LLM_MODEL="$(key_for LLM_MODEL)"
LLM_KEY=""
for pair in $providers; do
  name="${pair%%:*}"; var="${pair#*:}"
  [[ -n "${LLM_PROVIDER:-}" && "$LLM_PROVIDER" != "$name" ]] && continue
  LLM_KEY="$(key_for "$var")"
  if [[ -n "$LLM_KEY" ]]; then LLM_PROVIDER="$name"; LLM_KEY_VAR="$var"; break; fi
done
if [[ -n "${LLM_PROVIDER:-}" && -z "$LLM_KEY" ]]; then
  case " $providers " in *" $LLM_PROVIDER:"*) ;; *) { echo "LLM_PROVIDER=$LLM_PROVIDER: use one of ollama, openai, anthropic, gemini, openrouter" >&2; exit 1; } ;; esac
fi
k create namespace agentgateway-system --dry-run=client -o yaml | k apply -f - >/dev/null
if [[ -n "$LLM_KEY" ]]; then
  k create secret generic llm-secret -n agentgateway-system \
    --from-literal=Authorization="$LLM_KEY" --dry-run=client -o yaml | k apply -f - >/dev/null
  echo "provider $LLM_PROVIDER: Secret agentgateway-system/llm-secret written from $LLM_KEY_VAR${LLM_MODEL:+, model $LLM_MODEL}"
else
  LLM_PROVIDER="${LLM_PROVIDER:-ollama}"
  echo "no provider key found (shell or $ENV_FILE): the Platform installs, but no agent can reach a model"
  echo "until you run this again with one of: OLLAMA_API_KEY, OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY"
fi
unset LLM_KEY

# More than one key: every other provider with a key becomes an extra provider with its own Secret
# (llm-secret-<provider>), gateway route (/<provider>/v1) and ModelConfig (<provider>-model-config).
# LLM_EXTRA_PROVIDERS narrows it: a list like "gemini,openai", or "none". LLM_MODEL_<PROVIDER>
# (for example LLM_MODEL_GEMINI) overrides that provider's default model. The default provider stays as chosen above.
EXTRA_WANTED="$(key_for LLM_EXTRA_PROVIDERS)"; EXTRA_PARAMS=""; EXTRA_NAMES=""
if [[ -n "${LLM_KEY_VAR:-}" && "$EXTRA_WANTED" != none ]]; then
  for pair in $providers; do
    name="${pair%%:*}"; var="${pair#*:}"
    [[ "$name" == "$LLM_PROVIDER" ]] && continue
    [[ -z "$EXTRA_WANTED" || ",$EXTRA_WANTED," == *",$name,"* ]] || continue
    extra_key="$(key_for "$var")"
    if [[ -z "$extra_key" ]]; then
      [[ -z "$EXTRA_WANTED" ]] || echo "LLM_EXTRA_PROVIDERS names $name, but $var has no value: skipped" >&2
      continue
    fi
    k create secret generic "llm-secret-$name" -n agentgateway-system \
      --from-literal=Authorization="$extra_key" --dry-run=client -o yaml | k apply -f - >/dev/null
    extra_model="$(key_for "LLM_MODEL_$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')")"
    EXTRA_PARAMS+="        - { name: model.extra.$name.enabled, value: \"true\" }"$'\n'
    [[ -z "$extra_model" ]] || EXTRA_PARAMS+="        - { name: model.extra.$name.name, value: \"$extra_model\" }"$'\n'
    EXTRA_NAMES+="$name "
    echo "extra provider $name: Secret agentgateway-system/llm-secret-$name written from $var, ModelConfig $name-model-config${extra_model:+, model $extra_model}"
  done
  unset extra_key
fi

# Optional: the Tailscale Add-on (ADR-0003). Both variables set (shell or ENV_FILE) turn it on; the OAuth
# client goes to the Secret the operator chart mounts, never to Git. Without them the Add-on stays off.
TS_ID="$(key_for TS_OAUTH_CLIENT_ID)"; TS_SECRET="$(key_for TS_OAUTH_CLIENT_SECRET)"
TAILSCALE_ENABLED=false
if [[ -n "$TS_ID" && -n "$TS_SECRET" ]]; then
  TAILSCALE_ENABLED=true
  k create namespace tailscale --dry-run=client -o yaml | k apply -f - >/dev/null
  k create secret generic operator-oauth -n tailscale \
    --from-literal=client_id="$TS_ID" --from-literal=client_secret="$TS_SECRET" --dry-run=client -o yaml | k apply -f - >/dev/null
  echo "Tailscale Add-on: on, Secret tailscale/operator-oauth written"
elif [[ -n "$TS_ID$TS_SECRET" ]]; then
  echo "Tailscale Add-on: off, it needs both TS_OAUTH_CLIENT_ID and TS_OAUTH_CLIENT_SECRET" >&2
fi
unset TS_ID TS_SECRET

# Optional: how many Substrate workers the pool kagent-default has (WORKERS, shell or ENV_FILE; default 1).
# One worker runs one actor at a time. An idle worker is small (about 15 Mi observed); an agent's own
# memory comes on top while it runs.
WORKERS="$(key_for WORKERS)"; WORKERS="${WORKERS:-1}"
[[ "$WORKERS" =~ ^[1-9][0-9]*$ ]] || { echo "WORKERS=$WORKERS: use a whole number, 1 or more" >&2; exit 1; }
[[ "$WORKERS" == 1 ]] || echo "workers: $WORKERS in the pool kagent-default"
# Optional: the pi-go Harness (HARNESS_PI_GO=true, shell or ENV_FILE; default off).
HARNESS_PI_GO="$(key_for HARNESS_PI_GO)"; [[ "$HARNESS_PI_GO" == true ]] || HARNESS_PI_GO=false
# Its model, for every Agent on that Harness (PI_GO_MODEL; empty = the default provider's model).
PI_GO_MODEL="$(key_for PI_GO_MODEL)"

# The trace store (OBSERVABILITY_PROVIDER, shell or ENV_FILE): phoenix (the default), tempo or langfuse.
# The OTel Collector sends every trace to it. Phoenix and Tempo need no key.
OBSERVABILITY_PROVIDER="$(key_for OBSERVABILITY_PROVIDER)"; OBSERVABILITY_PROVIDER="${OBSERVABILITY_PROVIDER:-phoenix}"
case "$OBSERVABILITY_PROVIDER" in
  phoenix|tempo|langfuse) echo "observability provider: $OBSERVABILITY_PROVIDER" ;;
  *) echo "OBSERVABILITY_PROVIDER=$OBSERVABILITY_PROVIDER: use one of phoenix, tempo, langfuse" >&2; exit 1 ;;
esac

# Optional: the Claude Harness. It only runs on an Anthropic model, so it gets its own key and route:
# with ANTHROPIC_API_KEY (shell or ENV_FILE) the key goes to the Secret agentgateway-system/claude-secret
# and the Platform adds the route /v1/messages, the ModelConfig claude-model-config and the Agent "claude".
# This is independent of the provider chosen above. CLAUDE_MODEL overrides the model.
CLAUDE_KEY="$(key_for ANTHROPIC_API_KEY)"; CLAUDE_MODEL="$(key_for CLAUDE_MODEL)"
HARNESS_CLAUDE=false
if [[ -n "$CLAUDE_KEY" ]]; then
  HARNESS_CLAUDE=true
  k create secret generic claude-secret -n agentgateway-system \
    --from-literal=Authorization="$CLAUDE_KEY" --dry-run=client -o yaml | k apply -f - >/dev/null
  echo "Claude Harness: on, Secret agentgateway-system/claude-secret written from ANTHROPIC_API_KEY${CLAUDE_MODEL:+, model $CLAUDE_MODEL}"
fi
unset CLAUDE_KEY

# Optional: GitHub's MCP server for agents. With GITHUB_TOKEN (shell or ENV_FILE) the token goes to the
# Secret agentgateway-system/github-mcp-token, and the Platform adds the route /mcp/github on agentgateway
# and the RemoteMCPServer "github", and gives it to its own agents. The gateway adds the token; an agent
# only has a virtual key.
GITHUB_MCP_TOKEN="$(key_for GITHUB_TOKEN)"
GITHUB_MCP=false
if [[ -n "$GITHUB_MCP_TOKEN" ]]; then
  GITHUB_MCP=true
  k create secret generic github-mcp-token -n agentgateway-system \
    --from-literal=Authorization="$GITHUB_MCP_TOKEN" --dry-run=client -o yaml | k apply -f - >/dev/null
  echo "GitHub MCP: on, Secret agentgateway-system/github-mcp-token written from GITHUB_TOKEN"
fi
unset GITHUB_MCP_TOKEN

step "4/4 root Application -> $PLATFORM_REPO_URL ($PLATFORM_REPO_REVISION)"
k apply -f - <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: platform
  namespace: argocd
spec:
  project: default
  destination: { server: https://kubernetes.default.svc, namespace: argocd }
  source:
    repoURL: $PLATFORM_REPO_URL
    targetRevision: $PLATFORM_REPO_REVISION
    path: apps
    helm:
      valueFiles: ["../platform-lock.json"]
      parameters:
        - { name: repoURL, value: "$PLATFORM_REPO_URL" }
        - { name: targetRevision, value: "$PLATFORM_REPO_REVISION" }
        - { name: localGitea, value: "${LOCAL_GITEA:-false}" }
        - { name: model.provider, value: "$LLM_PROVIDER" }
        - { name: model.name, value: "${LLM_MODEL:-}" }
        - { name: tailscale.enabled, value: "$TAILSCALE_ENABLED" }
        - { name: workerPool.replicas, value: "$WORKERS" }
        - { name: harnesses.piGo.enabled, value: "$HARNESS_PI_GO" }
        - { name: harnesses.claude.enabled, value: "$HARNESS_CLAUDE" }
        - { name: githubMcp.enabled, value: "$GITHUB_MCP" }
        - { name: observability.provider, value: "$OBSERVABILITY_PROVIDER" }
${PI_GO_MODEL:+        - { name: harnesses.piGo.model, value: "$PI_GO_MODEL" \}}
${CLAUDE_MODEL:+        - { name: harnesses.claude.model, value: "$CLAUDE_MODEL" \}}
$EXTRA_PARAMS
  syncPolicy:
    automated: { prune: true, selfHeal: true }
    retry: { limit: 10, backoff: { duration: 10s, factor: 2, maxDuration: 2m } }
YAML

port="$(lock .access.hostPort)"
learner_cmd="kubectl --context $CTX get secret platform-realm-secrets -n keycloak -o jsonpath='{.data.LEARNER_PASSWORD}' | base64 -d"
cat <<MSG

ArgoCD now installs the Platform. Watch it:
  kubectl --context $CTX get applications -n argocd -w

When every Application is Synced and Healthy, open (user "learner", the same login everywhere):
  http://argocd.localhost:$port         ArgoCD        "Log in via Keycloak"
  http://kagent.localhost:$port         kagent UI
  http://agentgateway.localhost:$port   agentgateway UI
  http://keycloak.localhost:$port       Keycloak      (admin console: Secret keycloak/keycloak-initial-admin)
The learner's password:
  $learner_cmd
ArgoCD's own admin still works:
  kubectl --context $CTX get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d
MSG
if [[ "$TAILSCALE_ENABLED" == true ]]; then cat <<MSG
Tailscale Add-on: the tailnet addresses appear here once the operator has joined your tailnet:
  kubectl --context $CTX get ingress -A
MSG
fi
case "$OBSERVABILITY_PROVIDER" in
  phoenix)  echo "Traces: http://phoenix.localhost:$port   Phoenix (no sign-in)" ;;
  tempo)    echo "Traces: http://tempo.localhost:$port/api/search   Tempo's query API (no UI)" ;;
  langfuse) echo "Traces: http://langfuse.localhost:$port   Langfuse (the button Keycloak, or learner@platform.localhost)" ;;
esac
if [[ "${LOCAL_GITEA:-}" == true ]]; then cat <<MSG
Gitea (the Platform repo ArgoCD reads): http://gitea.localhost:$port, user "platform"
  kubectl --context $CTX get secret gitea-admin -n gitea -o jsonpath='{.data.password}' | base64 -d
After you change a file:  CLUSTER=$CLUSTER ./bootstrap/push-to-gitea.sh
MSG
fi
