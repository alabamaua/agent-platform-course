# L1.1 — Кластер, ArgoCD і Production install

> Переклад з `README.md` (англійською). Версії, команди та код ідентичні.

English: [README.md](README.md). Перш ніж почати: [L1.0](../L1.0-tools/README.uk.md). Platform repo: [`course/platform/`](../../../platform/README.uk.md).

## Мета

Кластер kind на вашій машині і ArgoCD, який встановлює Platform із Platform repo в порядку sync waves. Наприкінці кожен `Application` має стан `Synced` і `Healthy`, ви можете сказати, що зробила кожна wave, і один вхід у Keycloak відкриває ArgoCD, UI kagent, UI agentgateway і Langfuse.

## Частина A — кластер і ArgoCD (одна команда)

```bash
cd course/platform
export OLLAMA_API_KEY=...        # or OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY: one is enough
./bootstrap/bootstrap.sh         # the same as: task up
```

Тримайте ключ у своїй оболонці або в `course/platform/.env` (див. `.env.example`; Git його ігнорує). Він ніколи не потрапляє у файл у Git.

Скрипт виконує єдині імперативні кроки Platform, приблизно за хвилину:

1. `kind create cluster --name platform` на `kindest/node:v1.37.0` з [`kind/kind-config.yaml`](../../../platform/kind/kind-config.yaml). Feature gates немає: Kubernetes 1.37 надає `ClusterTrustBundle` і `PodCertificateRequest` у `certificates.k8s.io/v1`. Конфігурація відображає порт `8080` вашої машини (лише `127.0.0.1`) у кластер.
2. `sysctl -w net.ipv4.conf.all.proxy_arp=1` на кожному вузлі. Це потрібно для трафіку між pod у gVisor, а kind цього не вмикає.
3. ArgoCD `v3.6.4` із перевіркою здоров'я для `Application` (щоб sync wave чекала на попередню), перевірками здоров'я для об'єктів Keycloak Operator і налаштуваннями SSO.
4. **Gitea** у namespace `gitea` і надсилання до неї вашої робочої теки. ArgoCD читає Platform repo з цієї Gitea.
5. Secret `llm-secret` у `agentgateway-system` з вашого ключа провайдера. `LLM_PROVIDER` обирає провайдера, коли ключів більше одного; див. [README Platform](../../../platform/README.uk.md). Без ключа Platform однаково встановиться, але жоден агент не дістанеться до моделі.
6. Кореневий `Application` з назвою `platform`, що вказує на `apps/` у Platform repo.

kind перемикає ваш поточний `kubectl` context на `kind-platform`. Кожна команда нижче називає context.

## Частина B — спостерігаємо за waves

```bash
kubectl --context kind-platform get applications -n argocd -w      # or: task watch
```

| Wave | Applications | Що вони приносять |
|---|---|---|
| -1 | `namespaces` | кожен namespace Platform |
| 0 | `kagent-crds`, `substrate-crds`, `gateway-api-crds`, `agentgateway-crds`, `cnpg-operator`, `keycloak-operator`, `cert-manager`, `metrics-server` | CRD та оператори |
| 1 | `substrate-bootstrap`, `sso-secrets` | два Jobs, що створюють те, чого ніколи не має бути в Git: CA pools і JWT pool Substrate; OIDC client secrets, пароль learner і virtual keys для gateway. Обидва створюють лише те, чого немає |
| 2 | `substrate-podcert`, `postgres`, `phoenix` | pod-certificate controller; Clusters CloudNativePG `kagent-pg`, `substrate-pg` і `keycloak-pg`; Phoenix, сховище traces (йому більше нічого не потрібно, тому він стартує рано) |
| 3 | `trust-bundle-gate` | Job, що чекає на три live ClusterTrustBundles |
| 4 | `substrate-atelet` | DaemonSet `atelet` |
| 5 | `substrate`, `keycloak` | control plane Substrate, його gateways, RustFS і bucket `ate-snapshots`; Keycloak і realm `platform` (йому потрібні лише waves 1 і 2, і він стартує тут, щоб waves Substrate на нього не чекали) |
| 6 | `kagent`, `agentgateway`, `observability` | контролер і UI kagent, WorkerPool `kagent-default`, три Harness; контролер gateway; bucket для Langfuse |
| 7 | `agentgateway-routes`, `ingress`, `otel-collector` | Gateway `agentgateway-proxy` з моделями, маршрутами MCP і virtual keys; Gateway `platform-ingress` з одним маршрутом на кожен UI; OTel Collector |
| 8 | `agents` | власний Agent Platform, `agent-builder` |

Це 25 Applications і кореневий `platform`: 26 рядків. `phoenix` — сховище traces. З `OBSERVABILITY_PROVIDER=langfuse` його місце займають `clickhouse-operator` (wave 1) і `langfuse` (wave 7), а `postgres` додає Cluster `langfuse-pg`: на один рядок більше. З `tempo` його місце у wave 2 займає `tempo`. Увімкнені вами опції додають ще (`harnesses`, `tailscale-operator`, `tailscale`).

Перше встановлення завантажує кілька гігабайтів. На швидкому з'єднанні від запуску скрипта до стану Healthy в усіх Applications минуло від чотирьох з половиною до п'яти з половиною хвилин (три прогони 2026-12-12, macOS arm64); розраховуйте на десять. Після нього вузол використовує близько 6 GiB пам'яті.

## Частина C — вхід

Кожен UI доступний на `http://<name>.localhost:8080`. Ваш браузер резолвить `*.localhost` на вашу власну машину: нічого налаштовувати і тримати відкритим port-forward не потрібно.

```bash
kubectl --context kind-platform get secret platform-realm-secrets -n keycloak -o jsonpath='{.data.LEARNER_PASSWORD}' | base64 -d    # or: task password
```

| Відкрийте | Вхід | Ви бачите |
|---|---|---|
| `http://argocd.localhost:8080` | **Log in via Keycloak**, користувач `learner` | Applications. Ви адміністратор, бо `learner` входить до групи `platform-admins` |
| `http://kagent.localhost:8080` | **Sign in with SSO**; Keycloak не питає вдруге | UI kagent з вашим іменем |
| `http://agentgateway.localhost:8080` | нічого робити не треба: сесія Keycloak використовується повторно | admin UI gateway: listeners, routes, models, policies |
| `http://phoenix.localhost:8080` | немає | Phoenix, куди надходять traces (з `OBSERVABILITY_PROVIDER=langfuse`: `http://langfuse.localhost:8080`, кнопка **Keycloak**) |
| `http://gitea.localhost:8080/platform/platform` | для читання вхід не потрібен | Platform repo, який читає ArgoCD |

Це і є single sign-on: один вхід у Keycloak, чотири застосунки. ArgoCD питає Keycloak через власний Dex, UI kagent і UI agentgateway стоять за oauth2-proxy, а Langfuse питає Keycloak сам.

API **контролера** kagent не стоїть за цим входом; SSO захищає шлях через UI. Day 3 до цього повернеться.

## Частина D — перевірка

```bash
k="kubectl --context kind-platform"
$k get applications -n argocd                            # every line Synced / Healthy
$k get secrets -n podcertificate-controller-system       # 3 CA pools
$k get secrets -n ate-system | grep -E 'pool|ca-certs'   # 2 CA pools, the JWT pool, actor-id-ca-certs
$k get clusters.postgresql.cnpg.io -A                    # 4 Clusters, "Cluster in healthy state"
$k get keycloak,keycloakrealmimport -n keycloak
$k get workerpools,harnesses,modelconfigs -n kagent
$k get gateway,httproute -A
kubectl ate get actors -a kagent --context kind-platform   # the Substrate CLI; one Actor per Session
```

У zsh пишіть `kubectl --context kind-platform` повністю або використовуйте `task status`.

Усе одразу: `CLUSTER=platform REUSE=1 ../e2e/test-day1-install.sh` (те саме, що `task test`).

## Частина E — змінюємо Git, спостерігаємо sync

Відтепер ви змінюєте Platform, змінюючи її repo. Спробуйте на label. У `course/platform/components/namespaces/namespaces.yaml` додайте один рядок під labels namespace `kagent`:

```yaml
  labels:
    ate.dev/api-access: "true"
    course/lab: day1
```

```bash
./bootstrap/push-to-gitea.sh        # or: task push
kubectl --context kind-platform get namespace kagent --show-labels
```

ArgoCD помічає новий commit протягом трьох хвилин; **Refresh** на Application `namespaces` робить це одразу. Приберіть рядок і надішліть знову: label зникає.

## Очікуваний вивід

```
NAME                  SYNC STATUS   HEALTH STATUS
agentgateway          Synced        Healthy
agentgateway-crds     Synced        Healthy
agentgateway-routes   Synced        Healthy
agents                Synced        Healthy
...
platform              Synced        Healthy
...
trust-bundle-gate     Synced        Healthy

NAME             DESIRED   REPLICAS   READY   SANDBOXCONFIG    RESOLVED
kagent-default   1         1          1       gvisor-default   True
```

`default-model-config` показує провайдера `OpenAI` для будь-якого провайдера: kagent завжди говорить із gateway через OpenAI chat API, а gateway говорить із вашим провайдером.

## Checkpoint

ArgoCD на `http://argocd.localhost:8080`, вхід як `learner`, кожен `Application` у стані `Synced` і `Healthy`; або тест встановлення без жодного рядка `FAIL`.

## Усунення проблем

| Симптом | Що робити |
|---|---|
| `kind create cluster` падає з "port is already allocated" | Щось на вашій машині займає `127.0.0.1:8080`. Знайдіть це через `lsof -iTCP:8080 -sTCP:LISTEN`, зупиніть і запустіть скрипт знову. Два кластери Platform на одній машині неможливі |
| `bootstrap.sh` зупиняється на "ArgoCD" | Завантаження зависло. Запустіть його знову: кожен крок безпечно повторювати |
| `platform` показує `ComparisonError … failed to list refs` | ArgoCD не може прочитати Platform repo. `kubectl --context kind-platform get pods -n gitea`, потім `./bootstrap/push-to-gitea.sh` |
| "Log in via Keycloak" повертає помилку одразу після встановлення | Dex в ArgoCD стартує лише тоді, коли відповідає realm Keycloak. `kubectl --context kind-platform get pods -n argocd -l app.kubernetes.io/name=argocd-dex-server`; коли pod має стан `1/1`, спробуйте знову |
| Браузер не відкриває `kagent.localhost` | Використовуйте Chrome, Edge або Firefox. З термінала `curl -s -o /dev/null -w '%{http_code}\n' http://keycloak.localhost:8080/realms/platform` має надрукувати `200` |
| `Application` у waves 1–5 лишається `Progressing` | `kubectl get clustertrustbundles`; `kubectl logs job/substrate-bootstrap -n ate-system`. **Ніколи** не видаляйте Secrets із pools: кожен підписаний ними сертифікат перестане працювати |
| Pod у gVisor не бачать один одного | `docker exec platform-control-plane sysctl net.ipv4.conf.all.proxy_arp` має надрукувати `1` |
| Pod виселяються або вузол повільний | Docker потребує 12 GiB пам'яті або більше: **Settings → Resources** у Docker Desktop |
| Sync досі червоний після десяти хвилин пошуку | Зробіть [L1.2](../L1.2-kagent-install/README.uk.md), а до Day 3 побудуйте Production install знову |

## Прибирання

`kind delete cluster --name platform` (або `task down`) видаляє все: разом із базами даних, realm і репозиторієм у Gitea.
