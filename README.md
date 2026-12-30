# Робот актуализации данных клиентов

![UiPath](https://img.shields.io/badge/UiPath-Studio%2026.10-fa4616)
![.NET](https://img.shields.io/badge/.NET-10-512bd4)
![n8n](https://img.shields.io/badge/n8n-3.7.6-ea4b71)
![LLM](https://img.shields.io/badge/LLM-локальная%20модель-0f9d58)

Письмо клиента → ИИ предлагает изменения → заявка в Baserow → **одобрение оператором** → карточка обновлена.

UiPath Studio 26.10 · Windows · .NET 10 · REFramework (C#) · IMAP/SMTP (MailKit) · Baserow REST · n8n 3.7.6 в Docker → локальная LLM

> [!IMPORTANT]
> Параметры окружения задаёт пользователь: база и таблицы Baserow, почтовый ящик, адрес n8n, токены, идентификатор модели.
> В репозитории значения не приводятся: используются плейсхолдеры `<...>` и раздел [Параметры окружения](#параметры-окружения).

```mermaid
flowchart LR
    M["Письмо клиента"] -->|IMAP| R["Робот"]
    R -->|"webhook + X-RPA-AI-Token"| N["n8n<br/>(адрес из Config)"]
    N --> L["Локальная LLM<br/>(id из ассета)"]
    L --> N
    N -->|"JSON изменения"| R
    R -->|"заявка PendingApproval"| B[("Baserow<br/>UpdateRequests")]
    B -->|"оператор: Approved"| R2["Повторный запуск робота"]
    R2 --> C[("Baserow<br/>Customers")]
```

---

## Быстрый старт

| # | Шаг |
|---|---|
| 1 | **n8n**: `cd n8n && docker compose up -d` → [первый запуск](n8n/README.md#первый-запуск-с-нуля) |
| 2 | **Модель**: загрузить заранее (`lms load <id модели> -y`) — иначе `HTTP=502` |
| 3 | **Baserow**: база с таблицами `Customers` и `UpdateRequests`; идентификаторы — в конфиг, токен — в ассет ([подробно](Docs/Baserow.md)) |
| 4 | **UiPath**: `uip login` под лицензией Studio, ассеты — [список](Docs/HowItWorks.md#настройка) |
| 5 | **Письмо** — [тестовое](Docs/README-TestMails.md) или из почтового ящика, **запуск** — `Main.xaml` |

`Ai.AiWebhookUrl` — production-адрес `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>`; `/webhook-test/...` даёт `404`.
Робот завершает процессы из `Settings.listProcesses` (по умолчанию Chrome) на старте и в конце.

---

## Параметры окружения

| Что | Где |
|---|---|
| Адрес Baserow API | `Baserow.BaserowBaseUrl` — `https://api.baserow.io` или `https://<ваш-домен>` |
| Таблицы `Customers`, `UpdateRequests` | `Baserow.CustomersTableId`, `Baserow.RequestsTableId` |
| Поля `customerId`, `transactionReference` | `Baserow.CustomerIdFieldId`, `Baserow.TransactionReferenceFieldId` |
| Токен Baserow | Secret-ассет `BaserowApiAsset` |
| IMAP: хост, порт, шифрование | ассеты `ImapHostAsset`, `ImapPortAsset`, `ImapSecurityAsset` |
| Почта: логин, пароль приложения | Credential `IMAPCredential` |
| Адрес вебхука n8n | `Ai.AiWebhookUrl` — `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` |
| Webhook key | ассет `n8nAsset` = credential `RPA Mail AI Header Auth` в n8n |
| Id модели | Secret-ассет `AiIdAsset` |
| Папка Orchestrator с ассетами | `Settings.OrchestratorQueueFolder` (пусто — папка процесса) |

Ключи `Data\Config.json` → секции `Baserow` и `Ai`; имена ассетов — секция `Assets`.

---

## Примеры результатов

Скриншоты приведены для примера; адреса, идентификаторы таблиц и данные зависят от окружения.
Одобрение: `UpdateRequests` → `status = Approved` → запустить робота ещё раз ([подробнее](Docs/Baserow.md#применение-заявки)).

<table>
<tr>
<td width="50%"><b>1. Письмо клиента</b><br/><img src="Docs/img/mail-update.png"/></td>
<td width="50%"><b>2. Карточка клиента</b><br/><img src="Docs/img/baserow-customers.png"/></td>
</tr>
<tr>
<td><b>3. Заявка на изменение</b><br/><img src="Docs/img/baserow-requests.png"/></td>
<td><b>4. Журнал запуска</b><br/><img src="Docs/img/robot-log.png"/></td>
</tr>
</table>

---

## Документация

| Раздел | Что внутри |
|---|---|
| [Как работает робот](Docs/HowItWorks.md) | состояния, проверки ИИ, папки IMAP, повторы, настройка |
| [Тестовые письма](Docs/README-TestMails.md) | скрипты и ручная отправка |
| [Baserow](Docs/Baserow.md) | структура таблиц, статусы, применение заявки |
| [n8n](Docs/n8n.md) | вебхук и коды ответов |
| [n8n: эксплуатация](n8n/README.md) | запуск, бэкап, ротация токена, правила |
| [ТЗ](Docs/TZ.md) · [REFramework](Framework/AGENTS.md) | требования · гид по фреймворку |

---

## Диагностика

| Симптом | Решение |
|---|---|
| `HTTP=503` | n8n не запущен → `docker compose up -d` |
| `HTTP=404` | в `Ai.AiWebhookUrl` тестовый `/webhook-test/...` → production-адрес |
| `HTTP=403` | `n8nAsset` ≠ credential `RPA Mail AI Header Auth` → [ротация](n8n/README.md#ротация-токена) |
| `HTTP=502` / `504` | модель не загружена → `lms load <id модели> -y` |
| `HTTP=400` `INPUT_MODEL_ID`, `502: BIONIC_HTTP_4xx` | неверный `AiIdAsset` — сверить id модели |
| `HTTP=401/403` от Baserow, `Запрос к Baserow не выполнен` | токен `BaserowApiAsset` и id таблиц/полей в конфиге |
| `Идентификатор клиента не найден`, `Некорректная карточка…` | нужен один `C-10025`, отправитель = `authorizedSender` |
| `No Studio licence`, `Asset name: …` | `uip login`, папка из `Settings.OrchestratorQueueFolder` |

Ошибки — в `Exceptions\BusinessEx` и `Exceptions\SystemEx`; повторы — [HowItWorks](Docs/HowItWorks.md#исключения-и-повторы).

---

## Структура репозитория

```text
Main.xaml          State Machine (REFramework)
Data/Config.json   id таблиц, имена полей, тексты, адрес вебхука
Data/AiFiles/      промпт и JSON-схема (монтируются в n8n)
Framework/         Init, GetTransactionData, Process, ExceptionHandling, End
Docs/  n8n/        документация и утилиты · docker-compose.yml, workflow.json
```

Секретов в репозитории нет: токены, пароли и id модели — в ассетах Orchestrator.

