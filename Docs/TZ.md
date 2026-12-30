# Техническое задание

---

## 1. Цель

Из писем клиентов извлекать запрошенные изменения контактных данных, проверять их и — только после
одобрения оператором — обновлять карточку клиента.

```mermaid
flowchart LR
    A["Письмо"] --> B["ИИ: извлечение"] --> C["Проверка роботом"] --> D["Заявка"]
    D --> E{"Оператор: Approved"} -->|да| F["Карточка обновлена"]
    E -->|нет| G["Заявка отклонена"]
```

| Роль | Что делает |
|---|---|
| **Клиент** | Присылает письмо с новыми контактными данными и номером `C-…` |
| **Робот** | Читает почту, проверяет карточку, зовёт ИИ, создаёт заявку, применяет одобренное |
| **ИИ (через n8n)** | Только предлагает изменения — ничего не пишет в Baserow |
| **Оператор** | Устанавливает `Approved` в Baserow и тем самым принимает окончательное решение |

---

## 2. Состав решения

| Слой | Технологии |
|---|---|
| Робот | UiPath (C#, Windows, .NET 10, State Machine) |
| Почта | IMAP / SMTP (MailKit) — почтовый ящик пользователя |
| Данные | Baserow REST API — база пользователя, таблицы `Customers` и `UpdateRequests` |
| ИИ | n8n (Docker) на адресе пользователя → локальная модель (идентификатор — из ассета `AiIdAsset`) |
| Секреты | ассеты Orchestrator (папка из `Settings.OrchestratorQueueFolder`) |

> [!NOTE]
> Конкретные адреса и токены в ТЗ не фиксируются: Baserow, IMAP-сервер, адрес n8n,
> webhook key и id модели — параметры окружения. Полный список — в
> [README проекта](../README.md#параметры-окружения).

---

## 3. Функциональные требования

```mermaid
flowchart LR
    T["1 письмо =<br/>1 транзакция"] --> ID["ровно один C-ID"]
    ID --> CR["одна карточка +<br/>authorizedSender"]
    CR --> AI["ИИ: UPDATE / NO_CHANGE /<br/>MANUAL_REVIEW / REJECT"]
    AI --> RV["проверка n8n<br/>+ проверка роботом"]
    RV --> RQ["заявка PendingApproval"]
    RQ --> HU["одобрение оператором"]
    HU --> AP["применение:<br/>version + 1 → Applied / Conflict"]
```

| # | Требование |
|---|---|
| 1 | Одна транзакция — одно непрочитанное письмо |
| 2 | Ровно один `customerId` по шаблону `\bC-\d{5,10}\b` |
| 3 | Одна карточка клиента; отправитель равен `authorizedSender` |
| 4 | Существующая заявка продолжается по статусу без повторного вызова ИИ |
| 5 | ИИ возвращает `UPDATE`, `NO_CHANGE`, `MANUAL_REVIEW` или `REJECT` |
| 6 | Ответ проверяется n8n и повторно роботом |
| 7 | Меняются только `phone`, `contactPerson`, `contactEmail`, `deliveryAddress` |
| 8 | `UPDATE` создаёт одну заявку `PendingApproval` |
| 9 | Одобрение выполняет оператор в Baserow |
| 10 | Применение: контроль `version` и старых значений, `version + 1`, статус `Applied` или `Conflict` |

---

## 4. Модель данных

```mermaid
erDiagram
    CUSTOMERS ||--o{ UPDATEREQUESTS : "customerId"
    CUSTOMERS {
        text customerId
        text companyName
        text phone
        text contactPerson
        text contactEmail
        text deliveryAddress
        number version
        text authorizedSender
    }
    UPDATEREQUESTS {
        text requestId
        text transactionReference
        text customerId
        text sourceMessageId
        number expectedVersion
        text changesJson
        text status
        text errorMessage
    }
```

| Таблица | Поля |
|---|---|
| `Customers` | `customerId`, `companyName`, `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, `version`, `authorizedSender` |
| `UpdateRequests` | `requestId`, `transactionReference`, `customerId`, `sourceMessageId`, `expectedVersion`, `changesJson`, `status`, `errorMessage` |

**Создайте эти таблицы в своей базе Baserow** и укажите их id в `Data\Config.json`
(инструкция — [Baserow.md](Baserow.md)).

---

## 5. Обработка ошибок

| Тип | Письмо | Остановка |
|---|---|---|
| Бизнес-исключение | Помечается прочитанным, не повторяется | Нет |
| Системное исключение | Остаётся непрочитанным | После 2 подряд (`MaxConsecutiveSystemExceptions`) |

Подробнее — [HowItWorks.md](HowItWorks.md#исключения-и-повторы).

---

## 6. Требования безопасности

- Секреты только в ассетах Orchestrator: токен Baserow, webhook key n8n, id модели, доступ к почте.
- Тела запросов, значения изменений и полные тексты писем не пишутся в файловые логи исключений.
- Вебхук защищён заголовком и слушает только `127.0.0.1`.
- Используются синтетические данные.

---

## См. также

- [README проекта](../README.md)
- [Как работает робот](HowItWorks.md)
- [Тестовые письма](README-TestMails.md)
- [Baserow](Baserow.md)
- [n8n](n8n.md)
