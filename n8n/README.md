# n8n (Mail AI)

Посредник между роботом и локальной моделью: принимает вебхук робота, проверяет вход, читает промпт и
JSON-схему из `../Data/AiFiles` и возвращает проверенный ответ модели.
Устройство конвейера и коды ответов — в [../Docs/n8n.md](../Docs/n8n.md).

> [!IMPORTANT]
> Адрес n8n, путь вебхука, webhook key и id модели задаёт пользователь: `http://<адрес-n8n>:<порт>`,
> `<путь-вебхука>`, `<ваш webhook key>`, `<id вашей модели>`. По умолчанию в репозитории — порт `5678`,
> путь `mail-ai-analysis`.

## Состав

| Что | Где / что это |
|---|---|
| `docker-compose.yml` | контейнер `docker.n8n.io/n8nio/n8n:3.7.6`, порт `127.0.0.1:5678` |
| `mail-ai-analysis/workflow.json` | экспорт workflow `RPA – Mail AI Analysis (Bionic)` |
| `nightly-restart.ps1` | ночной перезапуск контейнера (при старте выполняется `VACUUM`) |
| Том `n8n_data` | БД, ключ шифрования, учётки, credential, журналы |
| `%USERPROFILE%\Backups\n8n` | копии тома и лог перезапуска — содержат секреты, в репозиторий не класть |

Промпт и схема монтируются в контейнер относительным путём `../Data/AiFiles` только для чтения —
папку не перемещать и не удалять.

## Первый запуск

| # | Шаг |
|---|---|
| 1 | Создать том: `docker volume create n8n_data` |
| 2 | Из папки `n8n`: `docker compose up -d`; редактор — `http://<адрес-n8n>:<порт>` |
| 3 | Импорт workflow: *Workflows → … → Import from File* → `mail-ai-analysis/workflow.json` |
| 4 | Credential *Header Auth* `RPA Mail AI Header Auth`: заголовок `X-RPA-AI-Token` = `<ваш webhook key>` (то же значение, что в ассете `n8nAsset`) |
| 5 | Включить *Active*: робот обращается только к production-адресу `/webhook/...` |
| 6 | Смоук: без токена `403`, с токеном `200` (или `400` на пустом теле) |

Модель — ассет `AiIdAsset` в Orchestrator: `<id вашей модели>` в локальном сервере моделей.

## Запуск и обслуживание

- Запуск: `docker compose up -d` из папки `n8n`. Том объявлен `external` — `docker compose down -v` его не удаляет.
- `DB_SQLITE_VACUUM_ON_STARTUP=true` и задача планировщика `n8n-nightly-restart` (03:00, `nightly-restart.ps1`).

Резервная копия:

```powershell
docker stop n8n
docker run --rm --entrypoint sh -v n8n_data:/data:ro -v "$env:USERPROFILE\Backups\n8n:/backup" docker.n8n.io/n8nio/n8n:3.7.6 -c "tar -czf /backup/n8n_data-manual.tar.gz -C /data ."
docker start n8n
```

Обновление: бэкап → тег и digest в `docker-compose.yml` → `docker compose pull; docker compose up -d` → смоук.
Откат версии — только из бэкапа: миграции БД назад не откатываются.

## Ротация токена

Заголовок `X-RPA-AI-Token`: обновить **два** места, иначе робот получит `403`.

| # | Где | Что сделать |
|---|---|---|
| 1 | n8n | Credential `rpaMailAiHeaderAuth`: `X-RPA-AI-Token` = `<ваш новый webhook key>` |
| 2 | Orchestrator | Secret-ассет `n8nAsset` = то же значение |

Проверка: запрос без токена даёт `403`, с новым токеном — `200`.

## Правила

| Что | Как |
|---|---|
| Workflow | править в UI n8n, затем экспорт в `mail-ai-analysis/workflow.json` |
| Id модели | `^[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}$`; пусто или неверно → 400 `INPUT_MODEL_ID`, нет модели → 502 |
| Смена модели | ассет `AiIdAsset` — перезапуск контейнера не нужен |
| Таймаут | `6. CallBionic` 30 с на попытку, не увеличивать; модель грузить заранее `lms load <id модели> -y` |
| `BIONIC_BASE_URL` | адрес сервера моделей, пример `http://host.docker.internal:1234/v1` |

## См. также

- [README проекта](../README.md) · [Как работает n8n](../Docs/n8n.md) · [Как работает робот](../Docs/HowItWorks.md)
