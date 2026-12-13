# Day 3 — Керований трафік, безпека підприємства та розширення

> Переклад з `Lecture.md` (джерело: англійська). Технічні терміни, команди, назви CRD і шляхи лишаються англійською.

**Crash Course: Enterprise Agent Platform on Kubernetes and Agent Substrate** (FWDays Academy). Ментор: Дмитро Рашко, Platform Architect.
Оригінал: [Lecture.md](Lecture.md). Слайди: [slides.html](slides.html). Лабораторні: [labs/README.uk.md](labs/README.uk.md).

відповідно до прийнятих ADR у `docs/adr/` і прийнятого блоку Extensions. Розділ 4d і L3.7 нові. Нічого не запускалося на кластері. Час: Europe/Prague.

## Оновлення 2026-12-04 — що перший записаний прогін змінює для Дня 3

- **«День 3 нічого не встановлює» поки що неправда.** Platform repo ([`course/platform/`](../platform/README.uk.md)) встановлює agentgateway, але **не Keycloak**. L3.3 і кожному кроку з SSO нема чого налаштовувати, доки Keycloak не додано до Platform repo.
- **Об'єкти gateway існують і прийняті**: Gateway `agentgateway-proxy` (Programmed), `AgentgatewayBackend` `openai` з `policies.auth.secretRef` (Accepted), HTTPRoute `openai` для `/v1/chat/completions` і `/v1/responses`, усі в `agentgateway-system`. Жодного запиту через них не надсилали: у прогоні не було ключа провайдера.
- **Справжній default-deny для навчання.** Чарт `substrate` ставить на `ate-system` десять NetworkPolicies, першою — `default-deny-ingress`. Прогін на неї наткнувся: база CloudNativePG у цьому namespace була недосяжна, `ate-api-server` завис без рядка в лозі та не пройшов startup probe, доки не додали NetworkPolicy для бази. Це коротка правдива історія для блоку про egress і політики.
- **Умова Agent `EgressPoliciesApplied`** існує і мала текст "All requested egress grants are admitted" на тестовому Agent, чиє єдине джерело — Service gateway. Чи дістається потім Actor до цього Service.
- **Ще немає в Platform repo:** правил ADR-0013 (жодного wildcard `EgressPolicy`, NetworkPolicy для `169.254.169.254/32`) і жодного `RemoteMCPServer`.

## Стек

Pin: kagent `v1.0.1`, fork `kagent-dev/substrate v1.0.1`, agentgateway `v1.8.1`, kind `v0.33.0` з node `v1.37.0`. `AGENTS.md` усе ще називає alpha14, а `PROPOSAL-2026-11-27-ga-pin.md` ще не існує; ADR каже, що ця пропозиція має нести докази й виправити `AGENTS.md`. Джерело фактів про версії: GA-STACK-FACTS-2026-11-15.

**Day 3 нічого не встановлює.** Усе нижче, зокрема Keycloak і agentgateway, працює з Day 1 зі вашого Platform repo через ArgoCD. Day 3 це налаштовує.

| Компонент | Версія | Доказ |
|---|---|---|
| kagent | `v1.0.1` | тег прочитано |
| fork Substrate | `kagent-dev/substrate v1.0.1` (`go.mod` kagent `v1.0.1` досі підміняє його на `v1.0.0`; пара з fork `v1.0.1` спостережена в одному прогоні, 2026-12-07) | `observed` |
| agentgateway | `v1.8.1` | `documented`; приклади й нотатки про поведінку нижче прочитано на `v1.7.0` |
| Keycloak | `26.8.2`, через Keycloak Operator; digest образу з API quay.io 2026-11-15 | `documented` + `observed` |
| MCP Go SDK | `go-sdk v1.8.0` (лінкує kagent; тег перевірено `git ls-remote`) | `observed` |
| A2A Go SDK | `a2a-go/v2 v2.7.0` (лінкує kagent) | `observed` |
| ADK Go | kagent v1.0.1 лінкує `adk/v2 v2.6.0` (у facts-нотатці було `v2.5.0`; виправлено); останній тег `v2.7.1` | — |
| Go | `1.27.3` (`go.mod` kagent) | `observed` |
| kind / node | kind `v0.33.0`, `kindest/node:v1.37.0`. Запускалося з kagent `v1.0.1`: fork `v1.0.0` з нуля (2026-12-04, 2026-12-06), fork `v1.0.1` на оновленому кластері (2026-12-07); запасний варіант kind `v0.31.0` + node `v1.35.0` не знадобився | `documented` (ADR); `observed` лише для встановлення Platform, не для лаб Day 3 <!-- pin:evidence --> |

Усі CRD — `api.kagent.dev/v1alpha3`: GA-реліз з alpha-версією API, тож поля ще можуть змінитися.

## Результати

Після Day 3 учасник може:

1. Намалювати шлях клієнт → gateway → агент → MCP і назвати облікові дані на кожній стрілці.
2. Маршрутизувати трафік моделей між провайдерами через agentgateway; пояснити alias, priority group, health eviction.
3. Авторизувати кожен виклик інструмента MCP за JWT claim через CEL `mcpAuthorization.rules` і сказати, що перевіряє агент, gateway і сервер.
4. Змінити роль у вже працюючому realm Keycloak через Git (keycloak-config-cli через ArgoCD), побачити зміну списку інструментів, прочитати налаштування SSO для UI kagent і назвати межу довіри `trusted-proxy`.
5. Назвати, хто може звертатися до control plane Substrate і контролера kagent, і чому клієнтам не можна.
6. Показати kagent як MCP-сервер для інших клієнтів (`list_agents`, `invoke_agent`). Інші точки розширення (`RemoteMCPServer` для власного сервера, `SandboxTemplate`, harness `byo`) — у bonus pack.
7. Обмежити мережу через `EgressPolicy`, назвати два правила egress Platform (без `*`; блок `169.254.169.254/32`), пояснити, чому fork їх потребує, і прочитати дві перевірки «known gaps» (egress loopback, resume timeout).
8. Викликати агента з клієнта через A2A і gateway з власним токеном клієнта.
9. Пояснити credential brokering: egress gateway підставляє Secret, а потім Actor JWT, послідовність 401 → 201 → 403 і чому політика йде за Actor через Suspend і resume; відрізняти людську ідентичність (JWT Keycloak) від workload-ідентичності (Actor JWT).
10. Описати модель tenancy: один namespace на команду, `allowedNamespaces` для спільних моделей і MCP-серверів, owned-resource RBAC kagent.
11. Запустити вчорашній ADK workflow під сьогоднішніми засобами контролю: вузол інструмента через gateway, відхилений виклик, що маршрутизується у вузол відмови, `BeforeToolCallback` як другий guard і вузол схвалення людиною перед руйнівним інструментом (розділ 4d, L3.7).

## Таймінг (180 хв наживо; лабораторні — домашнє завдання)

Перераховано 2026-12-07, щоб вкласти секцію ADK в ті самі 180 хвилин. MCP і ідентичність віддають по 5 хвилин. Що скорочені розділи втратили, збережено під заголовком «Матеріал для читання, не наживо». Keycloak, credential brokering (4b / L3.6), egress і A2A зберігають свої слоти.

| Хв | Розділ | Тип |
|---|---|---|
| 0–5 | 1. Навіщо керований трафік; шлях трафіку | лекція |
| 5–20 | 2. Моделі: alias, маршрутизація між провайдерами, failover | лекція + демо D1 (лише демо; L3.1 — домашнє) |
| 20–40 | 3. MCP: інструменти, allowlist, авторизація кожного інструмента (було 25 хв) | лекція + демо D2 |
| 40–50 | перерва | — |
| 50–75 | 4. Ідентичність: Keycloak (налаштування, не встановлення), SSO для UI, хто кого може викликати; 4b. workload-ідентичність і credential brokering (було 30 хв) | лекція + демо D3, D6 |
| 75–85 | 4c. Tenancy: один namespace на команду | коротка лекція + один checkpoint |
| 85–110 | 4d. ADK Workflows на керованій Platform (новий, 25 хв, L3.7) | лекція + демо D8 |
| 110–120 | перерва | — |
| 120–130 | 5. Extensions: kagent як MCP-сервер (`list_agents`, `invoke_agent`) (було 30 хв) | коротка лекція + демо D7 |
| 130–150 | 5b. Egress: EgressPolicy, правила Platform, known gaps | лекція + демо D4 + дві перевірки |
| 150–165 | 6. Клієнти через A2A і gateway | лекція + демо D5 |
| 165–180 | Checkpoint, застереження, домашнє завдання, Q&A (було 10 хв) | підсумок |

Разом: 160 хв змісту і 20 хв перерв. Якщо розділ затягується, скорочуйте в такому порядку: D1 до огляду конфігурації; D6 до таблиці з шести кроків (це й так імовірний шлях, адаптер не збудований); D3 до декодування двох токенів. Headroom і Cross-App Access лишаються по одному слайду. L3.6 лишається у своєму слоті як демо (D6), практично — лише як домашнє. A2A лишається в Day 3 (перенесення на Day 4 з пропозиції 11-04 не прийнято).

## 1. Навіщо керований трафік

Агент — це цикл, що викликає моделі й інструменти з обліковими даними. Без точки контролю кожен агент тримає ключі провайдерів, кожен інструмент довіряє будь-кому, а на питання "хто що викликав" ніхто не відповість. Day 3 ставить на шлях **два gateway** і не плутає їх:

- **egress gateway Substrate** (встановлюється разом із Substrate): виконує allowlist на Actor (`EgressPolicy`) і **підставляє облікові дані** за призначенням. Runtime має лише інертний placeholder.
- **agentgateway** (gateway курсу, `agentgateway-system`): завершує автентифікацію клієнтів, маршрутизує моделі, перевіряє JWT і авторизує кожен виклик інструмента MCP.

```mermaid
flowchart LR
    C["Клієнт<br/>web UI / CLI / mobile"] -->|"HTTPS, токен клієнта"| P["oauth2-proxy<br/>або agentgateway"]
    P -->|"A2A JSON-RPC /agents/ns/name"| K["контролер kagent<br/>A2A gateway :8083"]
    K -->|"приватно, ідентичність actor"| A["Actor<br/>runtime агента в sandbox"]
    A -->|"заголовок-placeholder"| E["egress gateway Substrate<br/>allowlist + ін'єкція credentials"]
    E -->|"HTTP, alias моделі"| G["agentgateway<br/>LLM + MCP"]
    G -->|"ключ провайдера"| M["Провайдери моделей<br/>OpenAI / Anthropic"]
    G -->|"MCP Streamable HTTP, CEL на інструмент"| S["Go MCP-сервер<br/>/mcp, токен сервера"]
```

Ключова думка: підписи стрілок — це і є курс. Клієнт ніколи не отримує облікових даних control plane; агент ніколи не отримує ключа провайдера чи токена інструмента.

## 2. Моделі: alias, маршрутизація, failover (L3.1)

- **Alias.** Standalone `llm.models[]`: `name: smart` відображається на провайдера й модель; `anthropic/*` з CEL `stripPrefix` — на сімейство. `ModelConfig` kagent називає `smart` і `baseUrl`; зміна провайдера — це правка gateway.
- **Failover.** `AgentgatewayBackend.spec.ai.groups[]` — групи за пріоритетом; `AgentgatewayPolicy.spec.backend.health` з `unhealthyCondition` і `eviction{duration, consecutiveFailures, restoreHealth}` виводить збійного провайдера. Без `eviction` збій лише знижує health score. Standalone-форма має ті самі поля в `ai.groups[].providers[].policies.health`.
- **Ключі** — у Secret gateway (`auth.secretRef`, ключ `Authorization`) або в env, не в kagent.
- **Який провайдер.** Platform підтримує п'ять провайдерів моделей (Ollama Cloud, OpenAI, Anthropic, Gemini, OpenRouter), один обирається під час bootstrap (`course/platform/README.md`, розділ «The model»). Alias і failover нижче — спосіб змінити чи додати провайдера, не чіпаючи агента; розділ 4d на цьому тримається: виклики моделі workflow йдуть через той самий gateway.
- **Побачити.** UI gateway має дві сторінки про трафік моделей: Logs (рядок на кожен виклик: статус, модель, провайдер, тривалість, токени, prompt) і Analytics (токени й виклики в часі, за моделлю, провайдером чи user agent). Їм потрібен журнал запитів: `config.logging.database.url` у конфігурації gateway, який Platform задає через `AgentgatewayParameters.spec.rawConfig`. У режимі Kubernetes меню показує лише Models, Client Setup, Listeners, Routes і Policies, тому ці дві сторінки відкривають за адресою: `/ui/llm/logs` і `/ui/llm/analytics`. Standalone має все меню, з редагуванням провайдерів, ключів і guardrails, бо там файлом конфігурації володіє UI. У Kubernetes конфігурацією володіють CRD у Git, тому UI лише для читання. З цієї причини курс лишається в режимі Kubernetes. Нотатка: `research/notes/AGENTGATEWAY-UI-STANDALONE-VS-KUBERNETES-2026-12-13.md`.
- Єдиний upstream-тест failover використовує двох провайдерів типу OpenAI.
- **✏️ ПРАВКА 2026-11-15 (Headroom):** gateway може сказати, скільки токенів через нього пройшло, але не робить prompt меншим. Проксі стиснення на кшталт Headroom (`headroom-ai` `v0.44.0`, Apache-2.0) зменшує результати інструментів та історію *до* gateway: harness → `headroom proxy` → agentgateway → провайдер. Upstream задається через `OPENAI_TARGET_API_URL`, а ключ провайдера лишається в gateway. Сторонній тест з одного прогону (Maniak, 2026-06-22, Enterprise agentgateway) показав економію до 63% на великих payload. На малих payload вартість *зросла* на 49%, бо переписані prompts ламають prefix cache провайдера. Також були пошкоджені commit SHA. Метрики токенів у gateway після цього рахують стиснені токени. Тест поєднував стиснення з `toolMode`, який є лише в Enterprise і відсутній в OSS `v1.7.0`. Thoughtworks Technology Radar Vol. 35 (листопад 2026) ставить «naive context compression» у Caution і прямо називає Headroom з тих самих причин. Подавати як «спершу виміряй», а не як default. Нотатки: `research/notes/AGENTGATEWAY-HEADROOM-2026-11-15.uk.md`.

## 3. MCP: інструменти, allowlist, авторизація кожного інструмента (L3.2, L3.3)

Три шари, кожен відповідає на різне питання:

| Шар | Де | Питання | Конфіг |
|---|---|---|---|
| Allowlist агента | kagent | що *може бачити модель*? | `AgentTemplate.spec.tools[].mcp.tools` (порожній = усі) |
| Авторизація gateway | agentgateway | хто *може викликати*? | `mcpAuthorization.rules` (CEL над `mcp.tool.name`, `jwt.*`) |
| Перевірка сервера | MCP-сервер | чи викликає gateway? | bearer-токен із Secret |

Правила — альтернативи (дозволяє будь-яке істинне). Приклад:

```yaml
mcpAuthorization:
  rules:
  - 'mcp.tool.name == "echo"'
  - 'mcp.tool.name == "get-sum" && jwt.realm_access.roles.exists(r, r == "mcp-user")'
  - 'mcp.tool.name == "purge-cache" && jwt.realm_access.roles.exists(r, r == "mcp-admin")'
```

За документацією agentgateway заборонений інструмент відфільтровується з `tools/list`; відповідь на заборонений `tools/call`.3 має зафіксувати першою. Розділ 4d від цієї відповіді залежить: workflow може маршрутизувати лише ту відмову, яку впізнає.

### Матеріал для читання, не наживо: потік облікових даних (скорочено з 25 до 20 хв)

Покажіть діаграму послідовності за одну хвилину; ключові факти нижче — для тих, хто читає вдома.

```mermaid
sequenceDiagram
    autonumber
    participant U as Клієнт (alice)
    participant KC as Keycloak
    participant R as Runtime агента (Actor)
    participant E as egress gateway Substrate
    participant G as agentgateway
    participant S as Go MCP-сервер
    U->>KC: password grant (лаба) / OIDC login
    KC-->>U: access token (iss, aud=mcp-gateway, realm_access.roles)
    Note over R: runtime знає лише placeholder
    R->>E: tools/call, Authorization: placeholder
    E->>G: той самий запит, Authorization: Bearer токен agent-svc (із Secret через headersFrom)
    G->>KC: отримання JWKS (кеш)
    G->>G: перевірка iss/aud/exp; CEL над mcp.tool.name + claims
    G->>S: дозволений виклик, Authorization: Bearer токен сервера (backendAuth)
    S-->>G: результат
    G-->>R: результат (або відмова)
```

Ключові факти:
- `RemoteMCPServer.headersFrom` із Secret: Secret містить **повне значення заголовка**; gateway Substrate замінює placeholder. Агент його не бачить.
- `headersFrom` не може задавати `Authorization`, якщо встановлено `tokenPassthrough` або `actorJwt`. Різні credentials для того самого origin + header відхиляються; оновлення кешу credentials — до п'яти хвилин.
- Статичний токен Keycloak спливає. Варіанти: оновлювати Secret; `tokenPassthrough` (передати токен викликача; лише Go runtime); `actorJwt` (Substrate випускає й оновлює токен Actor, який перевіряє адресат).

## 4. Ідентичність: Keycloak, SSO для UI, хто кого може викликати (L3.3, L3.6; 25 хв разом із 4b)

Наживо: перші два пункти (Keycloak через Git, SSO для UI і межа `trusted-proxy`), хто може викликати control plane, потім 4b. Решта розділу — під заголовком «Матеріал для читання, не наживо» нижче.

- **Keycloak** (26.8.2) — сервер авторизації; agentgateway — resource server, що перевіряє токени; MCP-сервери лишаються без знання про токени. Зафіксуйте issuer: `iss` має точно дорівнювати `issuer` gateway. Ролі потрапляють у токен через mapper (`realm_access.roles`), audience — через audience mapper.
- **Keycloak уже працює; Day 3 його налаштовує.** Keycloak Operator встановлює ArgoCD. Realm створюється один раз через `KeycloakRealmImport`, який лише створює realm. Кожна наступна зміна, ролі й клієнти, іде через keycloak-config-cli як ArgoCD sync hook із Git, щоб авторизація кожного інструмента за JWT claim, яку тут вчать, не розходилася з тим, що каже Git. keycloak-config-cli з Keycloak 26.8. Старий `install.sh` лаби L3.3 замінений. Кожен Client app отримує власний публічний PKCE-клієнт (без secret) у тому самому realm, що й UI kagent: той самий вхід, але в кожного застосунку свій токен, який можна відкликати (лише згадка; L3.5 використовує токен).
- **SSO UI kagent** (ввімкнено з Day 1; L3.3 частина 3 його читає): `oauth2-proxy.enabled: true` + `config.server.auth.mode: trusted-proxy` + `userIdClaim`. Проксі керує входом, cookie й оновленням токенів; контролер **декодує JWT claims без перевірки підпису**. Тому контролер і UI мають бути доступні лише через проксі: чарт не ставить NetworkPolicy. Авторизація за замовчуванням — `NoopAuthorizer`; "ролі → дозволи на інструменти" виконує gateway, а не kagent.
- **Хто може звертатися до control plane**: користувачі й клієнти — через автентифікований listener API/A2A/MCP контролера (типовий режим `insecure` довіряє `X-User-Id`; не відкривайте назовні). Actor автентифікуються **actor JWT**, які перевіряються й прив'язуються до поточної сесії; недійсні дані actor не можуть "відкотитися" до автентифікації користувача. MCP-виклики control plane не можуть автентифікуватися як Actor. API `Control` Substrate має власні access policies.
- На fork `v1.0.1` не перевірялося. Подавайте це як питання, а не факт.

#### Матеріал для читання, не наживо (вилучено зі слоту 30 хвилин, 2026-12-07)

- **TLS наскрізь**: listener gateway може віддавати HTTPS (`examples/mcp-tls`), але `RemoteMCPServer.tls` і `ModelConfig.tls` у kagent мають лише `disableVerify`; поля власного CA відкладені й відсутні в CRD. Публічний CA на межі, а всередині кластера — mesh або `http://`. На Platform mesh немає (див. блок про Istio нижче), тож вона лишає `http://` у кластері й спирається на NetworkPolicy.
- **✏️ ПРАВКА 2026-11-15 (Cross-App Access):Cross-App Access (XAA)**, IETF `draft-ietf-oauth-identity-assertion-authz-grant-06` (драфт, не RFC), дає агенту діяти від імені користувача, який увійшов у систему, без другого екрана згоди. Корпоративний IdP обмінює SSO ID token користувача на короткоживучий **ID-JAG** для одного цільового застосунку (RFC 8693 token exchange). Authorization server цільового застосунку обмінює ID-JAG на власний access token (RFC 7523 `jwt-bearer` grant). MCP-профіль цього потоку — розширення `io.modelcontextprotocol/enterprise-managed-authorization`. agentgateway `v1.7.0` може виконати обидва обміни для backend. Це замінило б статичний server token на токен конкретного користувача, виданий у момент виклику. Стандартний Keycloak `26.8.2` уміє лише *приймати* ID-JAG (експериментальна feature `identity-assertion-jwt`); видача ще не реалізована (keycloak#48818). Тож це концептуальний блок, а не лабораторна. Чи доходить токен викликача до gateway через kagent. Нотатки: `research/identity/2026-11-15-cross-app-access-id-jag.uk.md`. <!-- pin:evidence -->

**Istio: лише теорія.** Istio 1.32 в ambient-режимі є в кожному кандидаті стеку з нічних пропозицій, але не є ні компонентом Platform, ні Add-on, і жоден Day від mesh не залежить. Подавайте його як відповідь на одне питання: «хто захищає трафік pod-до-pod усередині кластера, чого не вміє `RemoteMCPServer.tls` (лише `disableVerify`)?» Mesh може дати mTLS-ідентичність workload-до-workload без змін в агенті; agentgateway уже покриває теми трафіку цього Day, а Platform і так важка для Codespace. Що mesh додав би поверх власної pod-certificate ідентичності Substrate; документацію Istio для цього курсу не читали. Жодна лаба Istio не встановлює.

### 4b. Workload-ідентичність: credential brokering на egress gateway

Людська ідентичність — це JWT Keycloak (вище). **Workload-ідентичність** — це **Actor JWT**: Substrate випускає його для одного Actor, а адресат його перевіряє. L3.6 ставить їх поруч. Лаба походить із розділу 6 книги Agent Substrate (`solo-io/substrate-book-src`, Apache-2.0, commit `e655c83`), перевикористана за посиланням через адаптер курсу.

Actor надсилає `Authorization: placeholder` і ніколи не тримає токен. Egress gateway (`atenet-egress`, власний у Substrate, а не agentgateway курсу) підміняє значення в такому порядку:

| Крок | Політика Actor | Результат (книга) | Яке рішення видно |
|---|---|---|---|
| 1 | немає | DNS-помилка, `status: null` | політики немає, відмова до виходу із sandbox |
| 2 | лише правило hostname | **401** `Authorization header is not a bearer token` | дозвіл на призначення — не видача credential |
| 3 | `replaceHeaders` з `credentialUri: ate-secret://k8s.io/default/workbench-secrets/git-token/token` | **201**, сервіс бачить fingerprint справжнього токена, Actor усе ще бачить `placeholder` | Secret підставлено |
| 4 | те саме, URI в namespace, на який Atespace не має grant | **403** `actor egress policy denied` | рішає grant provider, а не існування Secret |
| 5 | додати заголовок `Actor-Assertion` з `actorJwt{audiences, expirationSeconds: 600}` | **201**, сервіс показує `actor/<atespace>/<name>` і UID Actor | workload-ідентичність |
| 6 | Suspend, resume, знову publish | **201**, той самий UID | політика належить Actor, а не Worker |

```mermaid
sequenceDiagram
    autonumber
    participant R as Actor (надсилає placeholder)
    participant E as atenet-egress (egress gateway Substrate)
    participant P as credential provider (перевірка grant)
    participant I as control plane Substrate (випускає Actor JWT)
    participant S as сервіс-адресат
    R->>E: publish, Authorization: placeholder, Actor-Assertion: placeholder
    E->>E: знайти EgressPolicy Actor (немає: DNS відмовляє; лише hostname: 401 від сервісу)
    E->>P: FetchSecret ate-secret://k8s.io/... (чи є grant Atespace на namespace?)
    P-->>E: токен через mTLS (або відмова: 403 для Actor, причина лише в логу gateway)
    E->>I: випустити Actor JWT для audience, 600 с
    I-->>E: ES256 JWT, sub actor/atespace/name
    E->>S: Authorization: Bearer токен, Actor-Assertion: JWT
    S->>S: перевірити JWT за IdP Substrate, перевірити audience
    S-->>R: 201
```

Ті самі ідеї, що в L3.3, інша механіка: там викликач надсилає токен Keycloak, який перевіряє gateway курсу; тут Actor не надсилає нічого справжнього, а gateway додає обидва credential після того, як запит залишив sandbox. «Один gateway» правильно лише як один шлях запиту на agentgateway у двох екземплярах (agentgateway курсу для L3.3, `atenet-egress` для L3.6); чи може один екземпляр робити обидва.

Межі, які треба викласти: grant діє на Atespace і покриває цілий namespace, без TTL чи способу відкликання; gateway кешує розв'язаний Secret (300 с у запуску книги, на Actor і URI) і випущений JWT, ключуючи за іменем, а не UID, тож перестворений Actor може успадкувати JWT; перехоплення HTTPS не охоплено. Upstream `v1.0.1` скорочує кеш provider до типових 10 с; у форку цього немає. Варіант OpenBao (credentials з OpenBao замість Kubernetes Secret) — бонус, запропонована як L3.8.

### 4c. Tenancy: один namespace на команду

Концепція і один checkpoint. Без лабораторної.

- **Межа.** Один namespace Kubernetes на команду містить Agents, `AgentTemplate`, Secrets і `EgressPolicy` цієї команди. Namespace уже є межею спільного використання для політик egress і їхніх credentials.
- **Спільний доступ.** Namespace платформи володіє спільним `ModelConfig` і MCP-серверами. Namespace команди може посилатися на них лише якщо `allowedNamespaces` цілі його містить. Поле `RemoteMCPServer.allowedNamespaces` `observed` у типах kagent v1alpha3 (GA-STACK-FACTS-2026-11-15). Міжnamespace-посилання з Agent на `ModelConfig` і `RemoteMCPServer` з'явилися в kagent #3382 (merged у main 2026-10-28); Secrets і ConfigMaps лишаються локальними. Чи є #3382 у `v1.0.1`.
- **Застереження про відкликання**: коли посилання відхилено, остання успішна ревізія далі обслуговує нові сесії, доки не підготовлено заміну. Плануйте відкликання як «прибрати посилання, потім замінити ревізію», а не просто «прибрати посилання».
- **Owned-resource RBAC.** Ресурси, які kagent створює для Agent (його owned resources), мають власний RBAC, тож Agent команди не потребує кластерних прав. Точні об'єкти й дієслова на `v1.0.1`.
- **Матеріал для читання, не наживо:** аудит RBAC контролера. На rc1 контролер видавав core `"*"`; kagent #3378 (main) це звужує.
- **Чи існує все це на `v1.0.1`.** Скажіть це на слайді.

**Checkpoint (одне питання, письмова відповідь).** У вашому Platform repo назвіть namespace зі спільною моделлю й MCP-сервером, назвіть запис `allowedNamespaces`, який дозволяє namespace команди їх використовувати, і запишіть, що, на вашу думку, повідомить kagent, якщо цей запис прибрати (зафіксуйте побачене пізніше).

## 4d. ADK Workflows на керованій Platform

Вчорашній граф workflow (Day 2, L2.4) зустрічає сьогоднішні засоби контролю. Граф той самий, питання нові: чию ідентичність несе вузол інструмента, як відмова виглядає для графа, хто остання лінія захисту і де втручається людина. Код у `labs/L3.7-adk-workflow-governed/` скомпілювався й пройшов `go vet` та `go test` офлайн проти ADK Go `v2.9.0` з фальшивим MCP-сервером (`observed locally`, 2026-12-07); це доводить лише сторону ADK, а не gateway, Keycloak чи `byo` Actor. **Версії:** керований harness kagent `v1.0.1` лінкує ADK `v2.9.0`; власний ADK-код курсу використовує `v2.9.0`; чи `byo`-образ на `v2.9.0` коректно працює з контролером `v1.0.1` під час виконання. Назви API нижче прочитано в модулі `v2.9.0` і вибірково перевірено в `v2.9.0` (ті самі файли й сигнатури; одна зміна, що зламала лабу: `model.LLM` тепер вимагає `Capabilities()`), і вони `observed`.

План: 3 хв картина, 6 хв вузол інструмента й ідентичність, 4 хв маршрут відмови, 3 хв guard усередині процесу, 4 хв крок людини, 1 хв виклики моделі, 4 хв демо D8.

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

### 1. Вузол інструмента викликає сервер L3.2 через agentgateway

MCP-клієнт ADK Go — пакет `tool/mcptoolset`. `mcptoolset.New(mcptoolset.Config{...})` повертає `tool.Toolset`. `Config.Endpoint` будує streamable HTTP transport до цього URL; `Config.Auth` — це `auth.CredentialProvider`, який застосовується до кожного вихідного запиту (`tool/mcptoolset/set.go`, `auth/providers.go`; `auth.ProviderFunc` і `auth.BearerCredential{Token}` — у `auth/`). На Platform endpoint — це MCP-маршрут gateway, а не сервер:

```go
set, err := mcptoolset.New(mcptoolset.Config{
	Endpoint: gatewayMCPURL,
	Auth: auth.ProviderFunc(func(ctx context.Context) (auth.Credential, error) {
		tok, err := token(ctx)
		return auth.BearerCredential{Token: tok}, err
	}),
})
```

Лаба доводить тестом одне про цей виклик: токен, який повертає provider, — це точно заголовок `Authorization`, який бачить сервер (`observed locally`). **Який токен?** Три кандидати і що відомо на kagent `v1.0.1`:

| Ідентичність у виклику | Що бачить gateway | Що відомо |
|---|---|---|
| Сервісний токен | Keycloak JWT `agent-svc` (L3.3 крок 5) | `documented`: `RemoteMCPServer.headersFrom` із Secret; агент його ніколи не тримає. Той самий токен для кожного викликача: gateway не відрізняє користувачів |
| Токен викликача | Keycloak JWT кінцевого користувача | `RemoteMCPServer.tokenPassthrough` існує, і Go runtime kagent його застосовує. `byo`-образ — **не** цей runtime: заголовок `Authorization` викликача ви читаєте самі, а чи контролер передає його `byo` Actor. Сам ADK несе в контексті лише `UserID` і каже, що його не автентифікує (`agent/common_context.go`) |
| Ідентичність Actor | Actor JWT | `RemoteMCPServer.actorJwt` існує й взаємовиключний із `tokenPassthrough`. Gateway перевіряє токени Keycloak; довіра до Substrate IdP як другого issuer |

Навчайте наслідок, а не сантехніку: CEL по інструменту на `jwt.realm_access.roles` (розділ 3, L3.3) розділяє користувачів лише тоді, коли виклик несе **токен користувача**. Із сервісним токеном кожен запуск workflow має права сервісу, і правило по користувачу — декорація.

### 2. Відхилений виклик доходить до графа як помилка, тож граф має маршрутизувати

Авторизація по інструменту виконується на gateway (розділ 3). Зі сторони агента відхилений `tools/call` — просто невдалий виклик інструмента. Що саме повертає справжній gateway (MCP-результат з `isError`, JSON-RPC помилку, HTTP 403).3 та L3.7. Що ADK робить із кожною формою — `observed`: `mcpTool.Run` перетворює результат з `isError` на помилку Go `Tool execution failed. Details: ...`, а помилку транспорту обгортає як `failed to call MCP tool` (`tool/mcptoolset/tool.go`).

Пастка: `workflow.NewToolNode` віддає помилку інструмента як **помилку вузла** (`workflow/tool_node.go`), тож запуск падає, і граф не встигає обрати. Щоб маршрутизувати, обгорніть виклик у function-вузол, перетворіть помилку на статус і задайте `Routes` події (`session.Event.Routes`, збігаються з `StringRoute` і `Default` у `workflow/edgebuilder.go`):

```go
res.Status = classify(err) // ok | denied | blocked | error
return route(ctx, res, res.Status), nil // ev.Routes = []string{status}
```

Далі `AddRoute(call, reportDenied, workflow.StringRoute("denied"))` і `AddRoute(call, reportError, workflow.Default)`. Завжди задавайте `Default`; кожен маршрут має власне завершення, як каже правило рев'ю з Day 2. Відмова — нормальний результат керованої системи, а не виняток.

### 3. `BeforeToolCallback`: другий guard у процесі, а не авторитет

`llmagent.Config.BeforeToolCallbacks` приймає функції `func(ctx agent.Context, tool tool.Tool, args map[string]any) (map[string]any, error)` (`agent/llmagent/llmagent.go`). Якщо одна повертає непорожній результат або помилку, виклик інструмента пропускається, а результат стає результатом інструмента. Є також `AfterToolCallbacks` і `OnToolErrorCallbacks`. У лабі одна функція `guard(name, approved)` відмовляє інструменту поза allowlist і руйнівному інструменту, який ніхто не схвалив; її підключено як before-tool callback до LLM-агента і викликано всередині `call_tool` у workflow. Чи `workflow.ToolNode` виконує ці callback, у коді v2.9.0 не знайдено (у пакеті `workflow` немає посилань на них), тому `call_tool` викликає guard сам.

Чому gateway лишається авторитетом:

- Guard живе в тому самому процесі, образі й релізі, що й агент: хто може змінити агента, може прибрати guard. Gateway стоїть поза ним.
- Інший клієнт, інший агент чи інша мова guard не отримають; gateway бачить кожен виклик до сервера.
- Guard не знає claims, поки ви їх не передасте. Gateway обчислює `jwt.*` на перевіреному токені.
- Для чого guard корисний: швидко й дешево відмовити з повідомленням, яке читає модель; зупинити виклик, який gateway теж відхилив би, ще до круга по мережі; нести правила, яких gateway не бачить (цей аргумент виглядає хибним). Це захист у глибину, а не заміна.

### 4. Схвалення людиною — вузол workflow

Руйнівний інструмент (`purge-cache`) отримує крок людини. В ADK Go `v2.9.0` це вузол, а не прапорець: `workflow.ResumeOrRequestInput(ctx, emit, session.RequestInput{InterruptID, Message, Payload})` усередині вузла, створеного через `workflow.NewEmittingFunctionNode(..., workflow.NodeConfig{RerunOnResume: &rerun})` (`workflow/request_input.go`). На першому проході він видає подію request-input (`FunctionCall` з іменем `adk_request_input`, чий id є в `LongRunningToolIDs`) і повертає `ErrNodeInterrupted`; запуск паркується. Відповідь людини — `FunctionResponse` із тим самим id; вузол входиться знову з початку, і `ResumeOrRequestInput` тепер повертає відповідь. Тож нічого з побічним ефектом не може виконуватися до цього виклику, а `InterruptID` має бути унікальним для запуску. Пауза міцна лише настільки, наскільки міцне сховище сесій (in-memory сесія втрачає призупинений запуск при перезапуску, Day 2 розділ 8).

Альтернатива для LLM-агентів: `mcptoolset.Config{RequireConfirmation / RequireConfirmationProvider}` просить підтвердження (`adk_request_confirmation`) перед MCP-викликом (`tool/mcptoolset/tool.go`); provider може закривати лише частину інструментів. Лаба використовує вузол, бо граф показує схвалення на діаграмі.

**Відповідність A2A.** A2A-executor ADK документує, що відповідь LLM із викликом довготривалого інструмента стає оновленням статусу задачі `TaskStateInputRequired` (`server/adka2a/v2/executor.go`), а request-input подія несе `LongRunningToolIDs`. Тож пауза на A2A — це `input-required`: `inferred`. Наступне повідомлення клієнта в тому самому task несе відповідь. Чим схвалення не є: це не авторизація. ADK не перевіряє, хто відповів; gateway і далі вирішує, чи виклик дозволено, тому відхилення gateway після схвалення в лабі — нормальний маршрут (`report_denied`).

### 5. Виклики моделі йдуть через той самий gateway, без коду в workflow

Кожен LLM-вузол — це `AgentNode` над `llmagent`, а його модель — значення в Go. Модель, що говорить із gateway, — те саме значення з іншим base URL. Тож alias, failover з розділу 2 (D1) і трейс gateway діють на виклики моделі workflow без змін у графі (не запускали). Який провайдер відповідає — вибір bootstrap Platform (один із п'яти). Доказ на рівні трейсів — на Day 4.

### Демо D8 (близько 4 хв усередині 25)

Запустіть `go test -v ./...` і `go run .` у `labs/L3.7-adk-workflow-governed/` (офлайн). Пройдіть три запуски: alice схвалює і інструмент виконується; bob схвалює і **заглушка gateway відмовляє**, а запуск завершується в `report_denied`, а не помилкою; сума не потребує схвалення. Скажіть уголос, що gateway тут фальшивий і які частини досі недоведені. Запасний варіант: показати граф і вивід `go test` з цього файлу.

### Матеріал для читання, не наживо

- Повна таблиця конструкторів вузлів `workflow` і маршрутів — у Day 2 розділ 8. Декларативні графи (`adk.declarative/v0.2`) — на Day 4.
- `OnToolErrorCallbacks` і `AfterToolCallbacks` можуть переписати відмову на повідомлення для моделі; для графів маршрутизація за статусом — стандарт курсу.
- Повтори: ADK має налаштування retry на вузол (`workflow/retry.go`, `NodeConfig`). Не повторюйте відмову: gateway відхилить її знову. Це ще одна причина перетворювати її на маршрут, а не лишати помилкою вузла.

## 5. Extensions: kagent як MCP-сервер (10 хв наживо)

Extensions скорочено до однієї короткої ідеї й одного демо. Решта блоку (власний MCP-сервер як розширення, `SandboxTemplate`, harness `byo`, кейс `mcp-desktop-demo`) — у bonus pack: див. «Bonus pack» нижче. L3.2 і L3.4 лишаються домашніми лабораторними.

**Ідея.** kagent надає власний MCP endpoint. Інший harness (Cursor, Claude Code, pi-go) може перелічити Agents, які йому видно, і почати або продовжити розмову з одним із них через той самий шлях створення A2A і ту саму область авторизації. Два інструменти:
- `list_agents`: перелічує Agents.
- `invoke_agent`: клієнт передає `agent: {namespace, name}`, щоб почати розмову, або `session_id`, щоб продовжити.

Докази: kagent #3486 (merged у main 2026-11-02) додав `list_agents` і перейменував `invoke_session` на `invoke_agent`. Не подавайте імена як факт, доки код не прочитано. Команду не наведено, бо жодну не запускали.

**Демо D7 (близько 5 хв), лише якщо інструменти є на pin:** спрямуйте MCP-клієнт на MCP endpoint kagent, викличте `list_agents`, потім `invoke_agent` для одного Agent і покажіть, що діє область авторизації викликача (команда бачить свій namespace, зв'яжіть з 4c).

План на 10 хв: 3 хв ідея й шлях (токен клієнта, gateway, MCP kagent, шлях створення A2A), 5 хв демо D7 або слайд-запасний варіант, 2 хв що це авторизує і чого ні.

**Матеріал для читання, не наживо** (вилучено з плану на 30 хв): розбір шляху виклику MCP kagent (токен клієнта до gateway до MCP listener kagent до шляху створення A2A) і обговорення «що це авторизує» — у пунктах вище; зв'яжіть їх із tenancy (4c) вдома.

## 5b. Egress: EgressPolicy, правила Platform і known gaps (L3.4; 20 хв)

**Правила egress Platform.** Жоден `EgressPolicy` у Platform repo не може дозволяти `*`, а NetworkPolicy блокує `169.254.169.254/32` (cloud metadata) з кожного namespace агентів. Вчіть причину, а не лише правило: у fork `v1.0.0` немає egress hardening, яке додав upstream `agent-substrate/substrate v1.0.1` (gateway відмовляється з'єднуватися з loopback, link-local і metadata адресами після DNS-резолвінгу, #3881). У форку actor із правилом `*` міг би теоретично дістатися metadata-сервера чи admin-порту Envoy через gateway; це `inferred` з відсутнього фільтра й на кластері не відтворено. `kagent v1.0.1` не містить Substrate `v1.0.1`. Чи NetworkPolicy у namespace агента охоплює власне з'єднання gateway. <!-- pin:evidence -->

**EgressPolicy** (L3.4): `destinations[].origin` = схема + DNS-ім'я (+порт); без шляхів, IP і не-HTTP; wildcard = рівно одна мітка; до 16 політик на workload, 256 фінальних правил; посилання лише додають доступ; обирається на **Agent** або `SandboxTemplate`, а не на template чи Harness. Умова `EgressPoliciesApplied`: `Applied` / `EgressPolicyNotFound` / `InvalidEgressPolicy` / `EgressGrantConflict`. Зміна політики оновлює працюючі actor без нової ревізії; збіжність асинхронна. Namespace — межа спільного використання політик і їхніх credentials.

**Checkpoints «known gaps» (деталі й кроки в L3.4).** Дві перевірки показують реальні межі fork поруч із правилами ADR-0013.
1. **Перевірка egress loopback.** Тимчасовий actor із правилом, що дозволяє тестове hostname, яке резолвиться в `127.0.0.1`. Upstream Substrate `v1.0.1` (#3881, cherry-pick у release-1.0 як #3969) відмовляє loopback, link-local і metadata-адресам: очікується HTTP 403 `egress gateway does not connect to loopback, link-local or metadata addresses`. У fork `v1.0.1` цього виправлення **немає** (`resolved_address_filter` немає ні на тезі, ні в fork `main` від 2026-11-23; жоден PR форка його не переносить, див. `github/kagent.dev/substrate/`), тож очікуваний результат на fork: «gateway не відмовляє». ADR-0013 закриває реальну прогалину на цьому pin.
2. **Перевірка resume timeout** (upstream #3361). Перевантажте пул і зафіксуйте, що отримує клієнт, коли resume перевищує бюджет. Upstream `v1.0.1`: `503 actor <ref> is still resuming, retry`. Fork `v1.0.0`: очікується порожній 504 або gRPC `Unavailable`.

### Bonus pack: інші точки розширення (не наживо)

Bonus pack, поза 30-хвилинним слотом. Блок Extensions з `PROPOSAL-2026-11-04-workflows-and-extensions.md` **прийнято (2026-11-27) як зміст усередині Day 3**. Пропозиція закладала близько 75 хв і еталонний кейс `dimetron/mcp-desktop-demo` (важкий: Chromium, Xvfb, multi-arch образи; показувати як довідку, а не лабу). Інші її зміни не прийнято: A2A лишається в Day 3. «Розширення» — це все, що ви додаєте без форку платформи: MCP-сервер, середовище sandbox, harness. Порядок побудови з пропозиції: крихітний Go MCP-сервер (L3.2) → зареєструвати з `headersFrom` (агенти не бачать токена) → керувати за claim (L3.3) → той самий образ як `SandboxTemplate` (L3.4).

```mermaid
flowchart TB
    subgraph Agent["Agent = AgentTemplate + Harness (+ egressPolicyRefs)"]
      T["AgentTemplate<br/>allowlist tools[].mcp.tools"]
      H["Harness<br/>kagent | codex | claude | byo"]
    end
    RM["RemoteMCPServer<br/>ІНСТРУМЕНТИ: url, headersFrom"] --> T
    SB["SandboxTemplate<br/>СЕРЕДОВИЩЕ: image@sha256, workerPoolRef"] -.->|"kagent sandbox / MCP tools"| Agent
    BYO["byo Harness<br/>ЦИКЛ: ваш image@sha256 + command"] --> H
    EG["EgressPolicy<br/>МЕРЕЖА: origins, credentials"] --> Agent
    EG --> SB
```

| Точка | Ресурс | Що ви постачаєте | Обмеження |
|---|---|---|---|
| Інструменти | `RemoteMCPServer` | MCP-сервер (Streamable HTTP `/mcp`) | `description` обов'язковий; allowlist `tools[]` у template |
| Середовище | `SandboxTemplate` | образ інструментів **за digest** | без startup command; без egress за замовчуванням; лише literal env |
| Цикл | Harness `byo` | ваш образ агента **за digest** + command | розглянуто на Day 2 (L2.3) |

**CLI sandbox**: `kagent sandbox templates | create TEMPLATE --request-id ID | list | exec ID -- CMD | upload | download | get | suspend | resume | delete`.

## 6. Клієнти через A2A і gateway (L3.5)

Клієнти (web UI, CLI, mobile) викликають `POST /agents/{ns}/{name}` з **власним** токеном. Картка — `/agents/{ns}/{name}/.well-known/agent-card.json`; `contextId` — id Session; заголовок `A2A-Version: 1.0`. A2A лишається в Day 3 (перенос на Day 4 з пропозиції 11-04 не прийнято). Поставте перед цим agentgateway (або oauth2-proxy); ніколи не відкривайте порт контролера чи Actor. Client apps (pi-bot, kagent-mobile) використовують кожен власний PKCE-клієнт з того самого realm; цей розділ лише згадує про це. У CLI `kagent` є `--gateway-url` і `--user-id`, але в коді `v1.0.1` немає прапора bearer-токена: клієнт із токеном використовує SDK чи HTTP. Маршрути agentgateway для A2A-endpoint kagent (політика `a2a: {}`, `appProtocol: agentgateway.dev/a2a`).

## Сценарій демо

Кожне демо: одна команда, очікуваний результат, ліміт часу, запасний варіант. D6 залежить від адаптера, якого ще немає; його `live-demo.sh` — презентаційний скрипт книги.

| # | Команда | Очікується | Час | Запасний варіант |
|---|---|---|---|---|
| D1 | `agentgateway -f labs/L3.1-llm-routing/gateway-failover.yaml`, зламати `OPENAI_API_KEY`, `labs/L3.1-llm-routing/test.sh` тричі | 200 від fallback після eviction основного | 10 хв | показати конфіг і upstream-тест `failover_eviction.yaml` |
| D2 | `labs/L3.2-go-mcp-server/test.sh` | `401` без токена; три інструменти; `{"sum":5}` (observed локально) | 8 хв | скріншот локального запуску 2026-11-15 |
| D3 | `labs/L3.3-keycloak-authz/test.sh`, потім змінити роль `bob` у Platform repo, sync, взяти новий токен | bob бачить 2 інструменти і отримує відмову на `purge-cache`; alice — 3; після зміни в Git bob бачить 3 | 8 хв | декодувати обидва токени й прочитати CEL-правила вголос |
| D4 | `labs/L3.4-egress-sandbox/sandbox-session.sh`, потім дві перевірки known gaps з L3.4 | — | 10 хв | огляд `kubectl get egresspolicy,sandboxtemplate -o yaml`; прочитати очікувані результати вголос |
| D5 | `labs/L3.5-a2a-client/curl-a2a.sh` | JSON картки, Task з відповіддю, `401` без токена | 8 хв | показати тіло запиту SDK |
| D6 | `live-demo.sh --broker k8s` книги через **адаптер курсу (не збудований)** | 401, 201, 403, далі claims Actor JWT і та сама політика після Suspend і resume | 5 хв | пройти 6-крокову таблицю в 4b за walkthrough книги; без живого запуску |
| D7 | MCP endpoint kagent: `list_agents`, потім `invoke_agent` (команду не написано) | список Agents і одна відповідь у межах області викликача | 5 хв | один слайд зі формами інструментів |
| D8 | `cd labs/L3.7-adk-workflow-governed && go test -v ./... && go run .` (офлайн; фальшивий MCP-сервер, скриптована модель) | три запуски: alice схвалює і `purge-cache` виконується; bob схвалює і заглушка gateway відмовляє, запуск завершується в `report_denied`; сума не потребує схвалення. Тести `ok` (`observed locally` 2026-12-07). Справжній gateway, Keycloak і `byo` Actor не запускали | 4 хв | показати граф і очікуваний вивід у `labs/L3.7-adk-workflow-governed/README.uk.md` |

## Checkpoint (кінець живої сесії)

- [ ] Намалюйте шлях і підпишіть кожну стрілку обліковими даними.
- [ ] Назвіть три шари контролю інструментів і від чого кожен захищає.
- [ ] Поясніть, чому `trusted-proxy` потребує NetworkPolicy.
- [ ] Скажіть, що роблять `list_agents` і `invoke_agent` і що їхня наявність на `v1.0.1`.
- [ ] Опишіть один namespace на команду: що дозволяє `allowedNamespaces` і застереження про відкликання.
- [ ] Назвіть два правила egress Platform, чому fork їх потребує, і дві перевірки known gaps з очікуваними результатами.
- [ ] Відрізняйте JWT Keycloak від Actor JWT і скажіть, що показали 401, 201 і 403 у L3.6.
- [ ] Поясніть, чому відмова gateway у ADK workflow має бути маршрутом, а не помилкою вузла, і чому `BeforeToolCallback` не замінює правило gateway.
- [ ] Скажіть, яку ідентичність може нести виклик інструмента у workflow (сервісний токен, JWT викликача, Actor JWT) і що відомо про кожну на kagent `v1.0.1`.

Домашнє завдання: L3.1–L3.7 у порядку з таблиці пропуску (L3.6 — лише наскільки існує адаптер; L3.7 частина 1 офлайн, частина 2 — дизайн); зафіксуйте точну відповідь на відмову (L3.3, L3.7) і умову `EgressPoliciesApplied` (L3.4) у таблиці доказів.

## Застереження

- L3.6 залежить від адаптера, який не збудований.
- Зміни поведінки v1.7.0: динамічні backend не досягають loopback/link-local; standalone завжди шифрує MCP-сесії; відповіді з помилками приховують внутрішні деталі.
- L3.7 запускали лише офлайн.
- Не реалізовано в kagent v1.0.1: dedicated agent bindings, політично забезпечене делегування між Session, спільні checkpoint, координація multi-replica gateway.

## Джерела

- `research/notes/GA-STACK-FACTS-2026-11-15.md`; kagent `v1.0.1` `docs/architecture/{mcp,credential-injection,egress-policies,sandboxes,oidc-proxy-authentication,a2a-gateway,a2a-transports}.md`, `go/api/v1alpha3/*`, `go/core/cli/internal/**`, `helm/kagent/values.yaml`.
- agentgateway `v1.7.0`: `examples/{llm-basic,mcp-authorization,mcp-authentication,mcp-tls,traffic-a2a}`, `schema/config.md`, `controller/api/v1alpha1/agentgateway/*`, `controller/test/e2e/testdata/aibackend/failover_eviction.yaml`. <!-- pin:evidence -->
- `research/notes/KEYCLOAK-MCP-AUTHZ-2026-10-24.md`, `INSTALL-SETUP-keycloak-2026-10-24.md`, `INSTALL-SETUP-agentgateway-2026-10-24.md` (епоха alpha14/v1.6.0), `research/identity/2026-11-11-keycloak-26.8.2-security-release.md`; Cross-App Access: <https://oauth.net/cross-app-access/>, `research/identity/2026-11-15-cross-app-access-id-jag.uk.md`, agentgateway `v1.7.0` `examples/traffic-cross-app-access/`; Headroom: <https://github.com/headroomlabs-ai/headroom> @ `5023c84`, <https://maniak.io/articles/2026-06-22-headroom-agentgateway-mcp-token-stacking/>, `research/notes/AGENTGATEWAY-HEADROOM-2026-11-15.uk.md`. <!-- pin:evidence -->
- `research/internals-daily/kagent/KAGENT-MCP-AUTH-2026-10-24.md`, `KAGENT-A2A-2026-10-24.md`; `research/internals-daily/components/ATEAPI-2026-10-24.md` (знахідка MintActorJWT на старому pin).
- `research/case-studies/2026-11-06-uber-securing-ai-agents.md` (лише контекст поведінкової безпеки; не доказ про цей стек).
- ADR `docs/adr/0001, 0004, 0008, 0012, 0013, 0017, 0019, 0020`; kagent #3486, #3382, #3378 через `research/proposals/PROPOSAL-2026-11-02-crosscutting.md` і `PROPOSAL-2026-10-29-crosscutting.md`; `modules/ax-kagent-substrate-integration/PROPOSAL-2026-11-20.md` (перевірки); `research/notes/BOOK-EXAMPLES-DEEP-DIVE-2026-11-27.md` (розділ 6 книги, секції 3.4 і 5.2); `solo-io/substrate-book-src` @ `e655c83` `docs/credential-brokering-walkthrough.md`, `demo/policies/` (Apache-2.0); `research/proposals/PROPOSAL-2026-11-04-workflows-and-extensions.md` (M-E, прийнято як зміст усередині Day 3); `research/proposals/PROPOSAL-2026-11-20-crosscutting.md`, `PROPOSAL-2026-11-21-crosscutting.md` (прогалина egress hardening). Репозиторії Michael Levan не мають ліцензії, їх лише цитують.
- `demos/day3/` (маніфести епохи alpha14; форми полів перевірено на v1.0.1).
- Розділ 4d і L3.7: модулі ADK Go `v2.6.0` і `v2.9.0` `google.golang.org/adk/v2` (`tool/mcptoolset`, `auth`, `agent/llmagent`, `workflow/{tool_node,request_input,edgebuilder,retry}.go`, `server/adka2a/v2/executor.go`, `agent/common_context.go`, `model/openaimodel`); kagent `v1.0.1` `go/adk/pkg/mcp/registry.go`, `go/core/internal/translator/credentials.go`, `go/api/v1alpha3/remotemcpserver_types.go`; `research/notes/ADK-MATERIALS-REVIEW-2026-12-07.md`. **Походження:** вузол схвалення людиною й ідея guard адаптовані з власного курсу автора (`dimetron/prometheus-courses`, `courses/AI_Agents_Engineering/ai-ae-labs/demo/adk2_patterns`, приклади E1, E2 і X, написані під ADK `v2.8.0`), перевірені й переписані під `v2.6.0`; автор попросив цього повторного використання 2026-12-07.
