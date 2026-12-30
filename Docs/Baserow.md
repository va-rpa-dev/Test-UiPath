# Baserow: таблицы, статусы и заявки

> [!IMPORTANT]
> **База Baserow и её идентификаторы задаются пользователем.** В репозитории нет конкретной базы:
> ни адреса вида `https://<ваш-домен>/database/<id>`, ни идентификаторов таблиц. Создайте базу
> с таблицами `Customers` и `UpdateRequests` (состав полей — ниже), а id таблиц, id полей и токен
> указываете в `Data\Config.json` и ассетах Orchestrator.

```mermaid
flowchart LR
    subgraph Baserow["База Baserow (пример структуры)"]
        C[("Customers<br/>карточки клиентов")]
        U[("UpdateRequests<br/>заявки робота")]
    end
    R["Робот"] -->|"GET: карточка клиента"| C
    R -->|"POST: заявка"| U
    R -->|"PATCH: карточка и заявка"| C
    R -->|"PATCH: заявка"| U
    H["Оператор"] -->|"status = Approved"| U
```

---

## 1. Таблицы и поля

```mermaid
erDiagram
    CUSTOMERS ||--o{ UPDATEREQUESTS : "customerId"
    CUSTOMERS {
        text customerId "C-10025"
        text companyName
        text phone
        text contactPerson
        text contactEmail
        text deliveryAddress
        number version "растёт на 1 при применении"
        text authorizedSender "e-mail отправителя"
    }
    UPDATEREQUESTS {
        text requestId "REQ- + хеш"
        text transactionReference "imap + Message-ID"
        text customerId
        text sourceMessageId "UID письма"
        number expectedVersion
        text changesJson "что и на что менять"
        text status "PendingApproval / Approved / Applied / Conflict"
        text errorMessage
    }
```

| Таблица | Назначение | Поля (имена по умолчанию) |
|---|---|---|
| `Customers` | Текущие данные клиента | `customerId`, `companyName`, `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, `version`, `authorizedSender` |
| `UpdateRequests` | Заявки робота | `requestId`, `transactionReference`, `customerId`, `sourceMessageId`, `expectedVersion`, `changesJson`, `status`, `errorMessage` |

> [!TIP]
> Имена полей и статусов не жёстко зашиты в коде: они заданы в `Data\Config.json` →
> секции `Customers` и `Requests`. Назвали колонку иначе — поправьте значение ключа
> (`FieldPhone`, `FieldStatus`, …), а не код.

---

## 2. Параметры конфигурации и ассеты

| Что | Куда | Пример-плейсхолдер |
|---|---|---|
| Адрес API | `Data\Config.json` → `Baserow.BaserowBaseUrl` | `https://api.baserow.io` (облако) или `https://<ваш-домен>` (self-hosted) |
| Таблица клиентов | `Baserow.CustomersTableId` | `<ID таблицы Customers>` |
| Таблица заявок | `Baserow.RequestsTableId` | `<ID таблицы UpdateRequests>` |
| Id поля `customerId` | `Baserow.CustomerIdFieldId` | `<ID поля customerId>` |
| Id поля `transactionReference` | `Baserow.TransactionReferenceFieldId` | `<ID поля transactionReference>` |
| Токен | Secret-ассет Orchestrator `BaserowApiAsset` | `<ваш токен Baserow>` |

```json
"Baserow": {
  "CustomersTableId": "<ID таблицы Customers>",
  "RequestsTableId": "<ID таблицы UpdateRequests>",
  "CustomerIdFieldId": "<ID поля customerId>",
  "TransactionReferenceFieldId": "<ID поля transactionReference>",
  "BaserowBaseUrl": "https://api.baserow.io"
}
```

| Где взять | Как |
|---|---|
| **id таблицы** | Открыть таблицу в браузере — в адресе `https://<ваш-домен>/database/<databaseId>/table/<tableId>` |
| **id поля** | В Baserow: настройки поля / список полей таблицы; id нужен только для двух полей-фильтров (`customerId`, `transactionReference`) |
| **токен** | Baserow → *Settings → Database tokens* (или *My tokens*): права **read, create, update** на обе таблицы; токен уходит в заголовке `Authorization: Token <ваш токен>` |

> [!NOTE]
> Робот обращается к Baserow только по REST (`/api/database/rows/table/<tableId>/?user_field_names=true`).
> Браузер он не открывает, поэтому логин/пароль Baserow в ассетах не нужен — достаточно токена.

**Быстрая проверка своих значений** (PowerShell):

```powershell
$base  = 'https://api.baserow.io'          # или https://<ваш-домен>
$table = '<ID таблицы Customers>'
$token = '<ваш токен Baserow>'
(Invoke-RestMethod -Uri "$base/api/database/rows/table/$table/?user_field_names=true&size=1" `
  -Headers @{ Authorization = "Token $token" }).count
```

---

## Примеры

Скриншоты приведены для примера; адреса, идентификаторы таблиц и данные зависят от окружения.

<table>
<tr>
<td width="50%"><b>Customers — карточка клиента</b><br/><img src="img/baserow-customers.png"/></td>
<td width="50%"><b>UpdateRequests — заявка робота</b><br/><img src="img/baserow-requests.png"/></td>
</tr>
</table>

**Поиск заявки:** взять из журнала `transactionReference=imap|<Message-ID>` и вставить в поиск `UpdateRequests`.

---

## Статусы заявки

```mermaid
stateDiagram-v2
    [*] --> PendingApproval: робот создал заявку
    PendingApproval --> Approved: оператор в Baserow
    Approved --> Applied: робот, version совпал
    Approved --> Conflict: карточка изменилась
    Applied --> Applied: повторная проверка
    PendingApproval --> Conflict: письмо не найдено
```

| status | Значение | Что делать |
|---|---|---|
| `PendingApproval` | Заявка ожидает решения оператора | Проверить `changesJson`, поставить `Approved` |
| `Approved` | Одобрена, ещё не применена | Запустить робота — письмо он перенесёт в `Approved` и сделает непрочитанным |
| `Applied` | Изменения в карточке | Ничего. Результат некорректен → пометить письмо непрочитанным в `Applied` и запустить робота |
| `Conflict` | Карточка изменилась или письмо не найдено в ящике | Разобраться вручную, причина в `errorMessage` |

Решения `NO_CHANGE`, `REJECT`, `MANUAL_REVIEW` заявку не создают — смотрите журнал запуска
и `Exceptions\BusinessEx\Exceptions_ггггММдд.log`.

---

## Применение заявки

```mermaid
sequenceDiagram
    autonumber
    participant H as Оператор
    participant B as Baserow (UpdateRequests)
    participant R as Робот
    participant M as Почта (IMAP)

    H->>B: status = Approved
    R->>M: SyncMailFolders: письмо PendingApproval → Approved, снять «прочитано»
    R->>B: проверка version и старых значений
    alt version совпал
        R->>B: PATCH Customers, version + 1
        R->>B: status = Applied
        R->>M: письмо → папка Applied
    else карточка изменилась
        R->>B: status = Conflict + errorMessage
        R->>M: письмо → папка Conflict
    end
```

| # | Действие |
|---|---|
| 1 | В `UpdateRequests` поставить `status` = `Approved` |
| 2 | Запустить робота — письмо он найдёт сам: `SyncMailFolders` перенесёт его из `PendingApproval` в `Approved` и снимет «прочитано» |
| 3 | Проверить карточку в `Customers` |

![Применение](img/result-applied.png)

Возвращать письмо в непрочитанные вручную не нужно. Единственный ручной возврат — из папки `Applied`
(если результат некорректен). Ящик до применения не очищайте: без письма робот к заявке не вернётся.

---

## Типовые ошибки

| Симптом | Причина | Что делать |
|---|---|---|
| `HTTP=403` / `HTTP=401` от Baserow | Токен не тот или без прав | Новый токен в ассет `BaserowApiAsset`; права read/create/update на обе таблицы |
| `Запрос к Baserow не выполнен` | Неверный `BaserowBaseUrl`, id таблицы или id поля | Сверить с адресной строкой Baserow |
| `Ответ Baserow или существующая заявка некорректны` | Поля переименованы | Поправить секции `Customers` / `Requests` в `Data\Config.json` |
| `Версия карточки клиента изменилась…` | Карточку правили после создания заявки | Разобрать `Conflict` вручную, при необходимости повторить письмо |

---

## См. также

- [README проекта](../README.md)
- [Как работает робот](HowItWorks.md)
- [Как отправить тестовое письмо](README-TestMails.md)


