# n8n: конвейер обработки запроса

> n8n — посредник между роботом и локальной моделью. В Baserow он не пишет и токена Baserow не видит.

> [!IMPORTANT]
> **Адрес, порт, путь вебхука и токен задаёт пользователь.** В документации они приведены плейсхолдерами
> `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` и `<ваш webhook key>`.
> Значения по умолчанию из репозитория (`docker-compose.yml` + `workflow.json`):
> порт `5678`, путь `mail-ai-analysis`, заголовок `X-RPA-AI-Token`. Поменяли — поправьте
> `Ai.AiWebhookUrl` в `Data\Config.json` и ассет `n8nAsset`.

```mermaid
flowchart LR
    R["Робот"] -- "POST + X-RPA-AI-Token" --> W["Webhook<br/>(путь из Config)"]
    W --> I["1. ValidateInput<br/>проверка входа"]
    I --> F["2. ReadPrompt / 2b. ReadSchema<br/>Data/AiFiles"]
    F --> B["5. BuildBionicRequest<br/>model = modelId"]
    B --> M["6. CallBionic<br/>модель из ассета, таймаут 30 с"]
    M --> V{"7. ValidateModelOutput<br/>ответ по правилам?"}
    V -- да --> OK["200 + result"]
    V -- "нет, 1-я попытка" --> M
    V -- "нет, 2-я попытка" --> E["422"]
```

```mermaid
sequenceDiagram
    autonumber
    participant R as Робот
    participant N as n8n (Webhook)
    participant FS as Data/AiFiles
    participant L as Локальная LLM

    R->>N: POST вебхук (transactionReference, modelId, письмо, карточка)
    N->>N: проверка заголовка X-RPA-AI-Token
    N->>FS: AgentPrompt.txt, AgentResponseSchema.json
    N->>L: chat/completions (model = modelId, json_schema)
    L-->>N: JSON ответа
    N->>N: проверка по правилам
    alt ответ валиден
        N-->>R: 200 {"status":"OK","attempts":1,"result":{...}}
    else невалиден
        N->>L: повтор с FORMAT_FIX
        L-->>N: JSON ответа
        N-->>R: 200 (attempts=2) или 422
    end
```

---

## Вход, выход и параметры

| Параметр | Значение |
|---|---|
| Production-вебхук | `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` — подставляется в `Data\Config.json` → `Ai.AiWebhookUrl` |
| Редактор n8n | `http://<адрес-n8n>:<порт>` (порт по умолчанию в репозитории — `5678`) |
| Заголовок входа | `X-RPA-AI-Token: <ваш webhook key>` (значение — Secret-ассет `n8nAsset`) |
| Вход (JSON) | `transactionReference`, `modelId`, `emailSubject`, `emailBody`, `currentCustomer`, `existingUpdateRequest` |
| Ответ | `{"status":"OK","attempts":1,"result":{"decision":"UPDATE","customerId":"<C-ID>","changes":[…],"reason":"…"}}` |
| Промпт и схема | `Data/AiFiles`, монтируется в контейнер только для чтения (`../Data/AiFiles` в `n8n/docker-compose.yml`) — перемещать нельзя |

```mermaid
flowchart LR
    subgraph Env["Переменные контейнера (n8n/docker-compose.yml)"]
        E1["BIONIC_BASE_URL<br/>адрес сервера моделей"]
        E2["AI_FILES_DIR<br/>/data/ai-files (промпт и схема)"]
        E3["порт 127.0.0.1:5678<br/>наружу не открыт"]
    end
    Env --> W["Workflow RPA – Mail AI Analysis"]
```

| Переменная | Смысл | Значение |
|---|---|---|
| `BIONIC_BASE_URL` | Адрес OpenAI-совместимого сервера моделей | `http://host.docker.internal:1234/v1` — пример, указывается адрес сервера моделей |
| `AI_FILES_DIR` | Где в контейнере лежат промпт и схема | `/data/ai-files` |
| Таймаут ноды `6. CallBionic` | 30 с на попытку | не увеличивать |

> [!NOTE]
> Модель задаётся не в Docker, а в теле запроса: робот присылает значение ассета `AiIdAsset`
> в поле `modelId`, а `5. BuildBionicRequest` подставляет его в `model`. Поэтому смена модели —
> это смена значения ассета, без перезапуска контейнера.

Тестовый `/webhook-test/...` отвечает `404`, пока в редакторе открыт workflow и нажата «Listen for test event»;
в журнале робота это `Сервис анализа писем недоступен…, HTTP=404`. Содержимое выполнений n8n не сохраняется.

---

## Коды ответов

```mermaid
flowchart TD
    Q["POST вебхук"] --> A{"Заголовок<br/>X-RPA-AI-Token верный?"}
    A -- нет --> C403["403<br/>Системное исключение"]
    A -- да --> B{"Вход корректный?"}
    B -- нет --> C400["400<br/>INPUT_… → системное"]
    B -- да --> F{"Промпт и схема<br/>прочитаны?"}
    F -- нет --> C500["500<br/>Системное исключение"]
    F -- да --> M{"Модель ответила<br/>за 30 с?"}
    M -- нет --> C502["502 / 504<br/>Системное исключение"]
    M -- да --> V{"Ответ по правилам<br/>с 2 попыток?"}
    V -- да --> C200["200 → робот проверяет ответ"]
    V -- нет --> C422["422<br/>Бизнес-исключение"]
```

| Код | Причина | Реакция робота |
|---|---|---|
| **200** | Успех | Проверка ответа |
| **400** | Неверный запрос, например `INPUT_MODEL_ID` — `modelId` отсутствует или неверного формата | Системное исключение |
| **403** | Неверный токен (`X-RPA-AI-Token` ≠ значение credential в n8n) | Системное исключение |
| **422** | Модель дважды дала неверный ответ | Бизнес-исключение |
| **500** | Не прочитаны промпт или схема | Системное исключение |
| **502 / 504** | Модель недоступна или не загружена (не ответила за 30 с) | Системное исключение → `lms load <id вашей модели> -y` |
| **503** | n8n остановлен | Системное исключение |

**Проверка адреса и токена** (PowerShell):

```powershell
$url   = 'http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>'
$token = '<ваш webhook key>'
# без заголовка → 403
try { Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json' -Body '{}' } catch { $_.Exception.Response.StatusCode.value__ }
# с заголовком → 200 или 400 (уже не 403)
try { Invoke-WebRequest -Uri $url -Method Post -ContentType 'application/json' -Body '{}' -Headers @{ 'X-RPA-AI-Token' = $token } } catch { $_.Exception.Response.StatusCode.value__ }
```

---

## Файлы и эксплуатация

| Что | Где |
|---|---|
| Workflow | [`n8n/mail-ai-analysis/workflow.json`](../n8n/mail-ai-analysis/workflow.json) |
| Запуск, бэкап, обновление, ротация токена | [n8n/README.md](../n8n/README.md) |
| Промпт и JSON-схема ответа | [`Data/AiFiles`](../Data/AiFiles) |

---

## См. также

- [README проекта](../README.md)
- [Как работает робот](HowItWorks.md)
- [Baserow: статусы заявок](Baserow.md)

