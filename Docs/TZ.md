# Техническое задание

## 1. Цель

Извлекать из писем клиентов изменения контактных данных, проверять их и обновлять карточку клиента
**только после одобрения оператором**.

| Роль | Что делает |
|---|---|
| **Клиент** | Присылает письмо с новыми контактными данными и номером `C-…` |
| **Робот** | Читает почту, проверяет карточку, вызывает n8n/ИИ, создаёт заявку, применяет одобренное |
| **ИИ (через n8n)** | Только предлагает изменения — в Baserow ничего не пишет |
| **Оператор** | Ставит `Approved` в Baserow и тем самым принимает окончательное решение |

```mermaid
flowchart LR
    K["Клиент"] -->|"письмо с C-…"| R["Робот"]
    R -->|"вебхук"| I["ИИ через n8n"]
    I -->|"только предложение"| R
    R -->|"заявка PendingApproval"| B[("Baserow")]
    O["Оператор"] -->|"Approved"| B
    B -->|"одобренная заявка"| R
    R -->|"карточка обновлена"| B
```

## 2. Состав решения

| Слой | Технологии |
|---|---|
| Робот | UiPath Studio 26.10 (C#, Windows, .NET 10, State Machine) |
| Почта | IMAP / SMTP (MailKit), почтовый ящик пользователя |
| Данные | Baserow REST API: таблицы `Customers` и `UpdateRequests` |
| ИИ | n8n (Docker) → локальная модель, её id — в ассете `AiIdAsset` |
| Секреты | ассеты Orchestrator (папка из `Settings.OrchestratorQueueFolder`) |

> Адреса, токены и id таблиц в ТЗ не фиксируются — это параметры окружения.
> Полный список — [README проекта](../README.md#параметры-окружения).

## 3. Функциональные требования

| # | Требование |
|---|---|
| 1 | Одна транзакция — одно непрочитанное письмо |
| 2 | В письме ровно один `customerId` по шаблону `\bC-\d{5,10}\b` |
| 3 | В `Customers` одна карточка; отправитель равен `authorizedSender` |
| 4 | Заявка по письму уже есть → работаем по её статусу, ИИ не вызываем |
| 5 | ИИ возвращает `UPDATE`, `NO_CHANGE`, `MANUAL_REVIEW` или `REJECT` |
| 6 | Ответ проверяют n8n и повторно робот |
| 7 | Меняются только `phone`, `contactPerson`, `contactEmail`, `deliveryAddress` |
| 8 | `UPDATE` создаёт одну заявку в статусе `PendingApproval` |
| 9 | Одобрение выставляет оператор в Baserow (`status = Approved`) |
| 10 | Применение: контроль `version` и старых значений, `version + 1`, статус `Applied` или `Conflict` |

## 4. Модель данных

```mermaid
erDiagram
    CUSTOMERS ||--o{ UPDATE_REQUESTS : "customerId"

    CUSTOMERS {
        string customerId
        string companyName
        string phone
        string contactPerson
        string contactEmail
        string deliveryAddress
        int version
        string authorizedSender
    }

    UPDATE_REQUESTS {
        string requestId
        string transactionReference
        string customerId
        string sourceMessageId
        int expectedVersion
        string changesJson
        string status
        string errorMessage
    }
```

| Таблица | Поля |
|---|---|
| `Customers` | `customerId`, `companyName`, `phone`, `contactPerson`, `contactEmail`, `deliveryAddress`, `version`, `authorizedSender` |
| `UpdateRequests` | `requestId`, `transactionReference`, `customerId`, `sourceMessageId`, `expectedVersion`, `changesJson`, `status`, `errorMessage` |

Таблицы создаются в базе пользователя, их id указываются в `Data\Config.json` → [Baserow.md](Baserow.md).

## 5. Обработка ошибок

| Тип | Письмо | Остановка робота |
|---|---|---|
| Бизнес-исключение | помечается прочитанным, не повторяется | нет |
| Системное исключение | остаётся непрочитанным | после 2 подряд (`MaxConsecutiveSystemExceptions`) |

Подробнее — [HowItWorks.md](HowItWorks.md#исключения-и-повторы).

## 6. Требования безопасности

- Секреты только в ассетах Orchestrator: токен Baserow, webhook key n8n, id модели, доступ к почте.
- Тела запросов, значения изменений и тексты писем не пишутся в файловые логи исключений.
- Вебхук защищён заголовком `X-RPA-AI-Token` и слушает только `127.0.0.1`.
- Используются синтетические данные.

## См. также

- [README проекта](../README.md) · [Как работает робот](HowItWorks.md) · [Baserow](Baserow.md) · [n8n](n8n.md) · [Тестовые письма](README-TestMails.md)
