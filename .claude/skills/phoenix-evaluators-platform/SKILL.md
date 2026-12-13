name: phoenix-evaluators-platform
description: Add, change or improve the Phoenix evaluators of the Platform under course/platform (the default code evaluators and LLM judges that the agents Application installs on the traces project, and the Agent evals-agent). Use when adding an evaluator or a judge, changing a judge prompt, a filter or a sampling rate, when scores look wrong or are missing for an agent, when asked whether a judge can be trusted, or when Phoenix has no evaluators after a reinstall.

# Phoenix evaluators in the Platform

Only with `observability.provider` `phoenix` (Phoenix `23.0.0`). How Phoenix itself is installed and how spans reach it: `otel-collector`. The model provider the judges call: `agentgateway-platform` and `templates/phoenix-llm-provider.yaml`.

Status: `observed` on 2026-12-13 on an existing cluster (macOS arm64), not from scratch.

## Where things are

| What | Where |
|---|---|
| The list: name, kind, target, filter, labels, sampling, mapping | `components/agents/values.yaml`, `phoenixEvaluators.evaluators` |
| Code of a code evaluator | `components/agents/files/phoenix-evaluators/<name>.py` (a top-level `evaluate(output=None, input=None, metadata=None)` that returns one of the labels) |
| Prompt of a judge | `<name>.system.md` (the criterion) and `<name>.user.md` (the data, variables in double curly braces; each variable needs an entry in `mapping`); `promptFrom: <other judge>` reuses another judge's two files (unused today) |
| The Job that installs them | `components/agents/templates/phoenix-evaluators.yaml` (ConfigMap and PostSync Job `phoenix-evaluators` in `observability`) |
| The text of a model call on the gateway's span | `components/agentgateway/templates/tracing.yaml` (`gen_ai.input.messages`, `gen_ai.output.messages`) |
| The agent that works on evaluations | `components/agents/templates/evals-agent.yaml` |
| The check | `5c-phoenix-evaluators` in `course/Day1/labs/e2e/test-day1-install.sh` |
| A test set with known labels for the judges | `scripts/judge-test-set.py` in this skill |

The defaults: `answer_substance`, `session_turn_integrity`, `tool_call_failed`, `model_call_outcome` (code); `answers_question`, `follows_instructions`, `harness_answers_question` (judges).

## What the Job does, and what it leaves alone

- Creates an evaluator, its judge prompt and its attachment to the project when they are missing.
- Writes a new code version or prompt version when Git differs, and sets the filter and the mapping of an attached evaluator from Git. **Git wins for these.**
- Never changes `enabled` or the sampling rate of an attached evaluator, deletes nothing, and ignores evaluators that are not in the list. **Phoenix wins for these.**

So: change code, prompts, filters and mappings in Git and run `task push`; switch an evaluator off or change its rate in Phoenix. An evaluator removed from the list stays in Phoenix until someone deletes it there.

## Rules that bite

1. **A change made in Phoenix to a default's code or prompt is undone by the next sync.** This includes a change made by this Job's script run by hand: a sync with the older ConfigMap put the old judge prompt back for about five minutes, and the judge's wrong labels of that window stayed. Push to Git first, then let the Job run.
2. **Judges must map their variables from `metadata.attributes.gen_ai.*`** (`mapping:` in the entry): `gen_ai.input.messages`, `gen_ai.output.messages`, `gen_ai.system_instructions`. Phoenix's own `input` and `output` are empty for the kagent ADK agents and hold only `{"model": ...}` for the agents on the course's ADK Go Harness; a judge on them called 71 of 119 answers "no". The path needs the `metadata.` prefix.
3. **Two span shapes.** The same attribute is a JSON string for the kagent ADK agents and a list (flattened keys in the span, nested in `metadata`) for the ADK Go Harness. Code evaluators must handle both: see `_attr` and `_load` in `answer_substance.py`.
4. **A streamed reply is a list of messages**: fragments, then usually the whole text. A judge that reads one fragment judges `APPRO`; one told to join them read `questionquestion`. The prompts say: judge the whole reply once.
5. **Every final answer of every sub-agent is scored**, not only the answer to the user: a critic's `APPROVE`, a router's one word. `answers_question` has a rule for these and gets the agent's system prompt (`system` in its mapping) to recognise them: without it the judge called every critic's `APPROVE` "no". A new judge needs both, or a narrower filter.
6. **`claude` and `pi-go` send no spans of their own.** Only evaluators on the gateway's span see them: `model_call_outcome` and `harness_answers_question`. `claude` is the only caller of `POST /v1/messages`; `pi-go` is matched by the first words of its system prompt, so changing that prompt drops it from the filter.
7. **Never attach a judge to every `POST /v1/chat/completions` span.** The judges' own calls are such spans: the judge would score its own verdicts, each score costing another call.
8. **A judge costs one model call per span it scores.** The judges on agent spans are at sampling 0.1. Two judges at 1 tripled the model calls of every turn, health pings included.
9. **A name is lower case letters, digits, hyphen, underscore**, and a judge's tool function, output config, prompt and evaluator all carry that one name. The script builds the tool; a prompt version without it scores nothing.
10. **Phoenix's volume is deleted when the trace store changes away from Phoenix.** Evaluators come back through the Job; scores, traces and anything made by hand do not.

## Improving an evaluator

1. **Measure before changing.** Raise the judge's sampling to 1 in Phoenix for a few minutes, produce turns (`task health` pings every agent; `task chat AGENT=<name> TASK=...`), then set it back.
2. **Ask `evals-agent` for an error analysis.** It loads Phoenix's skills through its tools `load_skill` and `load_skill_reference` (`phoenix-error-analysis`, `phoenix-evals`, `phoenix-judge-alignment`, `phoenix-experiments`). A request that worked: "Do a small error analysis of the judge `<name>`: its 20 most recent labels, the `no` labels first; say how many were right, the groups of wrong labels with counts, and one change to the prompt file. Change nothing and do not ask me a question." It reads the spans, writes span notes, and names the file to edit. It cannot change a default for good, by design (rule 1).
3. **Run the test set before and after a prompt change**: replies with a known label (good ones, and the failures live traffic rarely has: off topic, empty, cut off, a wrong verdict, a broken rule) through the prompt files and the judges' model. It needs no sync, so a prompt is tested before it is pushed. Add a case for every wrong label you find.

   ```sh
   C="--context kind-platform"; umask 077
   kubectl $C -n observability get secret phoenix-llm-provider -o jsonpath='{.data.secret-key}' | base64 -d > "$TMPDIR/judge-key"
   kubectl $C -n agentgateway-system port-forward svc/agentgateway-proxy 18099:"$(kubectl $C -n agentgateway-system get svc agentgateway-proxy -o jsonpath='{.spec.ports[0].port}')" &
   .claude/skills/phoenix-evaluators-platform/scripts/judge-test-set.py course/platform/components/agents/files/phoenix-evaluators "$TMPDIR/judge-key" http://localhost:18099/v1/chat/completions
   kill %1; rm "$TMPDIR/judge-key"
   ```

   On 2026-12-13: `answers_question` 14 of 14, `harness_answers_question` 9 of 9, `follows_instructions` 11 to 13 of 13 over three runs. Every miss was a model call that returned no tool call (in Phoenix such a call scores nothing), not a wrong label. The labels are a reviewer's, and the sets are small: a smoke test, not an error rate.
4. **Edit the file, `task push`, wait for the Job**, then measure again on new turns. Old labels are not rewritten.
5. **Trust needs human labels.** Annotate a sample in the Phoenix UI, then ask `evals-agent` to compare them with the judge's labels (`phoenix-judge-alignment`). No human labels existed on 2026-12-13.

Three rounds were run that day. `answers_question`: 71 "no" of 119 labels with Phoenix's own `output`; 7 of 48 after the mapping and a first workflow-step rule; 0 of 45 once it also got the system prompt. `follows_instructions`: 4 wrong "no" of 20 labels read, all from one fragment of a streamed reply; after the rule, 4 "no" of 32, all right (the Writer of `writer-critics` breaks its own length rule).

## Known failures

- **No scores for one agent:** look for its `generate_content` span in Phoenix. None means its Harness sends no spans (rule 6).
- **A judge says "the reply is only a model identifier":** it reads Phoenix's `output`. The mapping is missing (rule 2).
- **`agents` shows `ComparisonError`, sync status `Unknown`:** `evals-agent` has more than 50 tools on one MCP server; the Agent CRD refuses it and nothing of the Application syncs.
- **A project evaluator exists and scores nothing:** `getProjects` with `include_project_evaluator_trace_projects` true lists `project-evaluator-<id>` projects; the judge's own spans there carry the prompt it sent and the error.
- **`5c-phoenix-evaluators` fails:** `kubectl -n observability logs job/phoenix-evaluators`. The Job runs only with a sync of `agents`.

## How to verify

```sh
C="--context kind-platform"
kubectl $C -n observability logs job/phoenix-evaluators
curl -s http://phoenix.localhost:8080/v1/projects/kagent/evaluators | jq -c '.data[] | {name, evaluator_type, sampling_rate, enabled, filter_condition}'
curl -s "http://phoenix.localhost:8080/v1/evaluators?name=answers_question" | jq '.data[0].prompt'
```

Render without a cluster: `helm template t course/platform/components/agents --set toolsImage=x --set phoenixLlmProvider.enabled=true --set 'phoenixLlmProvider.models={m}' --set demoWorkflow.image=x@sha256:0 -s templates/phoenix-evaluators.yaml`. The script in the ConfigMap also runs from a laptop against a test project: `PHOENIX_API=http://phoenix.localhost:8080 CONFIG_DIR=<a folder with the ConfigMap's files> sh apply.sh`; give the entries other names first, and delete what it made.

Not run: an install from scratch, `langfuse` and `tempo` (nothing of this is rendered there), a SESSION or TRACE evaluator, a judge on another model, the Agent's own `skills` field (a git skill crashed the golden build twice, with and without GitHub egress).
