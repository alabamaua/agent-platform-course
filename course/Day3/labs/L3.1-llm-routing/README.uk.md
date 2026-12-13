# L3.1 — Маршрутизація між провайдерами й failover в agentgateway

> Переклад з `README.md` (джерело: англійська). Працює на Platform з Day 1; нічого не встановлює.

## Мета
Одна точка доступу до моделей для всіх агентів; gateway тримає ключі провайдерів, відображає alias на модель і перемикається, коли провайдер нездоровий. Час: 45 хв.

## Частина A — alias (standalone)
1. `export OPENAI_API_KEY=... ANTHROPIC_API_KEY=...` (ніколи у файл).
2. `agentgateway -f gateway-aliases.yaml` (listener `:4000`).
3. `./test.sh`, крок 1. Очікується HTTP 200 і відповідь із `pong` для моделі `smart`. Для Anthropic — модель `anthropic/<model id>`; префікс прибирає CEL-вираз.
4. Змініть `smart` на `provider: anthropic` і перезапустіть: клієнти та kagent не змінюються — в цьому сенс alias.

## Частина B — failover (standalone, форма route)
1. Зупиніть gateway; запустіть `agentgateway -f gateway-failover.yaml`.
2. `test.sh` крок 1: відповідає основний провайдер (група 0).
3. Перезапустіть із хибним `OPENAI_API_KEY`, зробіть 3+ запити: основний повертає 401 (рахується нездоровим через `unhealthyExpression`), після 3 підряд збоїв виводиться на 60 с, далі відповідає група 1.

## Частина C — failover у режимі Kubernetes
1. agentgateway уже працює з Day 1; вдруге не встановлюйте. Перевірте командами з [../README.uk.md](README.uk.md) ("Нічого встановлювати: перевірте, що лишила Day 1"). Новий лише об'єкт `Gateway` (`k8s/00-gateway.yaml`, крок 3). Ключі провайдерів потрапляють у кластер як Secret; з ArgoCD сам Secret не можна комітити.
2. `export OPENAI_API_KEY ANTHROPIC_API_KEY; ./k8s/01-secrets.sh`.
3. `kubectl apply -f k8s/00-gateway.yaml -f k8s/02-failover-backend.yaml`.
4. `kubectl -n agentgateway-system get agentgatewaybackend,agentgatewaypolicy,httproute` — перевірте умови `Accepted`.
5. `kubectl -n agentgateway-system port-forward deployment/agentgateway-proxy 4000:80`, далі `./test.sh`.
6. Підмініть `openai-secret` хибним значенням (команда в `test.sh`) і повторіть.
7. kagent на gateway: `kubectl apply -f k8s/03-kagent-modelconfig.yaml`; створіть Agent із `gateway-llm` і надішліть одне повідомлення.

## Частина D — виклики в UI gateway
Gateway у Platform веде журнал запитів: один запис на кожен виклик моделі. Його читають дві сторінки UI. У режимі Kubernetes меню на них не посилається, тому відкривайте їх за адресою (сесія Keycloak з Day 1 діє й тут).

1. Відкрийте `http://agentgateway.localhost:8080/ui/llm/logs`. Знайдіть виклики з частини C: відповіді 401 від зламаного основного провайдера, потім 200 від запасного. У кожному рядку є статус, модель, провайдер, тривалість і токени на вході та виході. Розгорніть рядок, щоб прочитати prompt і відповідь.
2. Відфільтруйте за HTTP-статусом, щоб бачити лише збої. Порахуйте їх: це `consecutiveFailures` з вашої політики?
3. Відкрийте `http://agentgateway.localhost:8080/ui/llm/analytics`. Згрупуйте за провайдером, потім за моделлю: скільки токенів узяв кожен за останню годину?
4. Скажіть, чого бракує. Стовпець Cost порожній: цей gateway не має цін на моделі. Журнал — це файл SQLite всередині pod gateway: після заміни pod журнал починається з нуля. Тривалий запис про виклик — це його trace (Day 4).

У standalone (частини A і B) ці дві сторінки є в меню, в розділі LLM, якщо у файлі конфігурації вказано базу даних (`config.database.url`).

## Checkpoint
- [ ] На сторінці Logs ви можете показати останній невдалий виклик основного провайдера і перший, на який відповів запасний.
- [ ] Alias `smart` відповідає через gateway без ключа провайдера в kagent.
- [ ] При зламаному основному той самий запит успішний; ви можете сказати, хто відповів і чому (eviction після N збоїв на D секунд).
- [ ] `kubectl get modelconfig gateway-llm` показує прийнятий об'єкт.
