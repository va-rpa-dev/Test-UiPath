# n8n: конвейер обработки письма

> n8n — посредник между роботом и локальной моделью. В Baserow он не пишет и токена Baserow не видит.

> [!IMPORTANT]
> Адрес, путь вебхука и токен задаёт пользователь: `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>`
> и `<ваш webhook key>`. Значения по умолчанию из репозитория — порт `5678`, путь `mail-ai-analysis`,
> заголовок `X-RPA-AI-Token`. Поменяли — поправьте `Ai.AiWebhookUrl` и ассет `n8nAsset`.

```mermaid
flowchart LR
    R["Робот"] -->|"POST + X-RPA-AI-Token"| W["Webhook"]
    W --> I["ValidateInput"] --> P["ReadPrompt / ReadSchema<br/>Data/AiFiles"]
    P --> B["BuildBionicRequest"] --> M["CallBionic<br/>модель из ассета, 30 с"]
    M --> V{"ValidateModelOutput"}
    V -->|да| OK["200 + result"]
    V -->|"нет, 1-я попытка"| M
    V -->|"нет, 2-я попытка"| E["422"]
```

## Вход, выход, параметры

### Что робот отправляет и получает

| Параметр | Значение |
|---|---|
| Production-вебхук | `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` → `Ai.AiWebhookUrl` |
| Заголовок | `X-RPA-AI-Token: <ваш webhook key>` (Secret-ассет `n8nAsset`) |
| Вход (JSON) | `transactionReference`, `modelId`, `emailSubject`, `emailBody`, `currentCustomer`, `existingUpdateRequest` |
| Ответ | `{"status":"OK","attempts":1,"result":{"decision":"UPDATE","customerId":"<C-ID>","changes":[…],"reason":"…"}}` |
| Промпт и схема | `Data/AiFiles` — монтируются в контейнер только для чтения, перемещать нельзя |

### Переменные контейнера

| Переменная `docker-compose.yml` | Смысл |
|---|---|
| `BIONIC_BASE_URL` | адрес OpenAI-совместимого сервера моделей, пример `http://host.docker.internal:1234/v1` |
| `AI_FILES_DIR` | `/data/ai-files` — где в контейнере лежат промпт и схема |
| Таймаут `CallBionic` | 30 с на попытку, не увеличивать |

Модель задаётся не в Docker: робот присылает значение ассета `AiIdAsset` в поле `modelId`.
Смена модели — смена ассета, без перезапуска контейнера.

### Бюджет времени на один вызов ИИ

```mermaid
gantt
    dateFormat HH:mm:ss
    axisFormat %M:%S
    title Сколько робот готов ждать ответ ИИ

    section n8n
    CallBionic — попытка 1                :a1, 00:00:00, 30s
    CallBionic — попытка 2                 :a2, 00:00:30, 30s
    section Робот
    Таймаут вебхука 90 с                   :done, w1, 00:00:00, 90s
```

Две неудачные попытки модели подряд — это `422` и бизнес-исключение «Сервис анализа не получил корректный
ответ модели: `<код>`» — письмо помечается прочитанным и не повторяется.

## Коды ответов

| Код | Причина | Реакция робота |
|---|---|---|
| **200** | успех | проверка ответа |
| **400** | неверный запрос, например `INPUT_MODEL_ID` | системное исключение |
| **403** | неверный `X-RPA-AI-Token` | системное исключение |
| **422** | модель дважды дала неверный ответ | бизнес-исключение |
| **500** | не прочитаны промпт или схема | системное исключение |
| **502 / 504** | модель недоступна или не загружена | системное исключение → `lms load <id модели> -y` |
| **503** | n8n остановлен | системное исключение |

Тестовый `/webhook-test/...` отвечает `404`, пока в редакторе не нажата «Listen for test event»;
в журнале робота это `Сервис анализа писем недоступен…, HTTP=404`.

Проверка адреса и токена (PowerShell):

```powershell
$url   = 'http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>'
$token = '<ваш webhook key>'
# без заголовка → 403
try { Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json' -Body '{}' } catch { $_.Exception.Response.StatusCode.value__ }
# с заголовком → 200 или 400 (уже не 403)
try { Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json' -Body '{}' -Headers @{ 'X-RPA-AI-Token' = $token } } catch { $_.Exception.Response.StatusCode.value__ }
```

## Файлы

| Что | Где |
|---|---|
| Workflow | [`n8n/mail-ai-analysis/workflow.json`](../n8n/mail-ai-analysis/workflow.json) |
| Запуск, бэкап, ротация токена | [n8n/README.md](../n8n/README.md) |
| Промпт и JSON-схема ответа | [`Data/AiFiles`](../Data/AiFiles) |

## См. также

- [README проекта](../README.md) · [Как работает робот](HowItWorks.md) · [Baserow](Baserow.md)
