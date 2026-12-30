# REFramework agent guide (CSharp, Windows)

The project root is the folder above this one (it holds `project.json`); every path here is relative to it. This guide lives in `Framework/` because Studio overwrites the root `AGENTS.md`/`CLAUDE.md` with generic files; `Framework/CLAUDE.md` только подключает этот файл для Claude Code (`@AGENTS.md`).

- Edit `.xaml`/`.cs` with the **uipath-rpa** skill, not by hand, then validate with `uip rpa analyze .` on a Windows machine (Windows projects do not build on macOS/Linux).
- To build or change a process, follow **Build a process** in order and obey **Rules**.

| | |
|---|---|
| Compatibility | Windows. Windows robots only. |
| Language | CSharp, fixed for every workflow |
| .NET | *Minimum Robot version* in Project Settings: 24.10 = .NET 8 (default), 26.10 = .NET 10 (Robot 26.10+ only). |
| Configuration | `Data/Config.json` |
| Transactions | In this project: mail (IMAP, MailKit), `DataRow` items, no queue. Письма лежат в папках статусов `PendingApproval`, `Approved`, `Applied`, `Conflict`; очередь робота — непрочитанные письма. The queue notes below describe the stock template. |
| Running | Foreground (`requiresUserInteraction: true`): attended robots start it from Assistant; Orchestrator needs an unattended robot. |

## Build a process

1. **Clarify with the user**: what one transaction is (ask if unclear; a batch of PDFs is usually one transaction per PDF), where transactions come from, which applications are driven and how they log in, which failures are business rule exceptions (bad data; retrying will not help) and which values differ per environment.
2. **Configure** `Data/Config.json`: set `logF_BusinessProcessName`; for each per-environment value, add a key to Settings. Credentials go in Orchestrator assets, never in the file (it ships in clear text). Keep `MaxRetryNumber` at `0` while developing.
3. **Connect the source.**
   - Queue: Select the queue on *Get Transaction Item* (`GetTransactionData.xaml`). It ships empty; Studio records the choice as a queue resource of the project. Something else (a dispatcher, an API) fills the queue. Keep `MaxRetryNumber` `0`; retries are set on the queue.
   - Other source (этот проект): тип транзакции — `DataRow`; аргументы `out_drTransactionItem` в `GetTransactionData.xaml`, `in_drTransactionItem` в `Process.xaml` и `SetTransactionStatus.xaml`, затем *Import Arguments* на каждом Invoke Workflow File. В `GetTransactionData.xaml` данные грузятся один раз, возвращается `io_dtbTransactionData.Rows[in_intTransactionNumber - 1]`, а при отсутствии элементов — `null` (это завершает прогон). Число повторов — `MaxRetryNumber`.
4. **Applications**: приложений у робота нет — `InitAllApplications.xaml` и `CloseAllApplications.xaml` в проекте отсутствуют, `KillAllProcesses.xaml` только завершает процессы из `Settings.listProcesses`. Если приложение понадобится: открывать и логиниться в `InitAllApplications.xaml`, закрывать в `CloseAllApplications.xaml` (вызывается на каждом выходе и между повторами), добавить *Kill Process* в `KillAllProcesses.xaml`.
5. **Business logic** in `Process.xaml`, for **one** transaction; move larger steps to their own workflows and invoke them, passing `in_dtConfig`. Throw `new BusinessRuleException(in_dtConfig["Error..."].ToString())` for bad data (текст ошибки — из `Data/Config.json`); let every other exception propagate.
6. **Logging values** in `GetTransactionData.xaml`: `out_strTransactionID` (MessageID письма) и `out_strTransactionField` (CustomerId). No sensitive data.
7. **Verify**: run `uip rpa validate` / `uip rpa build` в Studio и пробный запуск на одном письме.

**Example, adding a queue field:** проект очередей не использует — транзакция это `DataRow` письма (`MessageID`, `Mailbox`, `Sender`, `Subject`, `BodyText`, `Reference`).

## Rules

- No catch-all Try Catch around `Process.xaml` and no Global Exception Handler: the framework classifies and routes exceptions itself.
- Do not restructure `Main.xaml` or rename framework workflows or their arguments; extend them.
- Pass `in_dtConfig` to every new Invoke Workflow File in a framework workflow (a missing binding is only a warning).
- Invoke paths are relative to the project root: `Framework\Process\Process.xaml`.
- New workflows go into the folder of their phase — `Init/`, `GetTransactionData/`, `Process/Business/`, `ExceptionHandling/`, `End/`. No workflow files in the `Framework/` root. Moving or renaming a workflow means updating every `WorkflowFileName` reference (`Main.xaml`, `Framework/**`).
- Keep every `sap2010:WorkflowViewState.IdRef` unique when copying activities.
- Тексты логов и сообщений об ошибках — только из `Data/Config.json` (`Logs`, `ExceptionMessages`, `ExceptionsAi`), без литералов в `.xaml`. No secrets in `Data/Config.json`, log messages or logging fields.

## Reference

### Layout

```text
project.json               entry point Main.xaml
Main.xaml                  state machine
Data/Config.json           configuration
Data/AiFiles/              prompt и schema для n8n (не перемещать)
Framework/                 framework workflows (and this guide)
  Init/                    configuration, assets, check
  GetTransactionData/      transaction items (mail)
  Process/                 Process.xaml
  Process/Business/        business steps invoked from Process.xaml
  ExceptionHandling/       transaction status, retries, screenshots, файловый лог исключений
  End/                     kill processes
Exceptions/BusinessEx/     файлы логов бизнес-исключений (Exceptions_yyyyMMdd.log)
Exceptions/SystemEx/       файлы логов системных исключений (Exceptions_yyyyMMdd.log)
Exceptions/SystemEx/Exceptions_Screenshots/  скриншоты системных исключений (ScreenshotPath)
```

### Configuration

`InitAllSettings.xaml` читает одну секцию за другой из `Data/Config.json` (`in_strArrConfigSections` из `Main.xaml`) и складывает их в плоский словарь `in_dtConfig` — ключи всех секций доступны напрямую: `Int32.Parse(in_dtConfig["MaxRetryNumber"].ToString())`. Секция `Assets` (`"Resources": [ … ]` и `"Credentials": [ … ]` — массивы имён ассетов Orchestrator) идёт в отдельные словари `in_dtResources` / `in_dtCredentials`: ключ — имя ассета (`in_dtResources["ImapHostAsset"]`), значение — само значение ассета строкой (`GetResources`) или `NetworkCredential` (`GetCredentials`). Те же массивы имён дублируются в `in_dtConfig["AssetsResources"]` / `in_dtConfig["AssetsCredentials"]` — их читает `CheckConfig`.

Состав секций: `Settings`, `Assets`, `Baserow`, `Customers`, `Requests`, `Imap`, `Browser`, `Ai`, `Constants`, `Logs`, `ExceptionMessages`, `ExceptionsAi`, `ExceptionPath`, `ExceptionFormatMessage`, `CheckKeys`. Всего ассетов-ресурсов шесть (`BaserowApiAsset`, `n8nAsset`, `AiIdAsset`, `ImapHostAsset`, `ImapPortAsset`, `ImapSecurityAsset`) и один Credential-ассет (`IMAPCredential`); браузер робот не открывает, поэтому логин Baserow в ассетах не нужен.

**Параметры окружения задаёт пользователь.** В репозитории нет ни базы Baserow, ни ящика, ни адреса n8n, ни токенов: это параметры, которые подставляют при настройке (в документации — плейсхолдеры `<...>`).

| Что | Где задаётся | Что подставляют |
|---|---|---|
| Адрес Baserow API | `Baserow.BaserowBaseUrl` | `https://api.baserow.io` или `https://<ваш-домен>` |
| Таблицы Baserow | `Baserow.CustomersTableId`, `Baserow.RequestsTableId` | id **своих** таблиц `Customers` и `UpdateRequests` (поля — как в `Customers` / `Requests`) |
| Id полей-фильтров | `Baserow.CustomerIdFieldId`, `Baserow.TransactionReferenceFieldId` | id своих полей `customerId`, `transactionReference` |
| Токен Baserow | Secret-ассет `BaserowApiAsset` | токен с правами read/create/update |
| IMAP | ассеты `ImapHostAsset`, `ImapPortAsset`, `ImapSecurityAsset`, Credential `IMAPCredential` | хост, порт (обычно `993`), шифрование (`SslOnConnect`), логин и пароль приложения |
| Адрес вебхука n8n | `Ai.AiWebhookUrl` | `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` (production) |
| Webhook key | Secret-ассет `n8nAsset` = credential `RPA Mail AI Header Auth` в n8n | ключ заголовка `X-RPA-AI-Token` |
| Id модели | Secret-ассет `AiIdAsset` | id своей модели в локальном сервере моделей |
| Папка Orchestrator | `Settings.OrchestratorQueueFolder` | своя папка с ассетами |

| Name | Default | Meaning |
|---|---|---|
| `businessProcessName` | `ClientDataUpdates` | Groups related processes' logs (`logF_BusinessProcessName`). |
| `MaxRetryNumber` | `0` | In-process retries after a system exception. |
| `MaxConsecutiveSystemExceptions` | `2` | Stop the job after this many in a row; `0` = off. |
| `RetryNumberGetTransactionItem` | `2` | Retries of `GetMail` (`RetryScope` в `GetTransactionData`) при сбое чтения почты. |
| `AiWebhookUrl` / `AiWebhookTimeoutMs` | — | Адрес вебхука n8n и таймаут запроса. Нужен production-адрес вида `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>` (порт и путь — из `docker-compose.yml` и ноды `Webhook`); `/webhook-test/...` отвечает `404`, пока в редакторе n8n не нажата кнопка «Listen for test event». |
| `SystemExPath` / `BusinessExPath` / `ScreenshotPath` | — | Каталоги файловых логов и скриншотов (`ExceptionPath`), нормализуются в `CheckConfig`. |
| `messageBusiness` / `messageSystem` | — | Шаблоны записи файлового лога исключений (`ExceptionFormatMessage`), плейсхолдеры `{1}…{4}`. |
| `keysRequired` | — | Список обязательных ключей (`CheckKeys`), проверяется в `CheckConfig`. |
| `LogMessage_*`, `ExceptionConsecutiveErrors` | | Все тексты логов и сообщений об ошибках. Литералов в `.xaml` быть не должно. |

### States (`Main.xaml`)

| State | Behaviour | Invokes |
|---|---|---|
| Initialization | First run (`dtConfig == null`): read configuration, kill leftover processes. Приложений робот не открывает (только завершает процессы из `listProcesses`). Failure goes to End Process. Re-entered after each system exception. | `InitAllSettings`, `GetAssets`, `CheckConfig`, `KillAllProcesses` |
| Get Transaction Data | If Orchestrator requested a stop (`boolShouldStop`), end. Otherwise fetch the next item; none or error ends. | `GetTransactionData` |
| Process Transaction | Process one item; outcome Success, Business or System Exception. | `Process`, `SetTransactionStatus` (may invoke `RetryCurrentTransaction`, `KillAllProcesses`, `TakeScreenshot`, `WriteExceptionLog`, `MarkMailAsRead`) |
| End Process | Завершает процессы; on every exit path. | `KillAllProcesses` |

```mermaid
stateDiagram-v2
    [*] --> Initialization
    Initialization --> GetTransactionData
    GetTransactionData --> ProcessTransaction: есть элемент
    GetTransactionData --> EndProcess: null / ошибка / boolShouldStop
    ProcessTransaction --> GetTransactionData: Success / Business
    ProcessTransaction --> Initialization: System exception
    ProcessTransaction --> EndProcess: лимит системных ошибок
    EndProcess --> [*]
```

### Shared variables (`Main.xaml`)

`dtConfig` (Dictionary), `drTransactionItem` (DataRow — письмо из почтового ящика), `intTransactionNumber` (Int32, from 1), `strTransactionID`/`strTransactionField` (String, logging; `strTransactionField` = CustomerId), `dtbTransactionData` (DataTable с письмами), `intRetryNumber`, `intConsecutiveSystemExceptions`, `exSystemException`, `exBusinessException` (BusinessRuleException), `boolShouldStop` (Boolean), `strArrListProcesses`, `strArrConfigSections`, `strScreenshotPath`, `dtResources`/`dtCredentials` (словари ассетов и учётных данных); `boolFlagCredentials`/`boolFlagResources` — локальные переменные состояния «Первый запуск».

Очередей Orchestrator в проекте нет: `SetTransactionStatus.xaml` не содержит queue-логики и `ui:SetTransactionStatus`, повтор управляется `MaxRetryNumber`.

### Workflows (`Framework/`)

| Workflow | Purpose | Arguments |
|---|---|---|
| `Init/InitAllSettings.xaml` | Builds `Config` | `in_strConfigFile`, `in_strArrConfigSections`, `out_dtConfig`, `out_dtResources`, `out_dtCredentials`, `out_boolFlagCredentials`, `out_boolFlagResources` |
| `Init/GetAssets.xaml` | Reads assets; invokes `GetResources.xaml` and `GetCredentials.xaml` | `in_strOrchestratorQueueFolder`, `in_boolFlagCredentials`, `in_boolFlagResources`, `io_dtResources`, `io_dtCredentials` |
| `Init/GetResources.xaml` | Secret-ассеты читаются `Get Secret` (значение переводится в строку), остальные (Text/Integer/Boolean/JSON) — `Get Asset` через Catch; результат — строка в `io_dtResources` | `in_strOrchestratorQueueFolder`, `io_dtResources` |
| `Init/GetCredentials.xaml` | Credential assets into `io_dtCredentials` | `in_strOrchestratorQueueFolder`, `io_dtCredentials` |
| `Init/CheckConfig.xaml` | Validates settings, resources and credentials; нормализует пути; имена ассетов берёт из `in_dtConfig["AssetsResources"]` / `["AssetsCredentials"]` (массивы секции `Assets`) | `in_dtConfig`, `in_dtResources`, `in_dtCredentials` |
| `GetTransactionData/GetTransactionData.xaml` | Next item; `null` ends the run | `in_intTransactionNumber`, `in_dtConfig`, `in_dtResources`, `in_dtCredentials`, `out_drTransactionItem`, `out_strTransactionID`, `out_strTransactionField`, `io_dtbTransactionData` |
| `GetTransactionData/SyncMailFolders.xaml` | Сверка папок и флагов писем со статусами заявок (IMAP) | `in_dtConfig`, `in_dtResources`, `in_dtCredentials` |
| `GetTransactionData/GetMail.xaml` | SyncMailFolders, затем непрочитанные письма из папок (IMAP, MailKit) | `in_dtResources`, `in_dtConfig`, `in_dtCredentials`, `out_dtbMessages` |
| `GetTransactionData/GetDataMail.xaml` | Mail row → transaction data (customer id, reference) | `in_drMail`, `in_dtConfig`, `out_strCustomerId` |
| `Process/Process.xaml` | Business logic, per item | `in_drTransactionItem`, `in_strTransactionField`, `in_dtConfig`, `in_dtResources`, `in_dtCredentials` |
| `Process/Business/*.xaml` | Business steps invoked from `Process.xaml`: `GetClientTask`, `GetClientStatus`, `GetCustomerCard`, `CheckCustomerFields`, `CheckUpdateRequestsFields`, `AnalyzeMailWithAI`, `ValidateAIResponse`, `RouteAiDecision`, `DetermineRequestRoute`, `SaveUpdateRequest`, `ValidateSavedRequest`, `ApplyCustomerChanges`, `VerifyApplied` | see each workflow's arguments (`in_dtConfig`, `in_dtResources`, `in_strCustomerId`, …) |
| `ExceptionHandling/SetTransactionStatus.xaml` | Records the outcome; пишет файловый лог исключения | `in_exBusinessException`, `in_dtConfig`, `in_dtResources`, `in_dtCredentials`, `in_drTransactionItem`, `io_intRetryNumber`, `io_intTransactionNumber`, `in_strTransactionField`, `in_strTransactionID`, `in_exSystemException`, `io_intConsecutiveSystemExceptions` |
| `ExceptionHandling/RetryCurrentTransaction.xaml` | Retry decision | `in_dtConfig`, `in_exSystemException`, `io_intRetryNumber`, `io_intTransactionNumber` |
| `ExceptionHandling/TakeScreenshot.xaml` | Screenshot on a system exception | `in_dtConfig`, `in_strFolder`, `in_intTransactionNumber`, `io_strFilePath` |
| `ExceptionHandling/WriteExceptionLog.xaml` | Файловый лог исключения (`Exceptions_yyyyMMdd.log`, UTF-8, дозапись) | `in_dtConfig`, `in_strFolderPath`, `in_strFormat`, `in_strErrorMessage`, `in_intTransactionNumber`, `in_strTransactionData` |
| `End/KillAllProcesses.xaml` | Kills leftover processes; безопасен при `in_dtConfig == null` и пустом списке процессов | `in_dtConfig`, `in_strArrListProcesses` |

Маршрутизация — три раздельных шага в `Process.xaml`: `GetClientTask` → `GetClientStatus` (`out_jsonExistingRequest`, `out_intRequestCount`, `out_jsonStatusToken`) → `DetermineRequestRoute` (`in_dtConfig`, `in_intRequestCount`, `in_jsonStatusToken` → `out_strProcessingMode`) → `Switch` (`New` / `ResumeApproval` / `ResumeApply` / `VerifyApplied`, остальное → `ErrorUnknownMode`).

```mermaid
flowchart LR
    A["GetClientTask"] --> B["GetClientStatus"]
    B --> C["DetermineRequestRoute<br/>→ out_strProcessingMode"]
    C --> D{"Switch"}
    D --> M1["New<br/>ИИ + новая заявка"]
    D --> M2["ResumeApproval<br/>ожидание решения оператора"]
    D --> M3["ResumeApply<br/>Approved → применить"]
    D --> M4["VerifyApplied<br/>проверить результат"]
    D --> M5["ErrorUnknownMode"]
    C -.-> X["бросок при конфликте статусов"]
```

Конфликт статусов бросает `DetermineRequestRoute`, ветки `Conflict` в `Switch` нет. `CheckCustomerFields` берёт имена полей из `in_dtConfig` (`FieldVersion`, `FieldCustomerId`, `FieldAuthorizedSender`): `in_dtConfig`, `in_jsonCurrentCustomer`, `in_strExpectedCustomerId`, `in_strSender` → `out_boolFlagCheck`. `CheckUpdateRequestsFields`: `in_dtConfig`, `in_jsonRequestsResponse`, `in_strCustomerId`, `in_strTransactionReference` → `out_boolFlagCheck`, `out_intRequestCount`, `out_jsonStatusToken`, `out_jsonExistingRequest`. У «проверяющих» и «маршрутного» воркфлоу контракт `out_boolFlagCheck == true` означает «проверка не пройдена».

### The queue

*Get Transaction Item* ships with **no queue**. Until one is selected, validation (and `uip rpa analyze`) fails with `Value for a required activity argument 'Queue name' was not supplied`: expected, not a bug. Leave the activity's folder empty to use the process's folder. Queue activities need an Orchestrator folder in scope: `Error code: 1101` means none (it reads like an auth error), `Error code: 1002` means the queue is not in that folder.

### Exceptions and retries

`BusinessRuleException`: не повторяется; ветка Business в `SetTransactionStatus.xaml` пишет файл-лог в `BusinessExPath` (шаблон `messageBusiness`), затем вызывает `MarkMailAsRead` — письмо отмечается прочитанным (и переносится в папку статуса заявки, если заявка есть). Любое другое исключение — системное: скриншот в `ScreenshotPath`, файл-лог в `SystemExPath` (шаблон `messageSystem`), затем `RetryCurrentTransaction` (число повторов — `MaxRetryNumber`) и `KillAllProcesses`. Приложений робот не открывает, переоткрывать нечего.

Очередь робота — непрочитанные письма, поэтому письмо, снятое системной ошибкой, вернётся в следующем запуске. `MarkMailAsRead` повторяет IMAP-операцию трижды (пауза 2 с) и не прерывает отметку из-за сбоя запроса к Baserow — иначе одно и то же письмо обрабатывалось бы в каждом запуске.

Сбой инициализации (`Main.xaml`, переход «System exception (failed initialization)»): скриншот и файл-лог в `SystemExPath` — только если `dtConfig` уже загружен (`dtConfig != null`).

### Screenshots

`SetTransactionStatus.xaml` вызывает `TakeScreenshot.xaml`; файл называется `ExceptionScreenshot_<intTransactionNumber>_yyyyMMdd_HHmmssfff.png` и сохраняется в `dtConfig["ScreenshotPath"]`. На инициализации номер транзакции = 0.

### Файловый лог исключений (`WriteExceptionLog.xaml`)

- Файл: `<папка из конфига>\Exceptions_yyyyMMdd.log` — один файл в день, дозапись, UTF-8 (`File.AppendAllText`), каталог создаётся через `Directory.CreateDirectory`.
- Строка: `string.Format(strFormat, "", DateTime.Now.ToString("dd.MM.yyyy HH:mm:ss"), strErrorMessage, intTransactionNumber, strTransactionData)`; плейсхолдеры шаблона — `{1}…{4}`, нулевой аргумент всегда пустой.
- **`{4}` «Данные транзакции» (решение принято):** `MessageID=<…>; Reference=<…>; Subject=<…>`, где `Subject` усечён до 100 символов. Колонка `BodyText` и любые персональные данные в файл **не пишутся**.
- Вызовы: ветка Business (`BusinessExPath`, `messageBusiness`), ветка System (`SystemExPath`, `messageSystem`) в `SetTransactionStatus.xaml` и переход инициализации в `Main.xaml` (`in_strTransactionData = string.Empty`, номер транзакции 0).

### Logging

All human-readable texts (log messages, suffixes like `", HTTP="`/`", attempts="`/`", rowId="`/`": "`, «at Source») live in `Data/Config.json` → `Logs` (`LogMessage_*`). Add a key instead of writing a literal into `.xaml`.

Fields `logF_TransactionField1` (CustomerId), `logF_TransactionID`, `logF_TransactionNumber`, `logF_TransactionStatus` are added per message and removed after it; `logF_BusinessProcessName` once at start. Logs are not encrypted.

### Соглашения об именах

Префиксы: `str`, `int`, `bool`, `dt` (Dictionary), `dtb` (DataTable), `dr` (DataRow), `ex` (исключения), `json` (JObject), `jsonArr` (JArray), `ui` (UiElement), `arr`, `img`, `file` (FileInfo), `nvc` (NetworkCredential), `kvp` (KeyValuePair). Аргументы workflow: `in_`/`out_`/`io_` + префикс (`in_dtConfig`, `out_strCustomerId`, `io_strFilePath`). Делегаты `Catch` — `exCaught`. Локальные переменные — без `in_/out_`.

### Expressions

C#: every expression is a `<CSharpValue>` / `<CSharpReference>` element, never an attribute; names and dictionary keys are case-sensitive.

## Publishing

- Process: Studio *Publish*, or `uip rpa pack . <out>` and upload the `.nupkg`.
- Solution: tick *Create new solution* when creating the project (or `uip solution projects add`), then publish with Studio or `uip solution pack` / `publish` / `deploy`.

Check `uip <group> --help` for current command forms.

## Обработка персональных данных и ограничения

- Не логировать секреты, тела HTTP-запросов и ответов, значения `reason`, `oldValue`, `newValue`, `evidence`. Не включать `SaveRawRequestResponse` и Verbose-логи.
- Секреты читаются из Secret-ассетов (`GetSecret`) в `inResources`, доступ к почте — из Credential-ассета `IMAPCredential` в `inCredentials` (`NetworkCredential`: логин — адрес ящика, пароль — пароль приложения). Токен Baserow в браузере не используется: браузер робот не открывает.
- Анализ писем идёт через вебхук n8n (`Ai.AiWebhookUrl` — production-адрес вида `http://<адрес-n8n>:<порт>/webhook/<путь-вебхука>`; тестовый `/webhook-test/...` отвечает 404, пока в редакторе n8n не нажата кнопка «Listen for test event»). Prompt и schema читает n8n из `Data\AiFiles` (папка смонтирована в контейнер, не перемещать и не удалять).
- Имена полей и статусов Baserow заданы в секциях `Customers` и `Requests` файла `Data\Config.json`.
- Заявка создаётся в статусе `PendingApproval` и ожидает решения оператора: одобрение (`Approved`) выставляет оператор в Baserow, после чего робот применяет изменения при следующем запуске (см. [Docs/Baserow.md](../Docs/Baserow.md)).
- `listProcesses = chrome`: при запуске робот принудительно закрывает Chrome.

## См. также

- [README проекта](../README.md)
- [Как работает робот](../Docs/HowItWorks.md)
- [Техническое задание](../Docs/TZ.md)
- [n8n: эксплуатация](../n8n/README.md)

