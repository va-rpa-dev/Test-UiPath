# Baserow: таблицы, статусы и заявки

> [!IMPORTANT]
> База и её идентификаторы задаются пользователем: создайте базу с таблицами `Customers` и `UpdateRequests`,
> а id таблиц/полей и токен укажите в `Data\Config.json` и ассетах Orchestrator.

```mermaid
flowchart LR
    R["Робот"] -->|"GET: карточка"| C[("Customers")]
    R -->|"POST: заявка"| U[("UpdateRequests")]
    R -->|"PATCH: карточка и заявка"| C
    R -->|"PATCH: заявка"| U
    H["Оператор"] -->|"status = Approved"| U
```

## Таблицы и поля

| Таблица | Назначение | Поля (имена по умолчанию) |
|---|---|---|
| `Customers` | карточка клиента | `customerId`, `companyName`, `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, `version`, `authorizedSender` |
| `UpdateRequests` | заявки робота | `requestId`, `transactionReference`, `customerId`, `sourceMessageId`, `expectedVersion`, `changesJson`, `status`, `errorMessage` |

Имена полей и статусов заданы в `Data\Config.json` (секции `Customers` и `Requests`): назвали колонку
иначе — поправьте значение ключа (`FieldPhone`, `FieldStatus`, …), а не код.

## Подключение

### Что где указывается

| Что | Где |
|---|---|
| Адрес API | `Baserow.BaserowBaseUrl` — `https://api.baserow.io` или `https://<ваш-домен>` |
| Таблицы | `Baserow.CustomersTableId`, `Baserow.RequestsTableId` |
| Id полей-фильтров | `Baserow.CustomerIdFieldId`, `Baserow.TransactionReferenceFieldId` |
| Токен | Secret-ассет `BaserowApiAsset` |

### Где взять значения

| Где взять | Как |
|---|---|
| id таблицы | адрес в браузере: `https://<ваш-домен>/database/<databaseId>/table/<tableId>` |
| id поля | настройки поля в Baserow (нужен только для `customerId` и `transactionReference`) |
| токен | Baserow → *Settings → Database tokens*: права **read, create, update** на обе таблицы |

Робот работает только по REST (`/api/database/rows/table/<tableId>/?user_field_names=true`),
браузер не открывает — логин и пароль Baserow в ассетах не нужны.

Проверка своих значений (PowerShell):

```powershell
$base  = 'https://api.baserow.io'
$table = '<ID таблицы Customers>'
$token = '<ваш токен Baserow>'
(Invoke-RestMethod -Uri "$base/api/database/rows/table/$table/?user_field_names=true&size=1" `
  -Headers @{ Authorization = "Token $token" }).count
```

## Примеры

<table>
<tr>
<td width="50%"><b>Customers — карточка клиента</b><br/><img src="img/baserow-customers.png"/></td>
<td width="50%"><b>UpdateRequests — заявка робота</b><br/><img src="img/baserow-requests.png"/></td>
</tr>
</table>

Поиск заявки: в журнале взять `transactionReference=imap|<Message-ID>` и вставить в поиск `UpdateRequests`.

## Статусы заявки

```mermaid
stateDiagram-v2
    [*] --> PendingApproval: ИИ вернул UPDATE
    PendingApproval --> Approved: оператор в Baserow
    Approved --> Applied: робот применил, version + 1
    Approved --> Conflict: version изменилась или письмо не найдено
    Applied --> [*]
    Conflict --> [*]
```

| status | Значение | Что делать |
|---|---|---|
| `PendingApproval` | заявка ждёт решения оператора | проверить `changesJson`, поставить `Approved` |
| `Approved` | одобрена, ещё не применена | запустить робота — письмо он найдёт сам |
| `Applied` | изменения в карточке | ничего; результат некорректен → пометить письмо непрочитанным в папке `Applied` и запустить робота |
| `Conflict` | карточка изменилась или письмо не найдено | разобраться вручную, причина в `errorMessage` |

## Применение заявки

1. В `UpdateRequests` поставить `status` = `Approved`.
2. Запустить робота: `SyncMailFolders` перенесёт письмо из `PendingApproval` в `Approved` и сделает непрочитанным.
3. Проверить карточку в `Customers`.

![Применение](img/result-applied.png)

Возвращать письмо в непрочитанные вручную не нужно. Ящик до применения не очищайте:
без письма робот переведёт одобренную заявку в `Conflict`.

## Типовые ошибки

| Симптом | Причина | Что делать |
|---|---|---|
| `HTTP=401/403` от Baserow | токен не тот или без прав | новый токен в `BaserowApiAsset`, права read/create/update |
| `Запрос к Baserow не выполнен` | неверный `BaserowBaseUrl`, id таблицы или поля | сверить с адресной строкой Baserow |
| `Ответ Baserow или существующая заявка некорректны` | поля переименованы | поправить секции `Customers` / `Requests` в `Data\Config.json` |
| `Версия карточки клиента изменилась…` | карточку правили после создания заявки | разобрать `Conflict` вручную |

## См. также

- [README проекта](../README.md) · [Как работает робот](HowItWorks.md) · [Тестовые письма](README-TestMails.md)
