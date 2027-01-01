# Как работает робот

> **Одно письмо = одна транзакция.** ИИ только предлагает изменения — применяет их робот и только после одобрения оператором.

```mermaid
flowchart LR
    A["Письмо (IMAP)"] --> B["n8n: анализ письма (ИИ)"] --> C["Проверки робота"]
    C --> D["Заявка PendingApproval в Baserow"]
    D --> E{"Оператор: Approved?"}
    E -->|да| F["Робот применяет → Applied"]
    E -->|нет| G["Ожидание или отклонение"]
```

## Состояния `Main.xaml`

| Состояние | Что происходит |
|---|---|
| **Initialization** | читает `Data\Config.json` и ассеты, проверяет настройки, закрывает процессы из `listProcesses` |
| **Get Transaction Data** | один раз за прогон: `SyncMailFolders` синхронизирует папки и флаги писем со статусами заявок, затем читаются непрочитанные письма |
| **Process Transaction** | `Framework\Process\Process.xaml`: проверки, вызов ИИ, заявка или применение |
| **End Process** | закрытие приложений; при системных ошибках задание помечается `Faulted` |

```mermaid
stateDiagram-v2
    [*] --> Initialization
    Initialization --> GetTransactionData
    GetTransactionData --> ProcessTransaction: есть непрочитанное письмо
    GetTransactionData --> EndProcess: писем нет / ошибка
    ProcessTransaction --> GetTransactionData: Success / BusinessRuleException
    ProcessTransaction --> Initialization: системное исключение
    ProcessTransaction --> EndProcess: лимит системных ошибок
    EndProcess --> [*]
```

## Что проверяется

| Шаг | Проверка |
|---|---|
| Письмо | ровно один `customerId` по шаблону `\bC-\d{5,10}\b` |
| Карточка | одна запись в `Customers`, отправитель = `authorizedSender` |
| Ответ ИИ | решение `UPDATE` / `NO_CHANGE` / `MANUAL_REVIEW` / `REJECT`; поля только `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, без повторов |
| Значения | `oldValue` совпадает с карточкой, `evidence` — цитата из письма; форматы телефона и e-mail, значение реально меняется |
| Применение | `version` равна ожидаемой, старые значения на месте, дублей нет |

Решения `NO_CHANGE`, `REJECT`, `MANUAL_REVIEW` заявку не создают.

## Маршрут обработки письма

Маршрут выбирается по статусу уже существующей заявки (`DetermineRequestRoute`): `New`, `ResumeApproval`,
`ResumeApply`, `VerifyApplied`, `Conflict`.

```mermaid
flowchart TD
    M["Письмо с одним C-…"] --> Q{"Заявка по transactionReference уже есть?"}
    Q -->|нет| N["New — ИИ, проверки, маршрут решения"]
    Q -->|PendingApproval| PA["ResumeApproval — ждём оператора"]
    Q -->|Approved| RA["ResumeApply — применение"]
    Q -->|Applied| VA["VerifyApplied — сверка карточки"]
    Q -->|Conflict| CF["Conflict — бизнес-исключение"]
    N -->|UPDATE| S["SaveUpdateRequest → PendingApproval"]
    N -->|"NO_CHANGE / REJECT / MANUAL_REVIEW"| X["Заявка не создаётся, письмо прочитано"]
    RA -->|"version = ожидаемой"| AP["PATCH → version + 1 → Applied"]
    RA -->|"version = ожидаемой + 1"| APP["только Applied"]
    RA -->|иное| C2["Conflict"]
```

- `New` — ИИ вызывается один раз; по письму, где заявка уже есть, ИИ повторно не вызывается (п. 4 ТЗ).
- `ResumeApproval` — заявка ждёт решения оператора, письмо остаётся в папке `PendingApproval`.
- `ResumeApply` и `VerifyApplied` — применение и сверка, правила ниже.

## Применение одобренной заявки

| Состояние карточки | Действие |
|---|---|
| `version` = ожидаемой, старые значения на месте | PATCH карточки → `version + 1` → проверка → `Applied` |
| `version` = ожидаемая + 1, новые значения уже стоят | только `Applied` (восстановление после сбоя) |
| иное | `Conflict`, карточка не перезаписывается |

`requestId` = `REQ-` + 16 символов SHA-256 от `transactionReference` (`imap|<Message-ID>`).
Перед созданием заявка ищется по `transactionReference` — дубль не появляется.

## Папки почтового ящика (IMAP)

| Папка | Что в ней | Кто переносит письмо |
|---|---|---|
| `INBOX` | новые письма | — |
| `PendingApproval` | заявка ждёт решения оператора | робот после обработки письма |
| `Approved` | одобрена, ждёт применения; письмо непрочитано | робот по статусу заявки |
| `Applied` | изменения применены | робот после успешного применения |
| `Conflict` | карточка изменилась, применять нельзя | робот при конфликте |

- Имена папок — в `Data\Config.json` → `Imap`; недостающие папки робот создаёт сам.
- Очередь робота — непрочитанные письма в `INBOX`, `PendingApproval`, `Approved`, `Applied`; `Conflict` не читается.
- Письмо без заявки (`NO_CHANGE`, `REJECT`, `MANUAL_REVIEW`, ошибки данных) остаётся в `INBOX` и помечается прочитанным.
- `Reference = imap|<Message-ID>` не зависит от папки — заявка находится и после переноса.
- `SyncMailFolders` переносит письма по статусу и снимает «прочитано» с одобренных; письмо одобренной заявки не найдено → заявка в `Conflict`.

## Исключения и повторы

| Тип | Письмо | Последствия |
|---|---|---|
| Успех | прочитано, перенесено в папку статуса | — |
| Бизнес-исключение | прочитано, не повторяется | запись в `Exceptions\BusinessEx` |
| Системное исключение | остаётся непрочитанным, попадёт в следующий запуск | лог и скриншот в `Exceptions\SystemEx` |

- `MaxRetryNumber = 0` — внутри запуска транзакция не повторяется.
- 2 системных ошибки подряд (`MaxConsecutiveSystemExceptions`) — задание останавливается.

## Настройка

Все параметры и тексты — в `Data\Config.json`, секреты — в ассетах Orchestrator
(папка из `Settings.OrchestratorQueueFolder`, пусто — папка процесса).

| Ассет | Значение |
|---|---|
| `BaserowApiAsset` | токен Baserow (права read/create/update на обе таблицы) |
| `n8nAsset` | webhook key — значение заголовка `X-RPA-AI-Token` |
| `AiIdAsset` | id модели на локальном сервере моделей |
| `ImapHostAsset`, `ImapPortAsset`, `ImapSecurityAsset` | хост, порт (обычно `993`), шифрование (обычно `SslOnConnect`) |
| `IMAPCredential` | логин — адрес ящика, пароль — пароль приложения |

Состав ассетов задаёт секция `Assets` в `Data\Config.json`. Логин Baserow не нужен: работа только по REST API.

**Вебхук:** `Ai.AiWebhookUrl` → `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` (production).
Тестовый `/webhook-test/...` отвечает `404` — для робота это системная ошибка.

> Полный список параметров — в [README](../README.md#параметры-окружения).
> Таблицы и токен Baserow — [Baserow.md](Baserow.md), адрес и токен n8n — [n8n.md](n8n.md).

## См. также

- [README проекта](../README.md) · [Тестовые письма](README-TestMails.md) · [Baserow](Baserow.md) · [n8n](n8n.md) · [ТЗ](TZ.md)
