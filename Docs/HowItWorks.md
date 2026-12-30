# Как работает робот

> **Одно письмо = одна транзакция.** ИИ только предлагает изменения — применяет их робот и только после одобрения оператором.

```mermaid
flowchart LR
    A["Письмо<br/>(IMAP)"] --> B["n8n: анализ письма<br/>(изменения предлагает ИИ)"]
    B --> C["Проверки робота"]
    C --> D["Заявка PendingApproval<br/>(Baserow)"]
    D --> E{"Оператор:<br/>Approved?"}
    E -->|да| F["Робот применяет<br/>→ Applied"]
    E -->|нет| G["Ожидание или отклонение"]
```

---

## Логика обработки

```mermaid
flowchart TD
    S["SyncMailFolders<br/>папки и флаги по статусам заявок"] --> Q["Непрочитанные письма"]
    Q --> B{"Ровно один C-ID?"}
    B -- нет --> BE["Бизнес-исключение"]
    B -- да --> C{"Карточка найдена,<br/>отправитель разрешён?"}
    C -- нет --> BE
    C -- да --> D{"Есть заявка<br/>по этому письму?"}
    D -- нет --> AI["n8n + ИИ"] --> V{"Проверка ответа"}
    V -- UPDATE --> P["Заявка PendingApproval"]
    V -- NO_CHANGE --> OK["Завершение без заявки"]
    V -- "REJECT / MANUAL_REVIEW / ошибка" --> BE
    D -- PendingApproval --> W["Запись в журнал"]
    D -- Approved --> AP["Изменить карточку<br/>Applied или Conflict"]
    D -- Applied --> VA["Проверить результат"]
    D -- Conflict --> BE
```

---

## Состояния `Main.xaml`

| Состояние | Что происходит |
|---|---|
| **Initialization** | `Data\Config.json`, ассеты, проверка настроек, закрытие процессов из `listProcesses` (Chrome). Приложения не открываются |
| **Get Transaction Data** | Один раз за прогон: `SyncMailFolders` синхронизирует папки и флаги письма со статусами заявок, затем читаются непрочитанные письма. Одно письмо — одна транзакция (`DataRow`) |
| **Process Transaction** | `Framework\Process\Process.xaml` и фиксация результата |
| **End Process** | Закрытие приложений; при системных ошибках задание помечается `Faulted` |

```mermaid
stateDiagram-v2
    [*] --> Initialization
    Initialization --> GetTransactionData
    GetTransactionData --> ProcessTransaction: есть непрочитанное письмо
    GetTransactionData --> EndProcess: писем нет / ошибка
    ProcessTransaction --> GetTransactionData: Success / BusinessRuleException
    ProcessTransaction --> Initialization: System exception (перезапуск Init)
    ProcessTransaction --> EndProcess: превышен лимит системных ошибок
    EndProcess --> [*]
```

---

## Проверки ответа ИИ

```mermaid
flowchart LR
    A["Письмо"] --> B["C-ID: ровно один,<br/>C- + 5…10 цифр"]
    B --> C["Customers: одна карточка,<br/>отправитель = authorizedSender"]
    C --> D["Ответ ИИ: решение, поля,<br/>oldValue, evidence, форматы"]
    D --> E["Применение: version,<br/>старые значения, дубли"]
```

| Шаг | Что проверяется |
|---|---|
| Письмо | ровно один `customerId` по шаблону `\bC-\d{5,10}\b` |
| Карточка | одна запись в `Customers`, отправитель = `authorizedSender` |
| Ответ ИИ | решение `UPDATE` / `NO_CHANGE` / `MANUAL_REVIEW` / `REJECT`; поля — только `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, без повторов |
| Значения | `oldValue` совпадает с карточкой, `evidence` — цитата из письма с новым значением; проверяются формат телефона и e-mail, длины строк и что значение реально меняется |
| Применение | `version` = ожидаемой, старые значения на месте, дублей нет |

---

## Применение одобренной заявки

| Состояние карточки | Действие |
|---|---|
| `version` = ожидаемой, старые значения на месте | PATCH карточки → `version + 1` → проверка → `Applied` |
| `version` = ожидаемая + 1, новые значения уже стоят | Только `Applied` (восстановление после сбоя) |
| Иное | `Conflict`, карточка не перезаписывается |

`requestId` = `REQ-` + 16 символов SHA-256 от `transactionReference` (`imap|<Message-ID>`).
Перед созданием заявка ищется по `transactionReference` → дубль не появляется.

---

## Папки почтового ящика (IMAP)

Почта читается через `MailKit`. Подключение — из Orchestrator: `ImapHostAsset` — хост почтового сервера,
`ImapPortAsset` (обычно `993`), `ImapSecurityAsset` (обычно `SslOnConnect`), Credential `IMAPCredential`
(логин — адрес ящика, пароль — пароль приложения). Имена папок — секция `Imap` в `Data\Config.json`;
отсутствующие папки робот создаёт сам.

```mermaid
flowchart LR
    INBOX -->|"заявка создана"| PendingApproval
    PendingApproval -->|"Approved оператором"| Approved
    Approved -->|"изменения применены"| Applied
    Approved -->|"конфликт"| Conflict
    PendingApproval -->|"конфликт"| Conflict
```

| Папка | Что в ней | Кто переносит письмо |
|---|---|---|
| `INBOX` | Новые письма | — |
| `PendingApproval` | Заявка создана и ожидает решения оператора | Робот после обработки письма |
| `Approved` | Одобрена и ждёт применения | Робот: `PendingApproval` → `Approved`, письмо становится непрочитанным |
| `Applied` | Изменения применены | Робот после успешного применения |
| `Conflict` | Карточка изменилась, применять нельзя | Робот при конфликте |

> [!TIP]
> Имена папок любые — задайте их в `Data\Config.json` → `Imap` (`FolderInbox`, `FolderPendingApproval`,
> `FolderApproved`, `FolderApplied`, `FolderConflict`). Робот создаст недостающие папки у себя в ящике.

- Очередь робота — непрочитанные письма в `INBOX`, `PendingApproval`, `Approved`, `Applied`; `Conflict` не читается.
- Письмо из `Applied` возвращает в непрочитанные только оператор — если результат некорректен.
- Письмо без заявки (`NO_CHANGE`, `REJECT`, `MANUAL_REVIEW`, ошибки данных) остаётся в `INBOX` и помечается прочитанным.
- `Reference = imap|<Message-ID>` не зависит от папки — заявка находится и после переноса. `MessageID` в таблице писем — IMAP UID в текущей папке.
- `SyncMailFolders` перед чтением сверяет заявки с ящиком: переносит письма по статусу, снимает «прочитано» с одобренных. Письмо одобренной заявки не найдено → заявка в `Conflict`, причина в `errorMessage`.

---

## Исключения и повторы

```mermaid
flowchart TD
    R["Результат транзакции"] --> S{"Тип"}
    S -->|Успех| S1["Письмо прочитано<br/>папка статуса"]
    S -->|BusinessRuleException| B1["Письмо прочитано<br/>лог в Exceptions/BusinessEx"]
    S -->|Прочее исключение| E1["Письмо остаётся непрочитанным<br/>скриншот + лог в Exceptions/SystemEx"]
    E1 --> E2{"MaxRetryNumber исчерпан?"}
    E2 -->|нет| R2["Повтор транзакции"]
    E2 -->|да| E3{"2 системных подряд?"}
    E3 -->|да| STOP["Задание остановлено"]
    E3 -->|нет| NEXT["Следующее письмо в новом запуске"]
```

| Тип | Письмо | Последствия |
|---|---|---|
| Успех | Прочитано, перенесено в папку статуса (`PendingApproval` / `Applied`) | — |
| Бизнес-исключение | Прочитано, перенесено в папку статуса (`Conflict` / `PendingApproval`); без заявки — остаётся в `INBOX` | Запись в `Exceptions\BusinessEx` |
| Системное исключение | Остаётся непрочитанным, попадёт в следующий запуск | Лог и скриншот в `Exceptions\SystemEx` |

`MaxRetryNumber = 0` — внутри запуска транзакция не повторяется.
2 системных ошибки подряд (`MaxConsecutiveSystemExceptions`) — задание останавливается.

### Повторная обработка письма

```mermaid
flowchart LR
    A["Ошибка: письмо не отмечено прочитанным"] --> B["Осталось непрочитанным"]
    B --> C["Следующий запуск берёт его снова"]
    C --> D["Дубль заявки не появляется:<br/>поиск по transactionReference"]
```

| Причина | В журнале | Что делать |
|---|---|---|
| Тестовый вебхук `/webhook-test/...` | `Сервис анализа писем недоступен…, HTTP=404` | Исправить `Ai.AiWebhookUrl` на production-адрес |
| n8n или модель недоступны | `…HTTP=503` | Запустить n8n и сервер модели |
| Модель не загружена | `…HTTP=502` | Загрузить модель: `lms load <id вашей модели> -y` — n8n ждёт модель не дольше 30 с |
| Почтовый сервер отклонил соединение | `Не удалось отметить письмо обработанным` | Ничего: робот повторяет IMAP-операцию 3 раза с паузой 2 с |

Письмо без `customerId` — бизнес-исключение: оно помечается прочитанным и в следующий запуск не попадает.

---

## Настройка

Все параметры и тексты — в `Data\Config.json`. Секреты — в ассетах Orchestrator, в папке из
`Settings.OrchestratorQueueFolder` (пусто — папка процесса; при необходимости укажите папку с ассетами).

```mermaid
flowchart LR
    subgraph Or["Orchestrator (папка из Config)"]
        A1["BaserowApiAsset<br/>токен Baserow"]
        A2["n8nAsset<br/>webhook key"]
        A3["AiIdAsset<br/>id модели"]
        A4["ImapHost / ImapPort / ImapSecurity"]
        A5["IMAPCredential"]
    end
    C["Data/Config.json"] --> R["Робот"]
    Or --> R
    R --> B[("База Baserow")]
    R --> I["Почтовый ящик (IMAP)"]
    R --> N["n8n"]
```

| Ассет | Значение |
|---|---|
| `BaserowApiAsset` | `<ваш токен Baserow>` (права read/create/update на таблицы) |
| `n8nAsset` | `<ваш webhook key>` — значение заголовка `X-RPA-AI-Token` вебхука n8n |
| `AiIdAsset` | `<id вашей модели>` на локальном сервере моделей |
| `ImapHostAsset` | `<imap-хост вашего ящика>` |
| `ImapPortAsset` | порт IMAP, обычно `993` |
| `ImapSecurityAsset` | режим шифрования, обычно `SslOnConnect` |
| `IMAPCredential` (Credential) | логин — `<адрес вашего ящика>`, пароль — `<пароль приложения>` |

Состав читаемых ассетов задаёт секция `Assets` в `Data\Config.json` (`Resources`, `Credentials`).
Логин Baserow не нужен: браузер не открывается, работа только по REST API.

**Вебхук:** `Ai.AiWebhookUrl` → `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` (production).
Путь берётся из ноды `Webhook` в workflow n8n; тестовый `/webhook-test/...` отвечает `404`, пока в редакторе
n8n не нажата «Listen for test event» — робот считает это системной ошибкой и возвращается к тем же письмам,
пока адрес не исправлен.

> [!NOTE]
> Полный список параметров окружения — в [README проекта](../README.md#параметры-окружения).
> Таблицы и токен Baserow — [Baserow.md](Baserow.md), адрес и токен n8n — [n8n.md](n8n.md).

---

## См. также

- [README проекта](../README.md)
- [Как отправить тестовое письмо](README-TestMails.md)
- [Baserow: таблицы, статусы и применение заявки](Baserow.md)
- [n8n: коды ответов и реакция робота](n8n.md)
- [Техническое задание](TZ.md)


