# Робот актуализации данных клиентов

![UiPath](https://img.shields.io/badge/UiPath-Studio%2026.10-fa4616)
![.NET](https://img.shields.io/badge/.NET-10-512bd4)
![n8n](https://img.shields.io/badge/n8n-3.7.6-ea4b71)
![LLM](https://img.shields.io/badge/LLM-локальная%20модель-0f9d58)

Письмо клиента → ИИ предлагает изменения → заявка в Baserow → **одобрение оператором** → карточка обновлена.

UiPath Studio 26.10 · Windows · REFramework (C#) · IMAP/SMTP (MailKit) · Baserow REST · n8n в Docker → локальная LLM

> [!IMPORTANT]
> Базу Baserow, почтовый ящик, адрес n8n, токены и id модели задаёт пользователь: в репозитории только
> плейсхолдеры `<...>` → [Параметры окружения](#параметры-окружения).

## Содержание

- [Как это работает](#как-это-работает)
- [Быстрый старт](#быстрый-старт)
- [Параметры окружения](#параметры-окружения)
- [Примеры результатов](#примеры-результатов)
- [Показатели RPA](#показатели-rpa)
- [Документация](#документация)
- [Диагностика](#диагностика)
- [Структура репозитория](#структура-репозитория)

## Как это работает

```mermaid
flowchart LR
    M["Письмо (IMAP)"] --> R["Робот"]
    R -->|"webhook"| N["n8n"] --> L["Локальная LLM"]
    L --> N --> R
    R -->|"заявка PendingApproval"| B[("Baserow: UpdateRequests")]
    B -->|"оператор: Approved"| R2["повторный запуск"] --> C[("Baserow: Customers")]
```

```mermaid
sequenceDiagram
    autonumber
    participant K as Клиент
    participant M as Почтовый ящик (IMAP)
    participant R as Робот (UiPath)
    participant B as Baserow
    participant N as n8n
    participant L as Локальная LLM
    participant O as Оператор

    K->>M: письмо с одним C-…
    R->>M: непрочитанные письма из INBOX и папок статусов
    R->>B: GET Customers — карточка и version
    R->>B: GET UpdateRequests — заявка по transactionReference
    R->>N: POST webhook + X-RPA-AI-Token
    N->>L: промпт и JSON-схема из Data/AiFiles
    L-->>N: decision и changes
    N-->>R: 200 + проверенный ответ
    R->>B: POST UpdateRequests — статус PendingApproval
    R->>M: письмо прочитано и перенесено в PendingApproval
    O->>B: status = Approved
    R->>B: PATCH Customers — version + 1, статус Applied
    R->>M: письмо перенесено в Applied
```

```mermaid
timeline
    title Жизненный цикл письма и заявки
    INBOX : письмо непрочитано : робот берёт транзакцию
    PendingApproval : ИИ предложил UPDATE : заявка создана, ждёт оператора
    Approved : оператор одобрил в Baserow : письмо снова непрочитано
    Applied : карточка обновлена : version + 1, письмо в папке Applied
```

> Одна транзакция — одно письмо. ИИ только предлагает изменения, применяет их робот и только после
> одобрения оператором. Подробно — [Как работает робот](Docs/HowItWorks.md).

## Быстрый старт

| # | Шаг |
|---|---|
| 1 | **n8n**: `cd n8n && docker compose up -d` → [первый запуск](n8n/README.md#первый-запуск) |
| 2 | **Модель**: загрузить заранее — `lms load <id модели> -y`, иначе `HTTP=502` |
| 3 | **Baserow**: база с таблицами `Customers` и `UpdateRequests`, id — в конфиг, токен — в ассет ([подробно](Docs/Baserow.md)) |
| 4 | **UiPath**: `uip login`, ассеты Orchestrator ([список](Docs/HowItWorks.md#настройка)) |
| 5 | **Письмо** ([тестовое](Docs/README-TestMails.md) или из ящика) и **запуск** `Main.xaml` |

## Параметры окружения

| Что | Где |
|---|---|
| Адрес Baserow API | `Baserow.BaserowBaseUrl` — `https://api.baserow.io` или `https://<ваш-домен>` |
| Таблицы и поля-фильтры | `Baserow.CustomersTableId`, `RequestsTableId`, `CustomerIdFieldId`, `TransactionReferenceFieldId` |
| Токен Baserow | Secret-ассет `BaserowApiAsset` |
| IMAP: хост, порт, шифрование | ассеты `ImapHostAsset`, `ImapPortAsset`, `ImapSecurityAsset` |
| Почта: логин, пароль приложения | Credential `IMAPCredential` |
| Адрес вебхука n8n | `Ai.AiWebhookUrl` — `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` |
| Webhook key | ассет `n8nAsset` = credential `RPA Mail AI Header Auth` в n8n |
| Id модели | Secret-ассет `AiIdAsset` |
| Папка Orchestrator с ассетами | `Settings.OrchestratorQueueFolder` (пусто — папка процесса) |

Ключи — в `Data\Config.json` (секции `Baserow`, `Ai`, `Assets`); секретов в репозитории нет.

## Примеры результатов

Скриншоты для примера; адреса, id таблиц и данные зависят от окружения.
Одобрение: `UpdateRequests` → `status = Approved` → повторный запуск робота.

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

## Показатели RPA

Метрика результата — **среднее время выполнения процесса** (Average Handling Time, AHT): сколько в среднем
занимает одна транзакция (одно письмо) и весь прогон. Замер — по прогону тестового набора писем
([10 сценариев](Docs/README-TestMails.md#тестовые-случаи)).

| Показатель | Значение |
|---|---|
| **Среднее время выполнения процесса — транзакция (AHT)** | **~15 с** на письмо (из них ~10 с — ответ модели) |
| **Среднее время выполнения процесса — полный прогон** | **~2,5 мин** на 10 писем |
| Писем за один прогон | до `Imap.MailLimit` = 50 |
| Повторов транзакции внутри прогона | `MaxRetryNumber` = 0 |
| Остановка задания | 2 системных ошибки подряд (`MaxConsecutiveSystemExceptions`) |
| Бюджет времени на транзакцию | вебхук 90 с (`Ai.AiWebhookTimeoutMs`), модель 2 × 30 с, Baserow 60 с (`HttpTimeoutSeconds`) |

`AHT = Σ времени транзакций / число транзакций`; письма без заявки (`NO_CHANGE`, `REJECT`, `MANUAL_REVIEW`)
обрабатываются за то же время — ИИ вызывается в любом случае.

```mermaid
gantt
    dateFormat HH:mm:ss
    axisFormat %M:%S
    title Одна транзакция — письмо превращается в заявку (~15 с)

    section Письмо
    IMAP — поиск непрочитанного письма               :done, t0, 00:00:00, 2s
    section Baserow
    GET карточка клиента и существующая заявка       :t1, 00:00:02, 2s
    section ИИ
    n8n → локальная модель → проверка ответа         :t2, 00:00:04, 10s
    section Заявка
    POST UpdateRequests и перенос письма в папку     :t3, 00:00:14, 2s
```

```mermaid
pie showData
    title Из чего состоят 15 с транзакции
    "Ответ локальной модели через n8n" : 10
    "Baserow: карточка, заявка, статусы" : 2
    "IMAP: чтение и перенос письма" : 2
    "Логи и проверки робота" : 1
```

**Как замерить самому:** журнал робота — интервал между «Взятие элемента транзакции» и
«Успешно выполнена транзакция»; в журнале же есть `attempts=` и `HTTP=` для оценки времени ИИ.

## Документация

| Раздел | Что внутри |
|---|---|
| [Как работает робот](Docs/HowItWorks.md) | состояния, проверки ИИ, папки IMAP, повторы, настройка |
| [ТЗ](Docs/TZ.md) | требования и модель данных |
| [Baserow](Docs/Baserow.md) | таблицы, статусы, применение заявки |
| [n8n](Docs/n8n.md) | вебхук и коды ответов |
| [n8n: эксплуатация](n8n/README.md) | запуск, бэкап, ротация токена |
| [Тестовые письма](Docs/README-TestMails.md) | скрипты и ручная отправка |

## Диагностика

| Ошибка | Решение |
|---|---|
| `HTTP=503` | n8n не запущен → `docker compose up -d` |
| `HTTP=404` | в `Ai.AiWebhookUrl` тестовый `/webhook-test/...` → production-адрес |
| `HTTP=403` | `n8nAsset` ≠ credential `RPA Mail AI Header Auth` → [ротация](n8n/README.md#ротация-токена) |
| `HTTP=502 / 504` | модель не загружена → `lms load <id модели> -y` |
| `HTTP=400` `INPUT_MODEL_ID` | неверный `AiIdAsset` — сверить id модели |
| `HTTP=401/403` от Baserow | токен `BaserowApiAsset` и id таблиц/полей в конфиге |
| `Идентификатор клиента не найден` | в письме нет одного `C-…` или отправитель ≠ `authorizedSender` |
| `No Studio licence`, `Asset name: …` | `uip login`, папка из `Settings.OrchestratorQueueFolder` |

Ошибки — в `Exceptions\BusinessEx` и `Exceptions\SystemEx`; повторы — [HowItWorks](Docs/HowItWorks.md#исключения-и-повторы).

## Структура репозитория

```text
Main.xaml          State Machine (REFramework)
Data/Config.json   id таблиц, имена полей, тексты, адрес вебхука
Data/AiFiles/      промпт и JSON-схема (монтируются в n8n)
Framework/         Init, GetTransactionData, Process, ExceptionHandling, End
Docs/  n8n/        документация, утилиты, docker-compose.yml, workflow.json
```
