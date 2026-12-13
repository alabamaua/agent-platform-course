# Day 3 — Governed traffic, enterprise security and extensions

**Crash Course: Enterprise Agent Platform on Kubernetes and Agent Substrate** (FWDays Academy). Mentor: Дмитро Рашко, Platform Architect.
Ukrainian twin: [Lecture.uk.md](Lecture.uk.md). Deck: [slides.html](slides.html). Labs: [labs/README.md](labs/README.md).

to the accepted ADRs in `docs/adr/` and the accepted Extensions block. Section 4d and L3.7 are new. Nothing here was run on a cluster. Times: Europe/Prague. Evidence labels: `documented`, `observed` (read in source), `inferred`.

## Update 2026-12-04 — what the first recorded run changes for Day 3

- **"Day 3 installs nothing" is not true yet.** The Platform repo ([`course/platform/`](../platform/README.md)) installs agentgateway but **not Keycloak**. L3.3 and every SSO step have nothing to configure until Keycloak is added to the Platform repo.
- **The gateway objects exist and are accepted**: Gateway `agentgateway-proxy` (Programmed), `AgentgatewayBackend` `openai` with `policies.auth.secretRef` (Accepted), HTTPRoute `openai` for `/v1/chat/completions` and `/v1/responses`, all in `agentgateway-system`. No request was sent through them: no provider key was set in the run.
- **A real default-deny to teach from.** The `substrate` chart puts ten NetworkPolicies on `ate-system`, with `default-deny-ingress` first. The run hit it: a CloudNativePG database in that namespace was unreachable, `ate-api-server` hung with no log line and failed its startup probe, until a NetworkPolicy for the database was added. It is a short, true story for the egress and policy block.
- **The Agent condition `EgressPoliciesApplied`** exists and read "All requested egress grants are admitted" on a test Agent whose only origin is the gateway Service.
- **Not in the Platform repo yet:** the ADR-0013 rules (no wildcard `EgressPolicy`, the NetworkPolicy for `169.254.169.254/32`), and any `RemoteMCPServer`.

## Stack

The pin is kagent `v1.0.1`, fork `kagent-dev/substrate v1.0.1`, agentgateway `v1.8.1`, kind `v0.33.0` with node `v1.37.0`. `AGENTS.md` still names alpha14 and `PROPOSAL-2026-11-27-ga-pin.md` does not exist yet; the ADR says that proposal must carry the evidence and fix `AGENTS.md`. Source of the version facts: GA-STACK-FACTS-2026-11-15.

**Day 3 installs nothing.** Everything below, Keycloak and agentgateway included, has been running since Day 1 from your Platform repo through ArgoCD. Day 3 configures it.

| Component | Version | Evidence |
|---|---|---|
| kagent | `v1.0.1` | tag read |
| Substrate fork | `kagent-dev/substrate v1.0.1` (kagent `v1.0.1`'s `go.mod` still replaces it with `v1.0.0`; the pairing with fork `v1.0.1` is observed in one run, 2026-12-07) | `observed` |
| agentgateway | `v1.8.1` | `documented`; the examples and behaviour notes below were read at `v1.7.0` |
| Keycloak | `26.8.2`, through the Keycloak Operator; image digest read from quay.io API 2026-11-15 | `documented` + `observed` |
| MCP Go SDK | `go-sdk v1.8.0` (linked by kagent; tag verified by `git ls-remote`) | `observed` |
| A2A Go SDK | `a2a-go/v2 v2.7.0` (linked by kagent) | `observed` |
| ADK Go | kagent v1.0.1 links `adk/v2 v2.6.0` (the facts note said `v2.5.0`; corrected); latest tag `v2.7.1` | — |
| Go | `1.27.3` (kagent `go.mod`) | `observed` |
| kind / node | kind `v0.33.0`, `kindest/node:v1.37.0`. Run with kagent `v1.0.1`: fork `v1.0.0` from scratch (2026-12-04, 2026-12-06), fork `v1.0.1` on an upgraded cluster (2026-12-07); fallback kind `v0.31.0` + node `v1.35.0` was not needed | `documented` (ADR); `observed` for the Platform install only, not for Day 3 labs <!-- pin:evidence --> |

CRDs are all `api.kagent.dev/v1alpha3`: a GA release with an alpha API version, so field names may still change.

## Outcomes

After Day 3 a learner can:

1. Draw the traffic path client → gateway → agent → MCP and name the credential on every arrow.
2. Route model traffic across providers through agentgateway and explain alias, priority group, health eviction.
3. Authorize each MCP tool call by JWT claim with CEL `mcpAuthorization.rules`, and say what is enforced at the agent, the gateway and the server.
4. Change a role in the already-running Keycloak realm through Git (keycloak-config-cli via ArgoCD), see the tool list change, read the kagent UI SSO setup and state the `trusted-proxy` trust boundary.
5. Name who can call the Substrate control plane and the kagent controller, and why clients must not.
6. Show kagent used as an MCP server by other clients (`list_agents`, `invoke_agent`). The other extension points (`RemoteMCPServer` for your own server, `SandboxTemplate`, `byo` harness) are in the bonus pack.
7. Restrict network access with `EgressPolicy`, state the Platform's two egress rules (no `*`; block `169.254.169.254/32`), why the fork needs them, and read the two "known gaps" probes (egress loopback, resume timeout).
8. Call an agent from a client over A2A through the gateway with the client's own token.
9. Explain credential brokering: the egress gateway injects a Secret and then an Actor JWT, the 401 → 201 → 403 sequence, and why the policy follows the Actor across Suspend and resume; and tell human identity (Keycloak JWT) from workload identity (Actor JWT).
10. Describe the tenancy model: one namespace per team, `allowedNamespaces` for shared models and MCP servers, kagent's owned-resource RBAC.
11. Run yesterday's ADK workflow under today's controls: a tool node through the gateway, a denied call that routes to a failure node, a `BeforeToolCallback` as a second guard, and a human approval node before a destructive tool (section 4d, L3.7).

## Timing (180 min live; labs are homework)

Retimed 2026-12-07 to fit an ADK section into the same 180 minutes. MCP gives 5 minutes and identity 5 minutes to make room. What each shrunk section cut is kept under its "Reading, not shown live" heading. Keycloak, credential brokering (4b / L3.6), egress and A2A keep their slots.

| Min | Section | Type |
|---|---|---|
| 0–5 | 1. Why governed traffic; the traffic path | lecture |
| 5–20 | 2. Models: aliases, multi-provider routing, failover | lecture + demo D1 (demo-only; L3.1 is homework) |
| 20–40 | 3. MCP: tools, allowlist, per-tool authorization (was 25 min) | lecture + demo D2 |
| 40–50 | break | — |
| 50–75 | 4. Identity: Keycloak (configured, not installed), UI SSO, who may call what; 4b. workload identity and credential brokering (was 30 min) | lecture + demos D3, D6 |
| 75–85 | 4c. Tenancy: one namespace per team | short lecture + one checkpoint |
| 85–110 | 4d. ADK Workflows on the governed Platform (new, 25 min, L3.7) | lecture + demo D8 |
| 110–120 | break | — |
| 120–130 | 5. Extensions: kagent as an MCP server (`list_agents`, `invoke_agent`) (was 30 min) | short lecture + demo D7 |
| 130–150 | 5b. Egress: EgressPolicy, Platform rules, known gaps | lecture + demo D4 + two probes |
| 150–165 | 6. Clients over A2A through the gateway | lecture + demo D5 |
| 165–180 | Checkpoint, caveats, homework, Q&A (was 10 min) | wrap-up |

Total: 160 min of content plus 20 min of breaks. If a section runs over, cut in this order: D1 to a config walk-through; D6 to the six-step table (it is the likely path anyway, the adapter is not built); D3 to decoding the two tokens. Headroom and Cross-App Access stay as one slide each. L3.6 stays in its slot as a demo (D6), hands-on only as homework. A2A stays in Day 3 (the 11-04 proposal's move to Day 4 was not accepted).

## 1. Why governed traffic

An agent is a loop that calls models and tools with credentials. Without a control point, every agent holds provider keys, every tool trusts whoever connects, and nobody can answer "who called what". Day 3 puts **two gateways** on the path and keeps them distinct:

- **Substrate's egress gateway** (installed with Substrate): enforces the per-Actor allowlist (`EgressPolicy`) and **injects credentials** by destination. The runtime holds only an inert placeholder.
- **agentgateway** (the course's gateway, `agentgateway-system`): terminates client auth, routes models, validates JWTs and authorizes each MCP tool call.

```mermaid
flowchart LR
    C["Client<br/>web UI / CLI / mobile"] -->|"HTTPS, client token"| P["oauth2-proxy<br/>or agentgateway"]
    P -->|"A2A JSON-RPC /agents/ns/name"| K["kagent controller<br/>A2A gateway :8083"]
    K -->|"private, actor identity"| A["Actor<br/>agent runtime in sandbox"]
    A -->|"placeholder header"| E["Substrate egress gateway<br/>allowlist + credential injection"]
    E -->|"HTTP, model alias"| G["agentgateway<br/>LLM + MCP"]
    G -->|"provider key"| M["Model providers<br/>OpenAI / Anthropic"]
    G -->|"MCP Streamable HTTP, per-tool CEL"| S["Go MCP server<br/>/mcp, server token"]
```

Teaching point: the arrow labels are the course. A client never gets a control-plane credential; an agent never gets a provider key or a tool token.

## 2. Models: aliases, routing, failover (L3.1)

- **Alias.** Standalone `llm.models[]`: `name: smart` maps to a provider and model; `anthropic/*` with a CEL `stripPrefix` maps a family. kagent's `ModelConfig` names `smart` and a `baseUrl`; changing provider is a gateway edit.
- **Failover.** `AgentgatewayBackend.spec.ai.groups[]` are priority groups; `AgentgatewayPolicy.spec.backend.health` with `unhealthyCondition` and `eviction{duration, consecutiveFailures, restoreHealth}` removes a failing provider. Without `eviction` a failure only lowers a health score. The standalone route form has the same fields under `ai.groups[].providers[].policies.health`.
- **Keys** live in gateway Secrets (`auth.secretRef`, key `Authorization`) or env vars, not in kagent.
- **Which provider.** The Platform supports five model providers (Ollama Cloud, OpenAI, Anthropic, Gemini, OpenRouter), one chosen at bootstrap (`course/platform/README.md`, "The model" section). The alias and the failover below are how a team changes or adds a provider without touching an agent, and section 4d relies on it: a workflow's model calls ride the same gateway.
- **See it.** The gateway's UI has two pages for model traffic: Logs (one row per call: status, model, provider, duration, tokens, the prompt) and Analytics (tokens and calls over time, by model, provider or user agent). They need the request log: `config.logging.database.url` in the gateway's config, which the Platform sets through `AgentgatewayParameters.spec.rawConfig`. In Kubernetes mode the menu shows only Models, Client Setup, Listeners, Routes and Policies, so the two pages are opened by address: `/ui/llm/logs` and `/ui/llm/analytics`. Standalone has the whole menu, with editable providers, keys and guardrails, because there the UI owns the config file. In Kubernetes the CRDs in Git own the config, so the UI is read-only. The course stays in Kubernetes mode for that reason. Note: `research/notes/AGENTGATEWAY-UI-STANDALONE-VS-KUBERNETES-2026-12-13.md`.
- The only upstream failover test uses two OpenAI-type providers.
- **✏️ EDIT 2026-11-15 (Headroom):** the gateway can tell you how many tokens went through it, but it does not make the prompt smaller. A compression proxy such as Headroom (`headroom-ai` `v0.44.0`, Apache-2.0) shrinks tool results and history *before* the gateway: harness → `headroom proxy` → agentgateway → provider. The upstream is set with `OPENAI_TARGET_API_URL`, and the provider key stays in the gateway. A single-run third-party test (Maniak, 2026-06-22, Enterprise agentgateway) found savings of up to 63% on large payloads. On small payloads cost went *up* by 49%, because rewritten prompts break the provider's prefix cache. Commit SHAs were also mangled. Gateway token metrics then count compressed tokens. The test stacked compression with `toolMode`, which is Enterprise-only and absent from OSS `v1.7.0`. Thoughtworks Technology Radar Vol. 35 (November 2026) puts "naive context compression" in Caution and names Headroom, for the same reasons. Teach this as "measure first", not as a default. Notes: `research/notes/AGENTGATEWAY-HEADROOM-2026-11-15.md`.

## 3. MCP: tools, allowlist, per-tool authorization (L3.2, L3.3)

Three layers, each answers a different question:

| Layer | Where | Question | Config |
|---|---|---|---|
| Agent allowlist | kagent | what *may the model see*? | `AgentTemplate.spec.tools[].mcp.tools` (empty = all tools) |
| Gateway authorization | agentgateway | who may *call* it? | `mcpAuthorization.rules` (CEL on `mcp.tool.name`, `jwt.*`) |
| Server check | the MCP server | is the caller the gateway? | bearer token from a Secret |

Rules are alternatives (any true rule allows). Example:

```yaml
mcpAuthorization:
  rules:
  - 'mcp.tool.name == "echo"'
  - 'mcp.tool.name == "get-sum" && jwt.realm_access.roles.exists(r, r == "mcp-user")'
  - 'mcp.tool.name == "purge-cache" && jwt.realm_access.roles.exists(r, r == "mcp-admin")'
```

Section 4d depends on that answer: a workflow can only route on a denial it can recognise.

### Reading, not shown live: the credential flow (cut from 25 to 20 min)

Show the sequence diagram in one minute; the key facts below are for the homework reader.

```mermaid
sequenceDiagram
    autonumber
    participant U as Client (alice)
    participant KC as Keycloak
    participant R as Agent runtime (Actor)
    participant E as Substrate egress gateway
    participant G as agentgateway
    participant S as Go MCP server
    U->>KC: password grant (lab) / OIDC login
    KC-->>U: access token (iss, aud=mcp-gateway, realm_access.roles)
    Note over R: runtime knows only a placeholder
    R->>E: tools/call, Authorization: placeholder
    E->>G: same request, Authorization: Bearer agent-svc token (from Secret via headersFrom)
    G->>KC: JWKS fetch (cached)
    G->>G: verify iss/aud/exp; evaluate CEL on mcp.tool.name + claims
    G->>S: allowed call, Authorization: Bearer server token (backendAuth)
    S-->>G: result
    G-->>R: result (or denial)
```

Key facts:
- `RemoteMCPServer.headersFrom` with a Secret: the Secret holds the **full header value**; Substrate's gateway replaces the placeholder. The agent never sees it.
- `headersFrom` cannot supply `Authorization` when `tokenPassthrough` or `actorJwt` is set. Different credentials for the same origin + header are rejected; credential cache refresh is up to five minutes.
- A static Keycloak token expires. Options: refresh the Secret; `tokenPassthrough` (forward the caller's token; Go runtime only); `actorJwt` (Substrate mints and refreshes an Actor token the destination validates).

## 4. Identity: Keycloak, UI SSO, who may call what (L3.3, L3.6; 25 min with 4b)

Live: the first two bullets (Keycloak through Git, UI SSO and the `trusted-proxy` boundary), who may call the control plane, then 4b. The rest of this section is under "Reading, not shown live" below.

- **Keycloak** (26.8.2) is the authorization server; agentgateway is the resource server that validates tokens; MCP servers stay token-unaware. Fix the issuer: `iss` must equal the gateway's `issuer` exactly. Roles reach the token through a mapper (`realm_access.roles`); the audience through an audience mapper.
- **Keycloak is already running; Day 3 configures it.** The Keycloak Operator is installed by ArgoCD. The realm is created once with `KeycloakRealmImport`, which only creates realms. The old `install.sh` of L3.3 is superseded. Each Client app gets its own public PKCE client (no secret) in the same realm as the kagent UI: the same login, each app with its own revocable token (mention only; L3.5 uses a token).
- **kagent UI SSO** (on from Day 1; L3.3 part 3 reads it): `oauth2-proxy.enabled: true` + `config.server.auth.mode: trusted-proxy` + `userIdClaim`. The proxy owns sign-in, cookies and token refresh; the controller **decodes JWT claims without verifying the signature**. Therefore the controller and UI must be reachable only through the proxy: the chart installs no NetworkPolicy. Authorization defaults to `NoopAuthorizer`; "roles → tool permissions" is enforced at the gateway, not by kagent.
- **Who may call the control plane**: users and clients through the controller's authenticated API/A2A/MCP listener (default mode `insecure`: trusts `X-User-Id`; do not expose). Actors authenticate with **actor JWTs**, verified and bound to the current session; an invalid actor credential cannot fall back to user auth. Control-plane MCP calls cannot authenticate as an Actor. The Substrate `Control` API has its own access policies.
- Not re-checked at fork `v1.0.1`. Teach it as a question to ask, not a fact.

#### Reading, not shown live (cut from the 30-minute slot, 2026-12-07)

- **TLS end to end**: gateway listeners can serve HTTPS (`examples/mcp-tls`), but kagent's `RemoteMCPServer.tls` and `ModelConfig.tls` expose only `disableVerify`; custom CA fields are deferred and absent from the CRDs. Use a public CA at the edge and, inside the cluster, either a mesh or `http://`. The Platform has no mesh (see the Istio block below), so it keeps `http://` in-cluster and relies on NetworkPolicy.
- **✏️ EDIT 2026-11-15 (Cross-App Access):Cross-App Access (XAA)**, IETF `draft-ietf-oauth-identity-assertion-authz-grant-06` (a draft, not an RFC), lets the agent act for the signed-in user with no second consent screen. The enterprise IdP swaps the user's SSO ID token for a short-lived **ID-JAG** scoped to one target app (RFC 8693 token exchange). The target app's authorization server swaps the ID-JAG for its own access token (RFC 7523 `jwt-bearer` grant). The MCP profile of this flow is the extension `io.modelcontextprotocol/enterprise-managed-authorization`. agentgateway `v1.7.0` can run both exchanges for a backend. That would replace the static server token with a per-user token minted at call time. Stock Keycloak `26.8.2` can only *accept* an ID-JAG (experimental feature `identity-assertion-jwt`); issuing one is still open (keycloak#48818). So this is a concept block, not a lab. Notes: `research/identity/2026-11-15-cross-app-access-id-jag.md`. <!-- pin:evidence -->

**Istio: theory only.** Istio 1.32 in ambient mode shows up in every candidate stack of the nightly proposals, but it is neither a Platform component nor an Add-on, and no Day depends on a mesh. Teach it as the answer to one question: "who secures pod-to-pod traffic inside the cluster, which `RemoteMCPServer.tls` (only `disableVerify`) cannot?" A mesh can give workload-to-workload mTLS identity without changing the agent; agentgateway already covers the traffic topics of this Day, and the Platform is heavy for a Codespace. No lab installs Istio.

### 4b. Workload identity: credential brokering at the egress gateway

Human identity is the Keycloak JWT (above). **Workload identity** is the **Actor JWT**: Substrate mints it for one Actor, and the destination verifies it. L3.6 puts them side by side. The lab comes from Chapter 6 of the Agent Substrate book (`solo-io/substrate-book-src`, Apache-2.0, commit `e655c83`), reused by reference through a course adapter.

The Actor sends `Authorization: placeholder` and never holds the token. The egress gateway (`atenet-egress`, Substrate's own, not the course's agentgateway) swaps the value, in this order:

| Step | Actor's policy | Result (book) | Decision shown |
|---|---|---|---|
| 1 | none | DNS error, `status: null` | no policy, denied before leaving the sandbox |
| 2 | hostname rule only | **401** `Authorization header is not a bearer token` | allowing a destination is not granting a credential |
| 3 | `replaceHeaders` with `credentialUri: ate-secret://k8s.io/default/workbench-secrets/git-token/token` | **201**, service sees the real token's fingerprint, Actor still sees `placeholder` | the Secret is injected |
| 4 | same, URI in a namespace the Atespace was not granted | **403** `actor egress policy denied` | the provider's grant decides, not whether the Secret exists |
| 5 | add header `Actor-Assertion` with `actorJwt{audiences, expirationSeconds: 600}` | **201**, service shows `actor/<atespace>/<name>` and the Actor's UID | workload identity |
| 6 | Suspend, resume, publish again | **201**, same UID | the policy belongs to the Actor, not the Worker |

```mermaid
sequenceDiagram
    autonumber
    participant R as Actor (sends placeholder)
    participant E as atenet-egress (Substrate egress gateway)
    participant P as credential provider (grant check)
    participant I as Substrate control plane (mints Actor JWT)
    participant S as destination service
    R->>E: publish, Authorization: placeholder, Actor-Assertion: placeholder
    E->>E: find the Actor's EgressPolicy (none: DNS refused; hostname only: 401 at the service)
    E->>P: FetchSecret ate-secret://k8s.io/... (Atespace grant for the namespace?)
    P-->>E: token over mTLS (or refusal: 403 to the Actor, reason only in the gateway log)
    E->>I: mint Actor JWT for audience, 600 s
    I-->>E: ES256 JWT, sub actor/atespace/name
    E->>S: Authorization: Bearer token, Actor-Assertion: JWT
    S->>S: verify the JWT against the Substrate IdP, check audience
    S-->>R: 201
```

Same ideas as L3.3, different mechanics: there the caller sends a Keycloak token that the course's gateway validates; here the Actor sends nothing real and the gateway attaches both credentials after the request left the sandbox.

Limits to teach: the grant is per Atespace and covers a whole namespace, with no TTL or revocation handle; the gateway caches a resolved Secret (300 s in the book's run, per Actor and URI) and the minted JWT, keyed by name not UID, so a recreated Actor can inherit a JWT; HTTPS interception is not covered. Upstream `v1.0.1` shortens the provider cache to a 10 s default; the fork lacks it. The OpenBao variant (credentials from OpenBao instead of a Kubernetes Secret) is bonus material, proposed as L3.8.

### 4c. Tenancy: one namespace per team

Concept, then one checkpoint. No lab.

- **Boundary.** One Kubernetes namespace per team holds that team's Agents, `AgentTemplate`s, Secrets and `EgressPolicy` objects. The namespace is already the sharing boundary for egress policies and their credentials.
- **Sharing in.** A platform namespace owns the shared `ModelConfig` and MCP servers. A tenant namespace can reference them only if the target's `allowedNamespaces` lists it. `RemoteMCPServer.allowedNamespaces` is `observed` as a field in kagent's v1alpha3 types (GA-STACK-FACTS-2026-11-15). Cross-namespace references from Agents to `ModelConfig` and `RemoteMCPServer` came in kagent #3382 (merged to main 2026-10-28); Secrets and ConfigMaps stay local.
- **Revocation caveat**: when a reference is denied, the last good revision keeps serving new sessions until a replacement is prepared. Plan revocation as "remove the reference, then replace the revision", not "remove the reference".
- **Owned-resource RBAC.** What kagent creates for an Agent (its owned resources) carries its own RBAC, so a team's Agent does not need cluster-wide rights.
- **Reading material, not live:** the controller RBAC audit. At rc1 the controller granted core `"*"`; kagent #3378 (main) narrows it.

**Checkpoint (one question, written answer).** In your Platform repo, name the namespace that holds the shared model and MCP server, name the `allowedNamespaces` entry that lets a team namespace use them, and write down what you expect kagent to report when you remove that entry (record what you observe later).

## 4d. ADK Workflows on the governed Platform

Yesterday's workflow graph (Day 2, L2.4) meets today's controls. The graph is the same; the questions are new: whose identity does a tool node carry, what does a denial look like to a graph, who is the last line of defence, and where does a human step in. The code in `labs/L3.7-adk-workflow-governed/` compiled and passed `go vet` and `go test` offline against ADK Go `v2.9.0` with a fake MCP server (`observed locally`, 2026-12-07); that proves the ADK side only, not the gateway, Keycloak or a `byo` Actor. API names below were read in the `v2.6.0` module and spot-checked in `v2.9.0` (same files and signatures; one change that broke the lab: `model.LLM` now requires `Capabilities()`), and are `observed`.

Plan: 3 min the picture, 6 min tool node and identity, 4 min the denial route, 3 min the in-process guard, 4 min the human step, 1 min model calls, 4 min demo D8.

```mermaid
flowchart LR
    S([Start]) --> P[plan: LLM node]
    P --> A[approve: human, only for purge-cache]
    A -- approved --> C[call_tool]
    A -- rejected --> R[report_rejected]
    C -- ok --> OK[report_ok]
    C -- denied --> D[report_denied]
    C -- blocked --> B[report_blocked]
    C -- Default --> E[report_error]
    C -. MCP, Bearer token .-> G["agentgateway<br/>jwtAuth + mcpAuthorization"]
    P -. model alias .-> G
    G --> M["Go MCP server (L3.2)"]
```

### 1. The tool node calls the L3.2 server through agentgateway

ADK Go's MCP client is the `tool/mcptoolset` package. `mcptoolset.New(mcptoolset.Config{...})` returns a `tool.Toolset`. `Config.Endpoint` builds a streamable HTTP transport to that URL; `Config.Auth` is an `auth.CredentialProvider` applied to every outgoing request (`tool/mcptoolset/set.go`, `auth/providers.go`; `auth.ProviderFunc` and `auth.BearerCredential{Token}` are in `auth/`). On the Platform the endpoint is the gateway's MCP route, not the server:

```go
set, err := mcptoolset.New(mcptoolset.Config{
	Endpoint: gatewayMCPURL,
	Auth: auth.ProviderFunc(func(ctx context.Context) (auth.Credential, error) {
		tok, err := token(ctx)
		return auth.BearerCredential{Token: tok}, err
	}),
})
```

The lab proves one thing about this call with a test: the token the provider returns is exactly the `Authorization` header the server sees (`observed locally`). **Which token?** Three candidates, and what is known at kagent `v1.0.1`:

| Identity on the call | Gateway sees | What is known |
|---|---|---|
| Service token | the `agent-svc` Keycloak JWT (L3.3 step 5) | `documented`: `RemoteMCPServer.headersFrom` with a Secret; the agent never holds it. The same token for every caller: the gateway cannot tell users apart |
| The caller's token | the end user's Keycloak JWT | `RemoteMCPServer.tokenPassthrough` exists and kagent's Go runtime applies it. ADK itself carries only a `UserID` on the context and says it does not authenticate it (`agent/common_context.go`) |
| The Actor's identity | an Actor JWT | `RemoteMCPServer.actorJwt` exists and is mutually exclusive with `tokenPassthrough`. |

Teach the consequence, not the plumbing: per-tool CEL on `jwt.realm_access.roles` (3, L3.3) only separates users if the call carries a **user** token. With a service token every workflow run has the service's rights, and the per-user rule is decorative.

### 2. A denied call reaches the graph as an error, so the graph must route on it

Per-tool authorization is enforced at the gateway (section 3). From the agent side a denied `tools/call` is just a failed tool call. What ADK does with each shape is `observed`: `mcpTool.Run` turns an `isError` result into the Go error `Tool execution failed. Details: ...` and wraps a transport error as `failed to call MCP tool` (`tool/mcptoolset/tool.go`).

The trap: `workflow.NewToolNode` yields a tool error as the **node's error** (`workflow/tool_node.go`), so the run fails and the graph never gets to choose. To route, wrap the call in a function node, turn the error into a status and set the event's `Routes` (`session.Event.Routes`, matched by `StringRoute` and `Default` in `workflow/edgebuilder.go`):

```go
res.Status = classify(err) // ok | denied | blocked | error
return route(ctx, res, res.Status), nil // ev.Routes = []string{status}
```

Then `AddRoute(call, reportDenied, workflow.StringRoute("denied"))` and `AddRoute(call, reportError, workflow.Default)`. Always define `Default`; every route gets its own terminal, as the Day 2 review rule says. A denial is a normal outcome of a governed system, not an exception.

### 3. `BeforeToolCallback`: a second guard in the process, not the authority

`llmagent.Config.BeforeToolCallbacks` takes functions `func(ctx agent.Context, tool tool.Tool, args map[string]any) (map[string]any, error)` (`agent/llmagent/llmagent.go`). If one returns a non-nil result or an error, the tool call is skipped and the result is used as the tool result. There are also `AfterToolCallbacks` and `OnToolErrorCallbacks`. In the lab one `guard(name, approved)` function refuses a tool that is not on an allowlist and a destructive tool nobody approved; it is attached as a before-tool callback on an LLM agent and called inside `call_tool` in the workflow. Whether `workflow.ToolNode` runs these callbacks was not found in the v2.9.0 source (the `workflow` package has no reference to them), so `call_tool` calls the guard itself.

Why the gateway stays the authority:

- The guard lives in the same process, image and release as the agent: whoever can change the agent can remove the guard. The gateway sits outside it.
- A different client, a different agent or a different language gets no guard; the gateway sees every call to the server.
- The guard knows no claims unless you pass them in. The gateway evaluates `jwt.*` on a verified token.
- What the guard is good for: fail fast and cheap, with a message the model can read; stop a call the gateway would also refuse before it costs a round trip; carry rules the gateway cannot see (this argument looks wrong). Defence in depth, not a replacement.

### 4. Human approval is a workflow node

A destructive tool (`purge-cache`) gets a human step. In ADK Go `v2.9.0` (and `v2.6.0`) it is a node, not a flag: `workflow.ResumeOrRequestInput(ctx, emit, session.RequestInput{InterruptID, Message, Payload})` inside a node built with `workflow.NewEmittingFunctionNode(..., workflow.NodeConfig{RerunOnResume: &rerun})` (`workflow/request_input.go`). On the first pass it emits a request-input event (a `FunctionCall` named `adk_request_input` whose id is in `LongRunningToolIDs`) and returns `ErrNodeInterrupted`; the run parks. The human's reply is a `FunctionResponse` with the same id; the node is entered again from the top and `ResumeOrRequestInput` now returns the reply. So nothing with a side effect may run before the call, and `InterruptID` must be unique per run. The pause is durable only as far as the session store is (an in-memory session loses a paused run on restart, Day 2 section 8).

An alternative for LLM agents: `mcptoolset.Config{RequireConfirmation / RequireConfirmationProvider}` asks for a confirmation (`adk_request_confirmation`) before the MCP call (`tool/mcptoolset/tool.go`); a provider can gate only some tools. The lab uses the node, because a graph shows the approval on the diagram.

**A2A mapping.** ADK's A2A executor documents that an LLM response with a long-running tool invocation becomes a task status update `TaskStateInputRequired` (`server/adka2a/v2/executor.go`), and a request-input event carries `LongRunningToolIDs`. So the pause is `input-required` on the A2A wire: `inferred`. The client's next message on the same task carries the answer. What approval is not: it is not authorization. ADK does not check who answered; the gateway still decides whether the call may happen, which is why a rejected-by-gateway call after an approval is a normal route in the lab (`report_denied`).

### 5. Model calls go through the same gateway, with no workflow code

Every LLM node is an `AgentNode` over an `llmagent`, and its model is a Go value. A model that talks to the gateway is the same value with another base URL. So the alias, the failover from section 2 (D1) and the gateway's trace apply to a workflow's model calls without changing the graph (not run). Which provider answers is the Platform's bootstrap choice (one of five). Trace-level proof comes on Day 4.

### Demo D8 (about 4 min inside the 25)

Run `go test -v ./...` and `go run .` in `labs/L3.7-adk-workflow-governed/` (offline). Walk three runs: alice approves and the tool runs; bob approves and the **gateway stand-in denies**, and the run ends in `report_denied` instead of an error; a sum needs no approval. Say out loud that the gateway here is a fake, and which parts are still unproven. Fallback: show the graph and `go test` output from this file.

### Reading, not shown live

- The full table of `workflow` node constructors and routes is in Day 2 section 8. Declarative graphs (`adk.declarative/v0.2`) come on Day 4.
- `OnToolErrorCallbacks` and `AfterToolCallbacks` can rewrite a denial into a message for the model; for graphs, routing on the status is the course's default.
- Retries: ADK has a per-node retry configuration (`workflow/retry.go`, `NodeConfig`). Do not retry a denial: the gateway will refuse it again. That is one more reason to turn it into a route and not leave it as a node error.

## 5. Extensions: kagent as an MCP server (10 min live)

Extensions shrinks to one short idea and one demo. The rest of the block (own MCP server as an extension, `SandboxTemplate`, `byo` harness, the `mcp-desktop-demo` case study) is in the bonus pack: see "Bonus pack" below. L3.2 and L3.4 stay as homework labs.

**The idea.** kagent exposes its own MCP endpoint. Another harness (Cursor, Claude Code, pi-go) can list the Agents it may see and start or continue a conversation with one, through the same A2A creation path and authorization scope. Two tools:
- `list_agents`: lists Agents.
- `invoke_agent`: a client passes `agent: {namespace, name}` to start a conversation, or `session_id` to continue one.

Evidence: kagent #3486 (merged to main 2026-11-02) added `list_agents` and renamed `invoke_session` to `invoke_agent`. Do not teach the names as fact until it is read. No command is given here because none was run.

**Demo D7 (about 5 min), only if the tools exist at the pin:** point an MCP client at kagent's MCP endpoint, call `list_agents`, then `invoke_agent` for one Agent, and show that the caller's authorization scope applies (a tenant sees its own namespace, tie back to 4c).

Plan for 10 min: 3 min the idea and the path (client token, gateway, kagent MCP, A2A creation path), 5 min demo D7 or the fallback slide, 2 min what this does and does not authorize.

**Reading, not shown live** (cut from the 30-minute plan): the traffic-path walk-through of a kagent MCP call (client token to gateway to the kagent MCP listener to the A2A creation path) and the "what this authorizes" discussion are in the bullets above; tie them to tenancy (4c) at home.

## 5b. Egress: EgressPolicy, Platform rules and known gaps (L3.4; 20 min)

**Platform egress rules.** No `EgressPolicy` in the Platform repo may allow `*`, and a NetworkPolicy blocks `169.254.169.254/32` (cloud metadata) from every agent namespace. Teach the reason, not just the rule: the fork `v1.0.0` lacks the egress hardening that upstream `agent-substrate/substrate v1.0.1` added (the gateway refuses to dial loopback, link-local and metadata addresses after DNS resolution, #3881). In the fork, an actor with a `*` rule could in principle reach the metadata server or Envoy's admin port through the gateway; that is `inferred` from the missing filter and not reproduced on a cluster. `kagent v1.0.1` does not include Substrate `v1.0.1`.

**EgressPolicy** (L3.4): `destinations[].origin` = scheme + DNS name (+port); no paths, IPs or non-HTTP; wildcard = exactly one label; up to 16 policies per workload, 256 final rules; references are additive; selected on the **Agent** or `SandboxTemplate`, not on template or Harness. Condition `EgressPoliciesApplied` reports `Applied` / `EgressPolicyNotFound` / `InvalidEgressPolicy` / `EgressGrantConflict`. Policy edits update running actors without a new revision; convergence is asynchronous. The namespace is the sharing boundary for policies and their credentials.

**Known gaps checkpoints (details and steps in L3.4).** Two probes show the fork's real limits next to the ADR-0013 rules.
1. **Egress-loopback probe.** A throwaway actor with a rule that allows a test hostname resolving to `127.0.0.1`. Upstream Substrate `v1.0.1` (#3881, cherry-picked to release-1.0 as #3969) refuses loopback, link-local and metadata addresses: expected HTTP 403 `egress gateway does not connect to loopback, link-local or metadata addresses`. Fork `v1.0.0` does **not** have that fix (`resolved_address_filter` is absent at the tag and on fork `main` of 2026-11-23; no fork PR carries it, per `github/kagent.dev/substrate/`), so the expected result on the fork is "not refused by the gateway". ADR-0013 closes a real gap at the pin.
2. **Resume-timeout probe** (upstream #3361). Oversubscribe the pool and record what a client gets when resume exceeds the budget. Upstream `v1.0.1`: `503 actor <ref> is still resuming, retry`. Fork `v1.0.0`: expected empty 504 or gRPC `Unavailable`.

### Bonus pack: the other extension points (not taught live)

Bonus pack, not in the 30-minute slot. The Extensions block of `PROPOSAL-2026-11-04-workflows-and-extensions.md` is **accepted (2026-11-27) as content inside Day 3**. That proposal sketched about 75 minutes and a reference case study, `dimetron/mcp-desktop-demo` (heavy: Chromium, Xvfb, multi-arch images; show as a reference, not a lab). Its other changes were not accepted: A2A stays in Day 3. "Extension" means anything you add without forking the platform: an MCP server, a sandbox environment, a harness. Build order in the proposal: a tiny Go MCP server (L3.2) → register it with `headersFrom` (agents never see the token) → govern it by claim (L3.3) → the same image as a `SandboxTemplate` (L3.4).

```mermaid
flowchart TB
    subgraph Agent["Agent = AgentTemplate + Harness (+ egressPolicyRefs)"]
      T["AgentTemplate<br/>tools[].mcp.tools allowlist"]
      H["Harness<br/>kagent | codex | claude | byo"]
    end
    RM["RemoteMCPServer<br/>TOOLS: url, headersFrom"] --> T
    SB["SandboxTemplate<br/>ENVIRONMENT: image@sha256, workerPoolRef"] -.->|"kagent sandbox / MCP tools"| Agent
    BYO["byo Harness<br/>LOOP: your image@sha256 + command"] --> H
    EG["EgressPolicy<br/>NETWORK: origins, credentials"] --> Agent
    EG --> SB
```

| Point | Resource | What you ship | Constraint |
|---|---|---|---|
| Tools | `RemoteMCPServer` | an MCP server (Streamable HTTP `/mcp`) | `description` required; `tools[]` allowlist on the template |
| Environment | `SandboxTemplate` | a tools image **by digest** | no startup command; no egress by default; literal env only |
| Loop | `byo` Harness | your agent image **by digest** + command | covered on Day 2 (L2.3) |

**Sandbox CLI**: `kagent sandbox templates | create TEMPLATE --request-id ID | list | exec ID -- CMD | upload | download | get | suspend | resume | delete`.

## 6. Clients over A2A through the gateway (L3.5)

Clients (web UI, CLI, mobile) call `POST /agents/{ns}/{name}` with **their own** token. The card is at `/agents/{ns}/{name}/.well-known/agent-card.json`; `contextId` is the Session id; header `A2A-Version: 1.0`. A2A stays in Day 3 (the 11-04 proposal's move to Day 4 was not accepted). Put agentgateway (or oauth2-proxy) in front; never expose the controller port or an Actor. The Client apps (pi-bot, kagent-mobile) each use their own PKCE client from the same realm; this section only mentions that. The `kagent` CLI has `--gateway-url` and `--user-id` but no bearer-token flag in `v1.0.1` source: a token-based client uses the SDK or HTTP.

## Demo script

Each demo: one command, expected output, timebox, fallback. D6 depends on an adapter that does not exist yet; its `live-demo.sh` is the book's presenter-paced script.

| # | Command | Expected | Time | Fallback |
|---|---|---|---|---|
| D1 | `agentgateway -f labs/L3.1-llm-routing/gateway-failover.yaml`, break `OPENAI_API_KEY`, `labs/L3.1-llm-routing/test.sh` three times | 200 from the fallback after the primary is evicted | 10 min | show the config and the `failover_eviction.yaml` upstream test |
| D2 | `labs/L3.2-go-mcp-server/test.sh` | `401` without token; three tools; `{"sum":5}` (observed locally) | 8 min | screenshot of the 2026-11-15 local run |
| D3 | `labs/L3.3-keycloak-authz/test.sh`, then change `bob`'s role in the Platform repo, sync, fetch a new token | bob lists 2 tools and is refused `purge-cache`; alice gets 3; after the Git change bob gets 3 | 8 min | decode both tokens and read the CEL rules aloud |
| D4 | `labs/L3.4-egress-sandbox/sandbox-session.sh`, then the two known-gaps probes from L3.4 | — | 10 min | `kubectl get egresspolicy,sandboxtemplate -o yaml` walk-through; read the expected results aloud |
| D5 | `labs/L3.5-a2a-client/curl-a2a.sh` | card JSON, Task with answer, `401` without token | 8 min | show the SDK request body |
| D6 | the book's `live-demo.sh --broker k8s` through the **course adapter (not built)** | 401, 201, 403, then the Actor JWT claims and the same policy after Suspend and resume | 5 min | walk the 6-step table in 4b from the book's walkthrough; no live run |
| D7 | kagent MCP endpoint: `list_agents`, then `invoke_agent` (no command written) | the Agent list and one reply, within the caller's scope | 5 min | one slide with the tool shapes |
| D8 | `cd labs/L3.7-adk-workflow-governed && go test -v ./... && go run .` (offline; fake MCP server, scripted model) | three runs: alice approves and `purge-cache` runs; bob approves and the gateway stand-in denies, the run ends in `report_denied`; a sum needs no approval. Tests `ok` (`observed locally` 2026-12-07). The real gateway, Keycloak and a `byo` Actor were not run | 4 min | show the graph and the expected output in `labs/L3.7-adk-workflow-governed/README.md` |

## Checkpoint (end of live session)

- [ ] Draw the path and label each arrow with its credential.
- [ ] Name the three layers of tool control and what each prevents.
- [ ] Say why `trusted-proxy` needs a NetworkPolicy.
- [ ] Describe one namespace per team: what `allowedNamespaces` allows and the revocation caveat.
- [ ] State the two Platform egress rules and why the fork needs them, and the two known-gaps probes with their expected results.
- [ ] Tell the Keycloak JWT from the Actor JWT, and say what 401, 201 and 403 each showed in L3.6.
- [ ] Say why a gateway denial must be a route in an ADK workflow and not a node error, and why a `BeforeToolCallback` does not replace the gateway rule.
- [ ] Say which identity a workflow's tool call can carry (service token, the caller's JWT, an Actor JWT) and what is known about each at kagent `v1.0.1`.

Homework: L3.1–L3.7 in order of the skip-ahead table (L3.6 only as far as the adapter exists; L3.7 part 1 is offline, part 2 is a design); record the exact denial response (L3.3, L3.7) and the `EgressPoliciesApplied` condition (L3.4) in an evidence table.

## Caveats

- L3.6 depends on an adapter that is not built.
- v1.7.0 behaviour changes: dynamic backends cannot reach loopback/link-local; standalone always encrypts MCP sessions; error responses hide internals.
- L3.7 ran offline only.
- Not implemented in kagent v1.0.1: dedicated agent bindings, policy-enforced cross-Session delegation, checkpoint sharing, multi-replica gateway coordination.

## Sources

- `research/notes/GA-STACK-FACTS-2026-11-15.md`; kagent `v1.0.1` `docs/architecture/{mcp,credential-injection,egress-policies,sandboxes,oidc-proxy-authentication,a2a-gateway,a2a-transports}.md`, `go/api/v1alpha3/*`, `go/core/cli/internal/**`, `helm/kagent/values.yaml`.
- agentgateway `v1.7.0`: `examples/{llm-basic,mcp-authorization,mcp-authentication,mcp-tls,traffic-a2a}`, `schema/config.md`, `controller/api/v1alpha1/agentgateway/*`, `controller/test/e2e/testdata/aibackend/failover_eviction.yaml`. <!-- pin:evidence -->
- `research/notes/KEYCLOAK-MCP-AUTHZ-2026-10-24.md`, `INSTALL-SETUP-keycloak-2026-10-24.md`, `INSTALL-SETUP-agentgateway-2026-10-24.md` (alpha14/v1.6.0 era), `research/identity/2026-11-11-keycloak-26.8.2-security-release.md`; Cross-App Access: <https://oauth.net/cross-app-access/>, `research/identity/2026-11-15-cross-app-access-id-jag.md`, agentgateway `v1.7.0` `examples/traffic-cross-app-access/`; Headroom: <https://github.com/headroomlabs-ai/headroom> @ `5023c84`, <https://maniak.io/articles/2026-06-22-headroom-agentgateway-mcp-token-stacking/>, `research/notes/AGENTGATEWAY-HEADROOM-2026-11-15.md`. <!-- pin:evidence -->
- `research/internals-daily/kagent/KAGENT-MCP-AUTH-2026-10-24.md`, `KAGENT-A2A-2026-10-24.md`; `research/internals-daily/components/ATEAPI-2026-10-24.md` (MintActorJWT finding at the old pin).
- `research/case-studies/2026-11-06-uber-securing-ai-agents.md` (behavioural security context only; not evidence about this stack).
- ADRs `docs/adr/0001, 0004, 0008, 0012, 0013, 0017, 0019, 0020`; kagent #3486, #3382, #3378 via `research/proposals/PROPOSAL-2026-11-02-crosscutting.md` and `PROPOSAL-2026-10-29-crosscutting.md`; `modules/ax-kagent-substrate-integration/PROPOSAL-2026-11-20.md` (probes); `research/notes/BOOK-EXAMPLES-DEEP-DIVE-2026-11-27.md` (Chapter 6, section 3.4 and 5.2); `solo-io/substrate-book-src` @ `e655c83` `docs/credential-brokering-walkthrough.md`, `demo/policies/` (Apache-2.0); `research/proposals/PROPOSAL-2026-11-04-workflows-and-extensions.md` (M-E, accepted as content inside Day 3); `research/proposals/PROPOSAL-2026-11-20-crosscutting.md`, `PROPOSAL-2026-11-21-crosscutting.md` (egress hardening gap). Michael Levan's repositories have no licence and are cited only.
- `demos/day3/` (alpha14-era manifests; field shapes re-checked at v1.0.1).
- Section 4d and L3.7: ADK Go `v2.6.0` and `v2.9.0` modules `google.golang.org/adk/v2` (`tool/mcptoolset`, `auth`, `agent/llmagent`, `workflow/{tool_node,request_input,edgebuilder,retry}.go`, `server/adka2a/v2/executor.go`, `agent/common_context.go`, `model/openaimodel`); kagent `v1.0.1` `go/adk/pkg/mcp/registry.go`, `go/core/internal/translator/credentials.go`, `go/api/v1alpha3/remotemcpserver_types.go`; `research/notes/ADK-MATERIALS-REVIEW-2026-12-07.md`. **Provenance:** the human-approval node and the guard idea are adapted from the owner's own course (`dimetron/prometheus-courses`, `courses/AI_Agents_Engineering/ai-ae-labs/demo/adk2_patterns`, examples E1, E2 and X, written against ADK `v2.8.0`), re-checked and re-written against `v2.6.0`; the owner asked for this reuse on 2026-12-07.
