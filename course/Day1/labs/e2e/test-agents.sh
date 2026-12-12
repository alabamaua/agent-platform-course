#!/usr/bin/env bash
# Agents, end to end: every Agent in the namespace kagent gets one real turn (a new Session, one message,
# the model and the tools behind agentgateway) and must answer what is expected of it.
#
# One run writes one ledger (STATUS<TAB>CHECKPOINT<TAB>DETAIL) and every reply under $WORK.
# Exit code 0 only when no Agent FAILed.
#
#   ./test-agents.sh                          # cluster "platform", every Agent
#   CLUSTER=platform-e2e ./test-agents.sh
#   AGENTS="k8s-agent llm-router" ./test-agents.sh     # only these
#   KAGENT_CLI=/path/to/kagent TURN_TIMEOUT_S=600 ./test-agents.sh
#
# What an Agent is asked depends on what it is (expectation() below): a plain agent must repeat a codeword,
# an agent with tools must use them (the answer holds something only the tool knows), a workflow agent
# (Harness "workflow") must produce a reply. An Agent you add yourself gets the codeword turn.
# It costs model calls: one turn per Agent, several model calls for agents with tools.
set -uo pipefail
CLUSTER="${CLUSTER:-platform}"
CTX="kind-$CLUSTER"
NS=kagent
KAGENT_CLI="${KAGENT_CLI:-kagent}"
TURN_TIMEOUT_S="${TURN_TIMEOUT_S:-300}"
WORK="${WORK:-${TMPDIR:-/tmp}/agents-e2e-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$WORK"
LEDGER="$WORK/results.txt"; : > "$LEDGER"
fails=0

record() { # status checkpoint detail
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$LEDGER"
  printf '  %-5s %-22s %s\n' "$1" "$2" "$3"
  [[ "$1" == FAIL ]] && fails=$((fails + 1))
  return 0
}
cleanup() { [[ -n "${PF_PID:-}" ]] && kill "$PF_PID" 2>/dev/null; return 0; }
trap cleanup EXIT

for tool in kubectl jq; do command -v "$tool" >/dev/null || { record FAIL 0-tools "missing: $tool"; exit 1; }; done
command -v "$KAGENT_CLI" >/dev/null || { record FAIL 0-tools "no kagent CLI ($KAGENT_CLI); run bootstrap/install-kagent-cli.sh or set KAGENT_CLI"; exit 1; }
echo "date: $(date '+%Y-%m-%d %H:%M:%S %Z'); cluster: $CLUSTER; kagent CLI: $("$KAGENT_CLI" version --client 2>/dev/null | head -n1)" | tee "$WORK/preflight.txt"

# One port-forward to the controller for the whole run. kubectl directly, not through a function, so the kill reaches it.
kubectl --context "$CTX" -n "$NS" port-forward svc/kagent-controller :8083 > "$WORK/port-forward.log" 2>&1 & PF_PID=$!
port=""
for _ in $(seq 1 60); do
  port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$WORK/port-forward.log" | head -n1)"
  [[ -n "$port" ]] && break
  kill -0 "$PF_PID" 2>/dev/null || break
  sleep 0.5
done
[[ -n "$port" ]] || { record FAIL 0-controller "no port-forward to kagent-controller in $CTX: $(tail -n1 "$WORK/port-forward.log")"; exit 1; }
url="http://127.0.0.1:$port"
kagent() { "$KAGENT_CLI" --api-url "$url" --gateway-url "$url" -n "$NS" --timeout "${TURN_TIMEOUT_S}s" "$@"; }

# expectation NAME HARNESS: sets PROMPT, EXPECT (an extended regex the reply must match, case-insensitive) and WHAT.
expectation() {
  local name="$1" harness="$2" word
  word="PONG-$(printf '%s' "$name" | tr '[:lower:]-' '[:upper:]_')"
  PROMPT="Reply with exactly this and nothing else: $word"; EXPECT="$word"; WHAT="repeats the codeword"
  if [[ "$harness" == workflow ]]; then
    PROMPT="Is Kubernetes a container orchestrator?"; EXPECT='[[:alnum:]]'; WHAT="the workflow produces a reply"
    return
  fi
  case "$name" in
    k8s-agent)
      PROMPT="How many nodes does this cluster have, and what is the name of the first one? Use your tools."
      EXPECT='control-plane'; WHAT="names the node (it used k8s_get_resources)" ;;
    agent-builder)
      PROMPT="Do not create or change anything. Which Harnesses exist in the namespace kagent? List the names only."
      EXPECT='kagent-default'; WHAT="lists the Harnesses (it read the cluster)" ;;
    monitor-*)
      PROMPT="What is the tag of the latest release of the project you monitor? Answer with the tag and its date."
      EXPECT='[0-9]+\.[0-9]+(\.[0-9]+)?'; WHAT="reports a release tag (it called GitHub through the gateway)" ;;
  esac
}

agents_json="$(kubectl --context "$CTX" get agents -n "$NS" -o json 2>"$WORK/agents.err")" || { record FAIL 0-agents "cannot list Agents: $(tail -n1 "$WORK/agents.err")"; exit 1; }
names="${AGENTS:-$(jq -r '.items[].metadata.name' <<<"$agents_json" | sort | tr '\n' ' ')}"
[[ -n "${names// /}" ]] || { record FAIL 0-agents "no Agents in $NS"; exit 1; }
echo "agents: $names"

for name in $names; do
  agent="$(jq -c --arg n "$name" '.items[] | select(.metadata.name == $n)' <<<"$agents_json")"
  if [[ -z "$agent" ]]; then record FAIL "$name" "no such Agent in $NS"; continue; fi
  ready="$(jq -r '[.status.conditions[]? | select(.type == "Ready") | "\(.status) \(.message)"] | first // "absent"' <<<"$agent")"
  if [[ "$ready" != True* ]]; then record FAIL "$name" "not Ready: ${ready#* }"; continue; fi
  harness="$(jq -r '.spec.harnessRef.name // ""' <<<"$agent")"
  expectation "$name" "$harness"
  out="$WORK/$name.txt"; start=$SECONDS
  sid="$(kagent agent session create --agent "$name" -o json 2>"$out.err" | jq -r '.session.id // empty' 2>/dev/null)"
  if [[ -z "$sid" ]]; then record FAIL "$name" "no Session: $(tail -n1 "$out.err" | cut -c1-200)"; continue; fi
  kagent agent invoke --session "$sid" --task "$PROMPT" --stream > "$out" 2>"$out.err"; rc=$?
  kagent agent session delete "$sid" >/dev/null 2>&1
  reply="$(tr '\n' ' ' < "$out" | sed 's/  */ /g')"
  took=$((SECONDS - start))
  if (( rc != 0 )) || grep -q 'TASK_STATE_FAILED' "$out" "$out.err" 2>/dev/null; then
    record FAIL "$name" "turn failed after ${took}s: $(cat "$out.err" "$out" | tail -n 2 | tr '\n' ' ' | cut -c1-220)"
  elif grep -Eiq -- "$EXPECT" <<<"$reply"; then
    record PASS "$name" "$WHAT, ${took}s, Harness $harness: ${reply:0:90}"
  else
    record FAIL "$name" "the reply does not match /$EXPECT/ ($WHAT) after ${took}s: ${reply:0:200}"
  fi
done

echo
echo "evidence: $WORK"
echo "PASS $(grep -c '^PASS' "$LEDGER")  FAIL $fails  of $(wc -w <<<"$names" | tr -d ' ') Agents"
exit $(( fails > 0 ))
