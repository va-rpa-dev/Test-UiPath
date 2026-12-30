# n8n (Mail AI)

Посредник между роботом и локальной моделью: принимает вебхук робота, проверяет вход,
читает промпт и JSON-схему из `../Data/AiFiles` и возвращает проверенный ответ модели.
Устройство конвейера и коды ответов — в [../Docs/n8n.md](../Docs/n8n.md).

> [!IMPORTANT]
> Адрес n8n, путь вебхука, webhook key и идентификатор модели задаёт пользователь. Ниже — плейсхолдеры:
> `http://<адрес-n8n>:<порт>`, `<путь-вебхука>`, `<ваш webhook key>`, `<id вашей модели>`.
> Значения из репозитория по умолчанию — порт `5678`, путь `mail-ai-analysis`.

```mermaid
flowchart LR
    R["Робот<br/>Ai.AiWebhookUrl"] --> W["Webhook<br/>заголовок X-RPA-AI-Token"]
    W --> V["Проверка входа"]
    V --> F["Промпт + схема<br/>Data/AiFiles"]
    F --> L["Локальная LLM<br/>BIONIC_BASE_URL"]
    L --> V2["Проверка ответа"]
    V2 --> R
```

---

## Состав

| Что | Где / что это |
|---|---|
| `docker-compose.yml` | Конфигурация контейнера (`docker.n8n.io/n8nio/n8n:3.7.6`, порт `127.0.0.1:5678`) |
| `mail-ai-analysis/workflow.json` | Экспорт workflow `RPA – Mail AI Analysis (Bionic)` |
| `nightly-restart.ps1` | Ночной перезапуск контейнера (при старте выполняется `VACUUM`) |
| Docker-том `n8n_data` | БД, ключ шифрования (`config`), учётки, credential, журналы |
| `%USERPROFILE%\Backups\n8n` | Копии тома и лог перезапуска. Содержат ключ и credential — в репозиторий не класть |

Промпт и схема подключаются к контейнеру относительным путём `../Data/AiFiles` (то есть
`TestUiPath\Data\AiFiles`) только для чтения — папку не перемещать и не удалять.

```mermaid
flowchart LR
    subgraph Host["Рабочая станция"]
        D["Data/AiFiles<br/>(промпт, схема)"] -->|":ro монтирование"| C["Контейнер n8n"]
        C -->|"127.0.0.1:5678"| B["Браузер: редактор n8n"]
        C -->|"BIONIC_BASE_URL"| M["Сервер моделей<br/>(например :1234)"]
        R["Робот"] -->|"вебхук"| C
    end
```

---

## Первый запуск с нуля

```mermaid
flowchart TD
    A["1. docker volume create n8n_data"] --> B["2. docker compose up -d"]
    B --> C["3. Импорт workflow.json"]
    C --> D["4. Credential: Header Auth<br/>X-RPA-AI-Token = webhook key"]
    D --> E["5. Включить Active"]
    E --> F["6. Смоук: без токена 403,<br/>с токеном 200"]
```

| # | Шаг |
|---|---|
| 1 | Создайте внешний том (один раз): `docker volume create n8n_data` |
| 2 | Запустите контейнер из папки `n8n`: `docker compose up -d`; редактор — `http://<адрес-n8n>:<порт>` (порт по умолчанию в `docker-compose.yml` — `5678`, слушает `127.0.0.1`) |
| 3 | Импортируйте workflow: в редакторе *Workflows → … → Import from File*, файл `mail-ai-analysis/workflow.json` |
| 4 | Создайте credential типа *Header Auth* с именем `RPA Mail AI Header Auth` (идентификатор `rpaMailAiHeaderAuth`): имя заголовка — `X-RPA-AI-Token`, значение — `<ваш webhook key>` (то же значение, что в Secret-ассете `n8nAsset` Orchestrator). Если n8n не сопоставил credential при импорте, выберите его в ноде `Webhook` |
| 5 | Включите переключатель *Active*. Робот обращается только к production-адресу `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>`; тестовый `/webhook-test/...` отвечает `404`, пока в редакторе не нажата кнопка *Listen for test event* |
| 6 | Проверьте: запрос без заголовка даёт `403`, с правильным токеном — `200` (или `400` на пустом теле) |

Ассет `AiIdAsset` в Orchestrator — `<id вашей модели>` в локальном сервере моделей. Модель выбирает пользователь:
подойдёт любая, поддерживаемая сервером моделей и отвечающая по JSON-схеме.

---

## Запуск

Из папки `n8n`: `docker compose up -d`.
Том объявлен `external`: `docker compose down -v` его не удаляет — не удаляйте и не переименовывайте том вручную.

```mermaid
flowchart LR
    S["docker compose up -d"] --> R["контейнер n8n<br/>restart: unless-stopped"]
    R --> P["порт 127.0.0.1:5678"]
    R --> V["том n8n_data (external)"]
    R --> A["../Data/AiFiles :ro"]
```

---

## Резервное копирование

```mermaid
flowchart TD
    A["docker stop n8n"] --> B["docker run --rm … tar -czf<br/>n8n_data → бэкап"]
    B --> C["docker start n8n"]
    C --> D["архив в %USERPROFILE%/Backups/n8n"]
```

```powershell
docker stop n8n
docker run --rm --entrypoint sh -v n8n_data:/data:ro -v "$env:USERPROFILE\Backups\n8n:/backup" docker.n8n.io/n8nio/n8n:3.7.6 -c "tar -czf /backup/n8n_data-manual.tar.gz -C /data ."
docker start n8n
```

Восстановление: остановить n8n, очистить том, распаковать архив в него, запустить.

---

## Обновление

| # | Шаг |
|---|---|
| 1 | Сделать бэкап |
| 2 | Поменять тег и digest в `docker-compose.yml` |
| 3 | `docker compose pull; docker compose up -d` |
| 4 | Прогнать смоук |

> [!WARNING]
> Для отката версии нужно восстановить бэкап: миграции БД назад не откатываются.

---

## Обслуживание базы данных

`DB_SQLITE_VACUUM_ON_STARTUP=true` и задача планировщика `n8n-nightly-restart` (03:00, `nightly-restart.ps1`).
Задача выполняется, пока пользователь вошёл в систему и запущен Docker Desktop.

---

## Ротация токена

Заголовок `X-RPA-AI-Token`. Одной операцией обновить **два** места — иначе робот получит `403`:

```mermaid
flowchart LR
    T["Новый webhook key"] --> C["credential rpaMailAiHeaderAuth<br/>в n8n"]
    T --> A["Secret-ассет n8nAsset<br/>в Orchestrator"]
    C --> OK["200"]
    A --> OK
    C -. "значения разошлись" .-> E["403"]
    A -. "значения разошлись" .-> E
```

| # | Где | Что сделать |
|---|---|---|
| 1 | n8n | Credential `rpaMailAiHeaderAuth`: заголовок `X-RPA-AI-Token` = `<ваш новый webhook key>` |
| 2 | Orchestrator | Secret-ассет `n8nAsset` = то же значение (имя перечислено в `..\Data\Config.json` → `Assets.Resources`, а `..\Framework\Process\Business\AnalyzeMailWithAI.xaml` подставляет его в заголовок `X-RPA-AI-Token`) |

Если ассет сменить нельзя, credential можно привести к значению ассета:
`n8n export:credentials --all --decrypted` → поправить `value` → `n8n import:credentials`.

Затем проверить: запрос без токена даёт `403`, с новым токеном `200`.

---

## Правила

| Что | Как |
|---|---|
| Workflow | править в UI n8n, затем экспорт в `mail-ai-analysis/workflow.json` |
| Id модели | `^[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}$`, пусто или неверно — 400 `INPUT_MODEL_ID`, нет модели — 502 |
| Смена модели | ассет `AiIdAsset`: робот шлёт его значение как `modelId`, перезапуск контейнера не нужен |
| Таймаут | `6. CallBionic` 30 с на попытку, не увеличивать; холодный старт — `lms load <id модели> -y` заранее |
| LM Studio | `reasoning_effort: "none"` не документирован: после обновления проверить пустой `reasoning_content` |
| `BIONIC_BASE_URL` | адрес сервера моделей, пример `http://host.docker.internal:1234/v1` |

---

## См. также

- [README проекта](../README.md)
- [Как работает n8n: коды ответов и реакция робота](../Docs/n8n.md)
- [Как работает робот](../Docs/HowItWorks.md)

