# Platform repo (основа шаблону курсу)

> Переклад з `README.md` (англійською). Команди, шляхи та назви ресурсів ідентичні.

Один записаний прогін з нуля встановив усе з таблиці нижче, увів `learner` в ArgoCD, UI kagent і UI agentgateway через Keycloak і довів тестовий Agent до Ready: 44 checkpoints пройдено, жоден не впав, один пропущено. Не перевірено: Codespace, Platform repo на GitHub. Двох компонентів Platform у цьому репозиторії ще немає: agentevals і CI runner.
English: [README.md](README.md). Рішення: ADR-0002, ADR-0003, ADR-0004, ADR-0005, ADR-0008, ADR-0009.

Ця тека — вміст **Platform repo** слухача. ArgoCD встановлює з неї Platform (**Production install**). Вона стане шаблонним репозиторієм курсу, коли в ній будуть усі компоненти Platform; доти вона живе тут.

## Що вона встановлює сьогодні

| Wave | Application | Що це |
|---|---|---|
| 0 | `namespaces`, `kagent-crds`, `substrate-crds`, `cnpg-operator`, `gateway-api-crds`, `agentgateway-crds`, `keycloak-operator` | namespaces, CRD, оператори |
| 1 | `substrate-bootstrap`, `sso-secrets` | Job, що створює 5 CA pools Substrate, JWT pool, `actor-id-ca-certs`, ConfigMap `ate-api-authentication` і облікові дані RustFS; Job, що створює OIDC client secrets, cookie secrets і пароль learner. Обидва створюють лише те, чого ще немає |
| 2 | `substrate-podcert`, `postgres` | pod-certificate controller; три CloudNativePG Cluster (`kagent-pg`, `substrate-pg`, `keycloak-pg`), upstream setup SQL і чотири Secrets із рядками підключення |
| 3 | `trust-bundle-gate` | чекає, доки три trust bundles pod-certificate стануть live |
| 4 | `substrate-atelet` | агент на вузлі |
| 5 | `substrate`, `keycloak` | control plane Substrate, його gateways і RustFS (bucket `ate-snapshots`); Keycloak і realm `platform` (користувач `learner`, група `platform-admins`, один client на кожен UI). Keycloak потребує лише waves 1 і 2; він тут, щоб waves Substrate на нього не чекали |
| 6 | `kagent`, `agentgateway` | kagent із WorkerPool `kagent-default`, трьома типовими Harness і oauth2-proxy перед його UI; контролер gateway |
| 7 | `agentgateway-routes`, `ingress` | Gateway `agentgateway-proxy`, backend `llm` з маршрутом до обраного провайдера моделі та UI agentgateway за oauth2-proxy; Gateway `platform-ingress` з одним маршрутом на кожен UI |

Перед ArgoCD `bootstrap.sh` встановлює в кластері **Gitea** і надсилає туди цю робочу теку. ArgoCD читає Platform repo звідти, якщо ви не задали `PLATFORM_REPO_URL`.

**Ще немає в цьому репозиторії**: agentevals, self-hosted CI runner, keycloak-config-cli і digests образів у lock-файлі (він фіксує лише версії та digests чартів). S3 store — це RustFS із чарту `substrate`; Langfuse зберігає там свої blobs (bucket `langfuse`). Dev container для Codespace лежить у корені репозиторію для студентів (`.devcontainer/`).

## Вхід: `http://<name>.localhost:8080`

kind відображає порт `8080` вашої машини на Gateway `platform-ingress`. Браузер резолвить будь-яке ім'я `*.localhost` на вашу власну машину, тож нічого додавати в `/etc/hosts` і тримати запущений port-forward не потрібно.

| Адреса | Що | Вхід |
|---|---|---|
| `http://argocd.localhost:8080` | ArgoCD | **Log in via Keycloak** (Dex в ArgoCD питає Keycloak); `platform-admins` — адміністратори ArgoCD |
| `http://kagent.localhost:8080` | UI kagent | Keycloak, через oauth2-proxy |
| `http://agentgateway.localhost:8080` | адмін-UI agentgateway | Keycloak, через oauth2-proxy |
| `http://phoenix.localhost:8080` | Phoenix: traces кожного виклику моделі та tool (типове сховище traces) | немає |
| `http://langfuse.localhost:8080` | Langfuse, лише з `OBSERVABILITY_PROVIDER=langfuse` | кнопка **Keycloak** на сторінці входу (Langfuse сам звертається до Keycloak); email `learner@platform.localhost` із тим самим паролем теж працює |
| `http://tempo.localhost:8080/api/search` | API запитів Tempo, лише з `OBSERVABILITY_PROVIDER=tempo` (без UI) | немає |
| `http://keycloak.localhost:8080` | Keycloak | адмін-консоль використовує Secret `keycloak/keycloak-initial-admin` |
| `http://gitea.localhost:8080` | Gitea, Platform repo | користувач `platform`, Secret `gitea/gitea-admin`; не на SSO |

Один користувач для чотирьох входів через SSO: `learner`. Пароль створюється в кластері:

```bash
kubectl --context kind-platform get secret platform-realm-secrets -n keycloak -o jsonpath='{.data.LEARNER_PASSWORD}' | base64 -d
```

Дві речі, які варто знати:

- **Pods не можуть користуватися адресою `.localhost`.** Усередині кластера Keycloak — це `http://keycloak-service.keycloak.svc:8080`. Токени завжди містять публічного видавця `http://keycloak.localhost:8080/realms/platform`; oauth2-proxy і Dex налаштовано з обома адресами.
- **Сам контролер kagent досі приймає неавтентифіковані виклики** (`config.server.auth.mode: insecure`). SSO захищає лише шлях через UI. Перемикання контролера на `trusted-proxy` і закриття прямого шляху через NetworkPolicy — крок Дня 3; його не запускали, бо kagent CLI `v1.0.1` не вміє надсилати токен.

## Необов'язково: встановлення з термінальним UI

([запис]). Не перевірено: введення ключа у форму, невдале встановлення, ctrl+c під час встановлення, Linux, WSL, Codespace.**

`bootstrap/bootstrap-tui.sh` виконує те саме встановлення, але з екраном перед ним. Він питає ім'я кластера, провайдера за замовчуванням, ключ (якщо жодного не знайдено), модель, модель для кожного іншого провайдера зі знайденим ключем і кількість workers, потім запускає `bootstrap.sh` із цим вибором, показує його вивід крок за кроком і перелічує ArgoCD Applications, доки кожен не стане Synced і Healthy.

```bash
./bootstrap/bootstrap-tui.sh            # або: task tui
./bootstrap/bootstrap-tui.sh --watch    # лише стежити за кластером, який уже встановлюється
```

- Потрібні Go (він уже є серед вимог) і термінал. Перший запуск завантажує модулі та компілює програму.
- Він читає ті самі змінні, що й `bootstrap.sh`: спершу ваш shell, потім `.env` або `ENV_FILE`. Він показує, чи знайдено ключ, але ніколи не показує його значення.
- Власної логіки встановлення він не має. У скрипті, pipe або CI й далі використовуйте `bootstrap.sh`; у ньому нічого не змінилося.
- Tailscale Add-on і Claude Harness у формі немає: вони вмикаються, коли знайдено їхні ключі, як і з `bootstrap.sh`.

## Необов'язково: Tailscale Add-on

(записи: [2026-12-10], [2026-12-11]). Не перевірено: другий пристрій, WSL, Linux, Codespace. Жоден Day його не потребує.

Platform доступна лише на localhost. Tailscale Add-on дає Service адресу у вашому власному tailnet, тож телефон або другий комп'ютер може викликати ваших агентів. Він вимкнений, доки ви його не ввімкнете.

1. В адмін-консолі Tailscale: додайте `"tag:k8s-operator": []` і `"tag:k8s": ["tag:k8s-operator"]` до `tagOwners` у policy file, увімкніть MagicDNS і HTTPS certificates та створіть OAuth client зі scopes **Devices Core** і **Auth Keys** (обидва write) і тегом `tag:k8s-operator`.
2. Запишіть client у `.env` (див. `.env.example`) або у свій shell:

   ```bash
   TS_OAUTH_CLIENT_ID=kAbCdEf12CNTRL
   TS_OAUTH_CLIENT_SECRET=tskey-client-kAbCdEf12CNTRL-AbCdEfGhIjKlMnOpQrStUvWxYz123456
   ```

3. Запустіть `task up` (або `./bootstrap/bootstrap.sh`) ще раз. Він запише Secret `tailscale/operator-oauth` і додасть два Application: `tailscale-operator` (wave 1) і `tailscale` (wave 8).
4. `task tailnet` друкує адреси, наприклад `https://agent-platform-course-kagent.<your-tailnet>.ts.net`.

Що саме відкрито, визначає список `tailscale.expose` в `apps/values.yaml`. Типово це один Service: API контролера kagent. Дві речі, які варто знати:

- **Цей API не має входу.** Кожен, кому policy вашого tailnet дозволяє дістатися до пристрою `agent-platform-course-kagent`, може викликати ваших агентів. Тримайте tailnet лише для себе або звузьте policy.
- **UI для браузера не відкриті.** Їхній вхід прив'язаний до `http://<name>.localhost:8080`, тому вони лишаються на вашому комп'ютері.

Щоб вимкнути Add-on, приберіть обидві змінні й запустіть `task up` ще раз; потім видаліть пристрої в адмін-консолі Tailscale.

## Необов'язково: більше workers

WorkerPool `kagent-default` має один worker. Один worker виконує один actor одночасно, тож активна лише одна Session, а решта чекають або лишаються призупиненими. Задайте `WORKERS` у `.env` або у своєму shell і запустіть `task up` ще раз:

```bash
WORKERS=3 task up
```

Виміряно 2026-12-10 (macOS arm64, один запуск): worker без навантаження займав 12-13 Mi, worker з активним actor 72 Mi. Поди worker не мають ліміту пам'яті, тож пам'ять, яку агент використовує під час роботи, додається зверху.

## Необов'язково: Claude Harness

([запис]). Не перевірено: Agent у kagent UI, `CLAUDE_MODEL`, WSL, Linux, Codespace. Жоден Day його не потребує.**

Chart kagent встановлює Harness `claude-default`, але Agent на ньому не стартує з моделлю Platform за замовчуванням: Claude Harness приймає лише модель Anthropic (`Claude does not support ModelConfig provider "OpenAI"`). Дайте Platform ключ Anthropic, і вона додасть усе, що потрібно цьому Harness, хоч який провайдер використовують інші агенти:

```bash
ANTHROPIC_API_KEY=sk-ant-... task up     # або запишіть ключ у .env
```

| Що додається | Де | Навіщо |
|---|---|---|
| Secret `claude-secret` | `agentgateway-system`, його записує `bootstrap.sh` | єдина копія ключа |
| `AgentgatewayModel` `claude` | `agentgateway-system` | кожна назва моделі, що починається з `claude-`, іде до Anthropic; gateway обслуговує для неї `/v1/messages` |
| ModelConfig `claude-model-config` | `kagent` | провайдер `Anthropic`, base URL gateway, модель `claude-haiku-5-5` (змінюється через `CLAUDE_MODEL`) |
| ключ `claude` у Secret `agentgateway-virtual-keys` | `kagent` | virtual key, який Claude runtime показує gateway (див. «Virtual keys» нижче) |
| Agent `claude` | `kagent` | агент на `claude-default`, з яким можна поговорити |

Спробуйте: `task chat AGENT=claude TASK="Hi"` або відкрийте Agent `claude` у kagent UI. Для власного Agent на цьому Harness задайте `harnessRef.name: claude-default` і `modelConfig.name: claude-model-config`.

## AgentBuilder: агент, що створює агентів

([запис]). Не перевірено: kagent UI, запит, який він має відхилити.

Platform встановлює один власний Agent, `agent-builder`. Скажіть йому, який агент вам потрібен; він малює агента як Mermaid-діаграму, пише об'єкти kagent, застосовує їх, повідомляє conditions і може читати traces нового агента в Langfuse.

```bash
task chat AGENT=agent-builder TASK="Create an agent named ns-reporter that can only list Kubernetes resources. Use the default model."
task chat AGENT=ns-reporter TASK="How many namespaces are there?"
task chat AGENT=agent-builder TASK="Find the last run of ns-reporter in Langfuse: which tool did it call, and what is the trace id?"
task chat AGENT=agent-builder TASK="Show me the traces of the kagent Session <id> in Langfuse, one line per turn."
```

| Що він має | Навіщо |
|---|---|
| system prompt із короткою довідкою про kagent | форми Agent, ModelConfig, RemoteMCPServer, AgentTemplate і EgressPolicy так, як їх використовує ця Platform, і його правила |
| `kagent-tools`: лише tools для читання | щоб дивитися на кластер. Із Gitea в кластері він не має tool, що пише в кластер: створює і змінює агентів лише через Git (файл у `components/agents/custom/` або `workflows/`), а потім синхронізує Argo CD. Без цієї Gitea він має ще `k8s_apply_manifest` і `k8s_patch_resource` |
| `kagent-api-tools` | Sessions і checkpoints |
| `langfuse`: тринадцять tools для читання | власний MCP-сервер Langfuse (`/api/public/mcp`), через agentgateway, як і решта: traces однієї Session по ходах, метрики, scores |
| `workflow-validator`: validate, dry run, reference | щоб зібрати workflow-агента: перевіряє документ і проганяє кожен маршрут офлайн, перш ніж щось застосувати, а потім надсилає тестовий хід |
| `argocd`: читати Applications, синхронізувати одну | щоб застосувати коміт одразу і повідомити про sync; від імені облікового запису Argo CD `agents`, якому дозволено лише читати і синхронізувати |
| `gitea`: прочитати файл або теку, записати файл | із Gitea в кластері: щоб зберегти файл агента в Platform repo |

Він може змінювати ваш кластер: tool server kagent працює як cluster-admin, а prompt (namespace `kagent`, лише kinds kagent, ніколи не видаляти, жодного секрету в маніфесті) — це вказівка моделі, а не дозвіл. Вимкнути: `agents.agentBuilder.enabled: false` в `apps/values.yaml`.

### Langfuse викликає ті самі моделі

([запис]): з'єднання створено, і gateway відповідає з його ключем. Не перевірено: виклик із Langfuse playground або evaluator.

У Langfuse є LLM connection з ім'ям `agentgateway` (Project settings, LLM connections): Langfuse playground і LLM-as-a-judge evaluators викликають моделі Platform через gateway, із власним virtual key Langfuse. Воно створюється як код: ConfigMap із запитом і Job, що надсилає його до API Langfuse після кожного sync (`components/agents/templates/langfuse-llm-connection.yaml`). Моделі — модель за замовчуванням і модель кожного додаткового провайдера. Вимкнути: `agents.langfuseLlmConnection.enabled: false`.

### Власні агенти через GitOps

([запис]). Не перевірено: Platform repo на GitHub.

Покладіть один YAML-файл на агента в `components/agents/custom/` і зробіть push: ArgoCD застосовує кожен файл `*.yaml` звідти, а видалення файлу видаляє агента. `k8s-agent.yaml` — приклад для копіювання; правила є в [README цієї теки](components/agents/custom/README.md).

```bash
cp components/agents/custom/k8s-agent.yaml components/agents/custom/my-agent.yaml   # змініть metadata.name і решту
task push                                                                           # або git push
task chat AGENT=my-agent TASK="Hi"
```

Із Gitea в кластері `agent-builder` робить це за вас, і це єдиний спосіб, яким він створює агента: він закомітить файл у цю теку через Gitea MCP server (`gitea`, за agentgateway, як і решта tool servers), синхронізує Application `agents` через Argo CD MCP server і повідомить, коли агент буде Ready. `push-to-gitea.sh` копіює такі файли у ваше робоче дерево перед push, тож наступний push їх не видалить.

### Demo Workflows

([запис]). Не перевірено: WSL, Linux, Codespace.

Два агенти, які є декларативними graph workflows (`adk.declarative/v0.2`), без коду на Go: `llm-router` (класифікує повідомлення, потім одна з трьох відповідей) і `writer-critics` (автор і три критики, доки чернетку не схвалять). Кожен — файл у `components/agents/workflows/`; додайте туди файл для власного workflow. Вони працюють на образі курсу `workflow-agent` ([course/harness/workflow-agent](../harness/workflow-agent/README.uk.md)), `byo` Harness з іменем `workflow`.

```bash
task chat AGENT=llm-router TASK="What is a Kubernetes namespace?"
task chat AGENT=writer-critics TASK="Write two sentences about why agents need sandboxes."
```

Попросіть `agent-builder` про власний: "Create a workflow agent named ticket-triage: classify a support message as bug, billing or other, then route to one of three handlers." Він перевіряє документ через workflow validator (той самий образ у режимі `mcp`, за agentgateway), перш ніж його застосувати.

Вимкнути: `agents.demoWorkflow.enabled: false` в `apps/values.yaml`.

### Перевірка стану

([запис]), на кластері, встановленому того дня з нуля: 9 Agents, усі відповіли за 13 с; обмеження 4 с відхилило найповільнішого, як і має бути. Не перевірено: WSL, Linux, Codespace.

`task health` однією командою відповідає на питання «чи з Platform зараз усе гаразд?». Вона перевіряє, що кожен ArgoCD Application має стан Synced і Healthy, що жоден pod не завис і що кожен Agent має стан Ready. Потім надсилає ping кожному Agent: по одному короткому ходу (повторити кодове слово; workflow-агент має дати відповідь), усім одночасно. Agent, який не відповів до кінця SLA, вважається несправним.

У терміналі під час роботи видно невеликий dashboard. У pipe або в CI команда друкує звичайні рядки. В обох випадках наприкінці друкується звіт із `health: OK` або `health: FAIL`, а код виходу ненульовий, якщо щось не пройшло.

```bash
task health                          # перевірки, потім ping кожного Agent
task health SLA=60                   # Agent має 60 секунд на відповідь (типово 120)
task health PARALLEL=3               # щонайбільше 3 ping одночасно (типово: всі)
task health AGENTS="hello claude"    # ping лише цих
task health PING=0                   # лише перевірки, без викликів моделі
task health -- --plain               # звичайні рядки і в терміналі
```

Один ping це один виклик моделі на Agent (workflow-агент робить кілька). Sessions, які він відкриває, видаляються наприкінці. Потрібні Go, як для `task up-tui`, і закріплений kagent CLI (`task install-kagent`); команда повідомить, якщо знайдений `kagent` має іншу версію. `task test-agents` нижче перевіряє глибше: агенти ще й мають скористатися своїми tools.

### Перевірка кожного агента

([запис]): 11 агентів, 11 пройшли. Не перевірено: WSL, Linux, Codespace.

`task test` перевіряє, що Platform встановлено. `task test-agents` перевіряє, що агенти працюють: дає кожному Agent у `kagent` один справжній хід (нова Session, одне повідомлення, модель і tools за agentgateway) і порівнює відповідь із тим, що цей агент має вміти.

```bash
task test-agents                              # кожен Agent
task test-agents AGENTS="k8s-agent llm-router"   # лише ці
```

| Agent | Що його питають | Проходить, коли |
|---|---|---|
| звичайний агент (`claude`, `pi-go`, доданий вами) | повторити кодове слово | відповідь містить кодове слово |
| `k8s-agent` | скільки nodes і як називається перша | відповідь називає node, яку знає лише його tool |
| `agent-builder` | які Harnesses існують, нічого не змінюючи | відповідь містить `kagent-default` |
| `monitor-*` | тег останнього релізу його проєкту | відповідь містить номер версії з GitHub |
| workflow-агент (Harness `workflow`) | запитання | workflow дає відповідь |

Він друкує по рядку на агента і завершується з ненульовим кодом, якщо хоч один агент не пройшов. Кожен хід викликає вашого провайдера моделі, тож прогін коштує токенів; агент із tools робить кілька викликів моделі.

## Сховище traces: Phoenix, Langfuse або Tempo

([запис]): з `phoenix` тест встановлення пройшов (65 перевірок), а `agent-builder` прочитав trace Session через MCP-сервер Phoenix; з `tempo` тест встановлення пройшов у попередньому вигляді, поруч із Langfuse. Не перевірено: встановлення з нуля з будь-яким провайдером, `langfuse` після цієї зміни (повернення до нього на тому самому кластері не вдалося через його старі томи, див. нижче), WSL, Linux, Codespace.

Platform має одне сховище traces. OTel Collector надсилає в нього кожен trace. Ви обираєте його змінною `OBSERVABILITY_PROVIDER`:

```bash
OBSERVABILITY_PROVIDER=langfuse task up     # або запишіть у .env; без неї провайдер — phoenix
```

| Значення | Що ви отримуєте | Де | Вхід | Tool-сервер для агентів | Applications |
|---|---|---|---|---|---|
| `phoenix` (типово) | Arize Phoenix: один pod, SQLite на томі, UI для LLM traces | `http://phoenix.localhost:8080` | немає | `phoenix` (`/mcp/phoenix` на gateway) | `phoenix` |
| `langfuse` | Langfuse з ClickHouse, Valkey, PostgreSQL і bucket; найбільший | `http://langfuse.localhost:8080` | Keycloak | `langfuse` (`/mcp/langfuse`) | `clickhouse-operator`, `langfuse`, Cluster `langfuse-pg` |
| `tempo` | Grafana Tempo: один pod, найменший, без UI | `http://tempo.localhost:8080/api/search`, `/api/traces/<id>` | немає | немає | `tempo` |

Що залежить від провайдера:

- **Маршрут.** Адресу на точці входу має лише обране сховище.
- **Tool-сервер.** Agent називає RemoteMCPServer `phoenix` або `langfuse` у `tools`. `agent-builder` отримує tools лише для читання з обраного сховища і читає ними traces Session. З `tempo` жоден агент не може читати traces.
- **Phoenix тут не має входу**, а його MCP-сервер має tools, що видаляють traces і проєкти. Точка входу слухає лише `127.0.0.1`, а агенти дістаються MCP-сервера лише через gateway з virtual key. Давайте власному агентові перелік назв tools, як у `agent-builder`, а не весь сервер.

**Зміна провайдера на працюючій Platform** запускає нове сховище порожнім; traces не копіюються. ArgoCD видаляє Applications попереднього сховища. **Коли ви йдете з Phoenix, його том видаляється: traces, evaluators, datasets і prompts зникають назавжди**, а повернення до `phoenix` запускає порожній Phoenix. Те саме стосується traces у Tempo. Коли ви йдете з Langfuse, лишаються база `langfuse-pg` і томи ClickHouse та його Keeper. Перш ніж повертатися до `langfuse`, видаліть ці два томи, інакше ClickHouse не стартує ("Not authenticated"):

```bash
kubectl delete pvc -n langfuse clickhouse-storage-volume-langfuse-clickhouse-0-0-0 clickhouse-storage-volume-langfuse-keeper-0-0
```

Знайти trace виклику моделі в Tempo:

```bash
curl -sG http://tempo.localhost:8080/api/search --data-urlencode 'q={ name = "POST /v1/chat/completions" }' | jq '.traces[] | {traceID, rootServiceName, durationMs}'
curl -s http://tempo.localhost:8080/api/traces/<traceID> | jq '[.batches[].scopeSpans[].spans[].name]'
```

### Оцінювання у Phoenix: `evals-agent`

([запис]), на наявному кластері, не з нуля: агент створив три code evaluators і два LLM judges, і всі п'ять оцінили нові ходи. Не перевірено: evaluator із target SESSION, встановлення з нуля, WSL, Linux, Codespace.

Коли сховищем traces є `phoenix`, Platform також готує все потрібне для оцінювання:

- **Проєкт називається `kagent`.** OTel Collector записує кожен span у проєкт Phoenix `kagent`, названий за namespace, у якому живуть агенти (`observability.phoenix.project` в `apps/values.yaml`). Відкрийте `http://phoenix.localhost:8080/projects`.
- **Phoenix може викликати моделі.** Custom provider з назвою `agentgateway` (Phoenix: Settings, AI Providers) спрямовує playground Phoenix і LLM judges через agentgateway, з власним virtual key Phoenix. Його список моделей це типова модель і модель кожного додаткового провайдера. Він створюється як код, так само як підключення Langfuse: ConfigMap із запитом і Job, який надсилає його до API Phoenix після кожного sync (`components/agents/templates/phoenix-llm-provider.yaml`). Phoenix не зберігає жодного ключа провайдера.
- **`evals-agent` налаштовує оцінювання.** Попросіть його в kagent UI, наприклад: "Add an LLM judge named answers-question: does the reply answer the user's last message, labels yes and no." Він дивиться на справжні spans, пропонує оцінювання, чекає на ваше «так», створює його через tool server Phoenix і повідомляє, що зміг перевірити. Він створює два види: code evaluator (функція Python у sandbox Phoenix) і LLM judge (prompt на моделі провайдера `agentgateway`).
- **Встановлено сім типових evaluators.** Вони оцінюють відповіді кожного агента з першої ж: чотири code evaluators (`answer_substance`: у фінальній відповіді є справжній текст; `session_turn_integrity`: відповідь належить до Session і має повідомлення користувача; `tool_call_failed`: tool відповів помилкою; `model_call_outcome`: виклик моделі через gateway завершився `ok`, `truncated` або `failed`) і два LLM judges зі своїми prompts (`answers_question`: чи відповідає відповідь на останнє повідомлення користувача; `follows_instructions`: чи лишається відповідь у межах system prompt агента). Це файли в Git (`components/agents/files/phoenix-evaluators/`, перелік у `components/agents/values.yaml`, розділ `phoenixEvaluators`), і Job повертає їх після кожної синхронізації (`components/agents/templates/phoenix-evaluators.yaml`), тож вони переживають новий том Phoenix. Judge коштує один виклик моделі на кожну оцінену відповідь, тому judges оцінюють одну відповідь із десяти; змініть частку або вимкніть judge у Phoenix (Evaluators), і це збережеться. Щоб назавжди змінити prompt judge або код evaluator, відредагуйте файл і виконайте `task push`. Агенти `claude` і `pi-go` працюють на Harnesses, які не надсилають власних spans. Для них gateway записує prompt і відповідь кожного виклику моделі у власний span, і третій judge, `harness_answers_question`, оцінює там їхні фінальні відповіді тим самим prompt, що й `answers_question`; `model_call_outcome` теж їх оцінює. Решта evaluators цих двох агентів не бачать.
- **`evals-agent` може їх покращувати.** Він читає власні skills Phoenix за потреби (пошук типових збоїв, перевірка judge за вашими мітками, порівняння experiments). Запитайте, наприклад: "Can we trust the judge answers_question? Tell me what you need from me."

Що варто знати:

- Оцінювання оцінює **нові** ходи, зазвичай протягом хвилини, і записує оцінку на span фінальної відповіді агента. Її видно у Phoenix на цьому span, у розділі Annotations.
- Judge коштує один виклик моделі на кожну оцінену відповідь. `task health` і `task test-agents` надсилають хід кожному Agent, тож кожен judge оцінює і їх.
- Агент не має жодного tool, що видаляє. Він може вимкнути оцінювання; видалити його можна в UI Phoenix.
- **Session зберігає ту ревізію агента, з якою її почали.** Після зміни Agent (новий tool, новий prompt) почніть новий чат: відкрита Session далі працює зі старими tools.

Вимкнути можна через `agents.phoenixLlmProvider.enabled: false` в `apps/values.yaml` (провайдер і агент ідуть разом).

## Необов'язково: pi-go Harness

([запис]): Agent `pi-go` став Ready і відповів на хід. Не перевірено: використання агентом його MCP tools, WSL, Linux, Codespace. Жоден Day цього не потребує.

[pi-go](https://github.com/dimetron/pi-go) — coding agent із власним runtime. З `HARNESS_PI_GO=true` Platform додає його як четвертий Harness (образ `byo`) і Agent для розмови:

```bash
HARNESS_PI_GO=true task up     # або запишіть у .env; PI_GO_MODEL=<model> дає йому іншу модель, ніж за замовчуванням
task chat AGENT=pi-go TASK="Hi"
```

| Що додається | Навіщо |
|---|---|
| Harness `pi-go` | образ pi-go, за digest, на worker pool `kagent-default` |
| AgentTemplate `pi-go` | його prompt, ModelConfig за замовчуванням і tool servers за agentgateway |
| Agent `pi-go` | агент із цього template для розмови |
| EgressPolicies `pi-go-model-egress`, `pi-go-tools-egress`, `pi-go-devtools-egress`, `github-egress` | що може досягати sandbox агента: модель і tools, завантаження developer tools, GitHub |

## Необов'язково: GitHub MCP для агентів

([запис]): знайдено 49 tools; Agent `claude` і Agent на `kagent-default` викликали по одному. Не перевірено: Agent на pi-go Harness із цим tool, tool, що пише, WSL, Linux, Codespace.

З токеном GitHub Platform ставить MCP-сервер GitHub (`https://api.githubcopilot.com/mcp/`) за agentgateway і підключає його до власних агентів:

```bash
GITHUB_TOKEN=github_pat_... task up     # або запишіть токен у .env
```

| Що додається | Де | Навіщо |
|---|---|---|
| Secret `github-mcp-token` | `agentgateway-system`, його записує `bootstrap.sh` | єдина копія токена; gateway додає його до виклику |
| `AgentgatewayBackend` `mcp-github` і `HTTPRoute` `mcp-github` | `agentgateway-system` | маршрут `/mcp/github` на MCP-listener gateway |
| RemoteMCPServer `github` | `kagent` | MCP-сервер, який Agent називає в `tools`; він вказує на gateway |
| tool `github` в Agent `claude` і AgentTemplate `pi-go` | `kagent` | власні агенти Platform отримують його без додаткових кроків |
| Agents `monitor-kagent`, `monitor-substrate`, `monitor-adk` | `kagent` | три агенти лише для читання, кожен стежить за одним upstream-проєктом (`kagent-dev/kagent`, `agent-substrate/substrate`, `google/adk-go`): релізи, pull requests, issues, commits. Спробуйте `task chat AGENT=monitor-kagent TASK="What was released since the version this Platform runs?"` |

Використовуйте fine-grained токен лише з тими репозиторіями та правами, які потрібні агентам: кожен агент із цим tool діє від імені цього токена.

Для власного Agent назвіть tool:

```yaml
spec:
  template:
    inline:
      tools:
        - mcp:
            server: { kind: RemoteMCPServer, name: github }
```

## agentgateway: кожна модель і кожен MCP-сервер

([запис]): виклик без ключа відхилено, Agent на кожному Harness відповів, виклики tools ішли через gateway. Не перевірено: оновлення вже встановленого кластера, WSL, Linux, Codespace. Лабораторні Day 1 і Day 3 досі описують об'єкти gateway до цієї зміни.

Один Gateway, `agentgateway-proxy`, стоїть між агентами і всім, що вони викликають. У нього два listeners:

| Listener | Адреса всередині кластера | Що обслуговує |
|---|---|---|
| `llm` | `http://agentgateway-proxy.agentgateway-system.svc.cluster.local/v1` | моделі: `/v1/chat/completions`, `/v1/responses`, `/v1/messages`, `/v1/models` |
| `mcp` | `http://agentgateway-proxy.agentgateway-system.svc.cluster.local:8080/mcp/<name>` | MCP-сервери: `kagent-tools`, `kagent-api`, `langfuse`, `argocd`, `workflow-validator`, `gitea` із Gitea в кластері і `github`, коли його ввімкнено |

**Моделі.** Кожна модель є об'єктом `AgentgatewayModel`, і gateway обирає провайдера за назвою моделі в запиті. Модель `default` (анотація `platform/provider`) відповідає кожній назві, яку не забрала інша модель, і веде до провайдера, обраного під час bootstrap. kagent завжди говорить із gateway через OpenAI chat API. Gateway додає ключ провайдера і пересилає виклик; для Anthropic і Gemini він ще й перекладає запит. Моделі видно в UI gateway (`http://agentgateway.localhost:8080/ui/`, Models).

**MCP-сервери.** Agent називає RemoteMCPServer у `tools`: `kagent-tools` (Kubernetes, Helm, Argo та інше), `kagent-api-tools`, `langfuse`, `argocd` (читати Applications і синхронізувати їх), `gitea`, `github`. Кожен вказує на gateway, який пересилає виклик справжньому серверу. Chart kagent також створює `kagent-tool-server` і `kagent-api` з прямими адресами; власні агенти Platform ними не користуються.

### Virtual keys

Gateway відхиляє кожен виклик без ключа, який він сам видав (HTTP 401). Ці virtual keys відкривають лише gateway. Ключі провайдерів лишаються в Secrets `llm-secret` і не залишають namespace gateway.

| Secret | Namespace | Що містить |
|---|---|---|
| `virtual-keys` | `agentgateway-system` | що приймає gateway: один запис на клієнта (`default`, по одному на провайдера, `claude`, `mcp`) |
| `agentgateway-virtual-keys` | `kagent` | копії для клієнтів: `<client>` — ключ, `<client>-bearer` — `Bearer <key>` |

Обидва створює всередині кластера Job `sso-secrets`, у Git їх немає. ModelConfig називає свій ключ (`apiKeySecret: agentgateway-virtual-keys`, `apiKeySecretKey: default`), RemoteMCPServer називає `mcp-bearer` у `headersFrom`. kagent додає ключ до запиту поза sandbox, тому код агента його не бачить. Щоб викликати gateway самостійно:

```bash
KEY="$(kubectl get secret agentgateway-virtual-keys -n kagent -o jsonpath='{.data.default}' | base64 -d)"
kubectl port-forward -n agentgateway-system svc/agentgateway-proxy 8081:80 &
curl -s http://127.0.0.1:8081/v1/models -H "Authorization: Bearer $KEY" | jq -r '.data[].id'
```

Два listeners мають різні порти навмисно: kagent дає агентові один credential на адресу (хост і порт), а ключ моделі та ключ MCP — це різні ключі.

| Провайдер | `LLM_PROVIDER` | Змінна ключа | Модель за замовчуванням | Хост |
|---|---|---|---|---|
| Ollama Cloud | `ollama` | `OLLAMA_API_KEY` | `gpt-oss:120b` | `ollama.com` |
| OpenAI | `openai` | `OPENAI_API_KEY` | `gpt-5.4-mini` | власний хост OpenAI |
| Anthropic | `anthropic` | `ANTHROPIC_API_KEY` | `claude-haiku-5-5` | власний хост Anthropic |
| Google AI Studio | `gemini` | `GEMINI_API_KEY` | `gemini-2.5-flash` | власний хост Google |
| OpenRouter | `openrouter` | `OPENROUTER_API_KEY` | `meta/muse-ember-1.1:free` | `openrouter.ai`, префікс шляху `/api/v1` |

Таблиця — це `model.providers` у `apps/values.yaml`. Ollama Cloud не має безкоштовного тарифу (найдешевший план — $20 на місяць); решта чотири беруть плату за використання.

**Який провайдер використовується.** `LLM_PROVIDER` обирає одного. Без нього `bootstrap.sh` бере перший знайдений ключ у порядку таблиці вище: спершу у вашій оболонці, потім в env-файлі (`ENV_FILE=/path/to/.env`, за замовчуванням `.env` у цій теці; див. `.env.example`; Git його ігнорує, і `push-to-gitea.sh` його не передає). `LLM_MODEL` замінює модель за замовчуванням. Ключ потрапляє в Secret `llm-secret` (ключ `Authorization`) у `agentgateway-system` і ніколи не потрапляє в Git. Без жодного ключа Platform встановиться, але жоден агент не дістанеться до моделі.

```bash
LLM_PROVIDER=gemini ./bootstrap/bootstrap.sh        # or: LLM_PROVIDER=gemini task up
LLM_PROVIDER=openai LLM_MODEL=gpt-5.4 ./bootstrap/bootstrap.sh
```

Інша модель того самого провайдера: задайте `LLM_MODEL` і запустіть bootstrap ще раз (або змініть `model.name`, далі `task push`). Інший провайдер: запустіть bootstrap ще раз з його ключем і `LLM_PROVIDER`.

Observed 2026-12-06 (Ollama Cloud): з ключем тестовий Agent відповів кодовим словом через gateway (checkpoint `6-chat`); без ключа той самий запит отримує `401 Unauthorized` від Ollama Cloud. Tool calling і streaming не перевіряли.

Observed 2026-12-07 на запущеному кластері kind `platform` (macOS arm64), один короткий чат на провайдера через gateway:

| Провайдер | Результат |
|---|---|
| Ollama Cloud | HTTP 200, відповів |
| Google AI Studio | HTTP 200, відповів |
| OpenRouter | HTTP 200, відповів |
| OpenAI | маршрут дійшов до OpenAI; на тестовому акаунті не було кредитів (HTTP 429 `insufficient_quota`): відповідь **не** спостерігали |
| Anthropic | маршрут дійшов до Anthropic; тестовий ключ був недійсний (HTTP 401 `invalid x-api-key`): відповідь **не** спостерігали |

ID моделей за замовчуванням для OpenAI і Google бачили в списку моделей кожного провайдера 2026-12-07, для OpenRouter (`meta/muse-ember-1.1:free`) — 2026-12-13; `claude-haiku-5-5` не звіряли. Повний тест встановлення після цієї зміни не перезапускали; його останній прогін (50 PASS) ішов з Ollama Cloud.

### Більше одного провайдера

([запис]). Не перевірено: OpenAI, Gemini і OpenRouter як додатковий провайдер, три й більше провайдерів одночасно.

Дайте `bootstrap.sh` більше одного ключа, і він збереже їх усі. Перший знайдений ключ (або `LLM_PROVIDER`) визначає провайдера за замовчуванням, так само як раніше. Кожен інший провайдер із ключем отримує:

| Об'єкт | Ім'я | Namespace |
|---|---|---|
| Secret зі своїм ключем | `llm-secret-<provider>` | `agentgateway-system` |
| два об'єкти `AgentgatewayModel` | `<provider>` (його модель за замовчуванням, за назвою) і `<provider>-any` (будь-яка інша його модель, яку просять як `<provider>/<model>`) | `agentgateway-system` |
| ModelConfig зі своїм virtual key | `<provider>-model-config` | `kagent` |

Agent обирає провайдера через `modelConfig.name`, наприклад `gemini-model-config`. `LLM_EXTRA_PROVIDERS` звужує список (`gemini,openai` або `none`); `LLM_MODEL_<PROVIDER>` задає модель додаткового провайдера. У термінальному UI ті самі вибори є рядками форми.

## Структура

| Шлях | Вміст |
|---|---|
| `platform-lock.json` | єдиний lock-файл: kind, ArgoCD, Keycloak, версії та digests чартів, допоміжні образи, контрольні суми `kubectl-ate` і kagent CLI, порт хоста |
| `kind/` | конфігурація кластера (Kubernetes 1.37, без feature gates, порт хоста 8080) і запасний варіант для 1.35 |
| `bootstrap/bootstrap.sh` | єдині імперативні кроки: кластер, proxy ARP, ArgoCD і його налаштування SSO, Gitea, Secret із ключем провайдера, кореневий Application |
| `bootstrap/argocd/` | ArgoCD у тому вигляді, в якому його запускає Platform, як kustomize overlay: upstream manifest закріпленої версії плюс конфігурація Platform (URL, Dex connector для Keycloak, health checks, RBAC, Dex чекає на Keycloak). `bootstrap.sh` застосовує його за один раз. `ARGOCD_RENDER_ONLY=1 ./bootstrap/bootstrap.sh` друкує його |
| `bootstrap/health.sh` | перевірка стану, яку запускає `task health` |
| `bootstrap/push-to-gitea.sh` | знову надсилає робочу теку в Gitea, коли ви змінили файл |
| `bootstrap/install-kubectl-ate.sh` | встановлює на вашу машину закріплений `kubectl-ate` із перевіркою контрольної суми |
| `bootstrap/install-kagent-cli.sh` | встановлює закріплений kagent CLI (checksum з lock-файлу) |
| `bootstrap/kagent-cli.sh` | виконує одну команду kagent CLI через port-forward до контролера kagent |
| `Taskfile.yml` | короткі назви для перелічених скриптів: `task up`, `task status`, `task urls`, `task push`, `task health`, `task test`; kagent CLI (`task agents`, `task chat`, `task sessions`) і встановлення закріплених інструментів (`task install`). Taskfile у корені репозиторію запускає їх звідти |
| `apps/` | app-of-apps: один ArgoCD `Application` на компонент, упорядковані за sync wave; версії беруться з lock-файлу |
| `components/` | те, на що вказують Applications, коли це не upstream-чарт |

## Як користуватися

```bash
# from this folder; tools: ../Day1/PREREQUISITES.md
export OPENAI_API_KEY=...            # or OLLAMA_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY; optional: without a key the Platform installs, but no agent can reach a model
# LLM_PROVIDER=gemini                # pick the provider when more than one key is set
./bootstrap/bootstrap.sh             # or: task up
kubectl --context kind-platform get applications -n argocd -w     # or: task watch
```

Змінили щось і хочете, щоб ArgoCD це застосував: відредагуйте файл, потім `./bootstrap/push-to-gitea.sh` (або `task push`).

З власним Platform repo на GitHub: `PLATFORM_REPO_URL=https://github.com/<you>/<repo>.git ./bootstrap/bootstrap.sh`. Тоді Gitea не встановлюється. Приватний репозиторій спершу потребує облікових даних репозиторію в ArgoCD; цей шлях не запускали.

Усе встановлення перевіряє [`../Day1/labs/e2e/test-day1-install.sh`](../Day1/labs/e2e/test-day1-install.sh).

## Правила

- Ключ провайдера потрапляє в кластер із вашої оболонки (`llm-secret` у `agentgateway-system`). У Git його немає ніколи.
- Паролі баз даних, OIDC client secrets, cookie secrets і пароль learner створюють усередині кластера Jobs. У Git їх немає ніколи.
- Ніколи не видаляйте Secrets із CA pools, щоб «полагодити» sync: кожна підписана ними ідентичність перестане працювати. Ротація — тема Дня 4.
- Realm створюється один раз. `KeycloakRealmImport` не оновлює наявний realm, тож пізніша зміна `components/keycloak/templates/realm.yaml` не впливає на Platform, що вже працює.
- Усе працює на простому http на `127.0.0.1`. Не відкривайте порт 8080 у мережу: cookies не мають позначки Secure, і TLS немає.
- Версія змінюється лише в `platform-lock.json` і лише з датованою пропозицією (правило pin курсу).

## Використані джерела

- Кроки bootstrap: `solo-io/substrate-book-src` `scripts/setup-kind.sh` (Apache-2.0), переписані як Job.
- `components/postgres/files/kagent-setup.sql`: kagent `v1.0.1` `go/core/pkg/postgressetup/setup.sql` (Apache-2.0), без змін.
- `components/postgres/files/substrate-setup.sql`: `kagent-dev/substrate` `v1.0.1` `pkg/postgressetup/setup.sql` (Apache-2.0), без змін (не змінювався від `v1.0.0`).
- Keycloak Operator: `keycloak/keycloak-k8s-resources` версії `26.8.2`, використаний як віддалена kustomize-база.
- oauth2-proxy перед UI kagent: subchart, який постачає чарт kagent `1.0.1`; налаштування відповідають `docs/architecture/oidc-proxy-authentication.md` у kagent.
