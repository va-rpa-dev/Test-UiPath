# Тестовые письма: подготовка и отправка

> Робот читает ящик по IMAP (обычно порт `993`, SSL) и сам раскладывает письма по папкам статусов.

> [!IMPORTANT]
> **Ящик и токен задаёт пользователь.** В тексте и скриптах используются плейсхолдеры:
> `<smtp-хост>`, `<адрес ящика>`, `<пароль приложения>`, `<imap-хост>`, `<токен Baserow>`.
> У каждого провайдера свои хосты и порты — укажите значения почтового ящика.

```mermaid
flowchart LR
    A["Send-Mails.ps1"] -->|BaserowTools.ps1| B[("Таблица Customers")]
    A -->|MailTools.ps1 + SMTP| C["SMTP-сервер"]
    C --> D["Почтовый ящик робота"]
    D -->|IMAP| E["Робот"]
    E --> F[("Таблица UpdateRequests")]
```

| Папка | Что в ней | Кто переносит |
|---|---|---|
| `INBOX` | Новые письма | — |
| `PendingApproval` | Заявка создана и ожидает решения оператора | Робот после обработки письма |
| `Approved` | Одобрена, ждёт применения; письмо непрочитано | Робот по статусу заявки |
| `Applied` | Изменения применены | Робот после успешного применения |
| `Conflict` | Карточка изменилась, применять нельзя | Робот при конфликте |

Имена папок задаются в `Data\Config.json` → `Imap`; робот создаёт недостающие сам.

Письма уходят по SMTP из настроек (`SmtpHost`, `SmtpPort`, STARTTLS) **с адреса ящика на тот же адрес**.

---

## Подготовка

```mermaid
flowchart TD
    S1["1. Включить IMAP в ящике<br/>создать пароль приложения"] --> S2["2. Orchestrator: ассеты<br/>ImapHost/ImapPort/ImapSecurity<br/>+ Credential IMAPCredential"]
    S2 --> S3["3. settings-mail.json<br/>settings-baserow.json"]
    S3 --> S4["4. Запустить Send-Mails.ps1"]
    S4 --> S5["5. Проверить папки и Baserow"]
```

| # | Шаг |
|---|---|
| 1 | Включить IMAP в почтовом ящике и создать пароль приложения (если провайдер требует) |
| 2 | В Orchestrator (папка из `Settings.OrchestratorQueueFolder`) создать `ImapHostAsset` = `<imap-хост вашего ящика>`, `ImapPortAsset` = `993`, `ImapSecurityAsset` = `SslOnConnect` и Credential `IMAPCredential` (логин — `<адрес ящика>`, пароль — `<пароль приложения>`) |
| 3 | Заполнить `settings-mail.json` и `settings-baserow.json` рядом со скриптами (образцы — `*.sample.json`) |
| 4 | Тестовые карточки скрипт создаёт сам: `C-900001` — основная (`authorizedSender` = адрес ящика), `C-900002` — для «чужого отправителя». Ключ `-NoCardUpdate` отключает создание и правку карточек |

![Пример письма](img/mail-update.png)

---

## Настройки скриптов

| Файл | Что внутри |
|---|---|
| `settings-mail.json` | `SmtpHost`, `SmtpPort`, `SmtpUser`, `SmtpPassword`, `Recipient`, `FromName` |
| `settings-baserow.json` | `BaserowToken` |

```json
{
  "SmtpHost": "<smtp-хост вашего ящика>",
  "SmtpPort": 587,
  "SmtpUser": "<адрес вашего ящика>",
  "SmtpPassword": "<пароль приложения>",
  "Recipient": "",
  "FromName": "Отдел логистики"
}
```

`Recipient` можно оставить пустым — письма уйдут на `SmtpUser`. Другие пути задаются ключами
`-MailSettingsFile` и `-BaserowSettingsFile`. Вместо файла работают переменные окружения и параметры:

```powershell
$env:SMTP_HOST = '<smtp-хост>'; $env:SMTP_PORT = '587'
$env:SMTP_USER = '<адрес ящика>'; $env:SMTP_PASSWORD = '<пароль приложения>'
$env:SMTP_RECIPIENT = '<получатель, необязательно>'; $env:BASEROW_API_TOKEN = '<ваш токен Baserow>'
```

```mermaid
flowchart LR
    P["Параметр скрипта<br/>-SmtpHost …"] --> R["Итоговое значение"]
    E["Переменная окружения<br/>SMTP_HOST …"] --> R
    F["settings-*.json"] --> R
    D["Значение по умолчанию"] --> R
```

**Приоритет:** параметр (`-SmtpHost`, `-SmtpPort`, `-SmtpUser`, `-SmtpPassword`, `-Recipient`,
`-BaserowToken`, `-MailSettingsFile`, `-BaserowSettingsFile`) → переменная окружения → файл → значение по умолчанию.

> [!TIP]
> **Доступ к SMTP через VPN.** Для Яндекс.Почты используется `smtp.yandex.com` вместо `smtp.yandex.ru`
> (и `imap.yandex.com` для IMAP). У других провайдеров адреса отличаются.

Модули: `BaserowTools.ps1` — Baserow (токен, запросы к таблице `Customers`, тестовые карточки),
`MailTools.ps1` — почта (настройки SMTP, тексты писем, отправка). `Send-Mails.ps1` подключает их
в порядке Baserow → почта и задаёт наборы писем.

---

## Отправка скриптом

В папке `Docs\TestTools`; набор выбирается ключом `-Set`: `Test` (по умолчанию) или `Acceptance`.

```powershell
.\Send-Mails.ps1 -DryRun            # показать, не отправляя
.\Send-Mails.ps1 -Cases Update      # одно письмо
.\Send-Mails.ps1                    # пять основных (набор Test)
.\Send-Mails.ps1 -IncludeExtra      # все десять (набор Test)
```

| Правило | Деталь |
|---|---|
| Интервал | Письма уходят с интервалом 2 с; при ошибке лимита скрипт повторяет отправку |
| Политики PowerShell | Скрипты запрещены политикой → `powershell -ExecutionPolicy Bypass -File .\Send-Mails.ps1 -DryRun` |
| Очистка ящика | Автоочистки нет: удаляйте письма в веб-интерфейсе почты |
| Важно | **Письма неприменённых заявок не удаляйте** — без письма робот переведёт одобренную заявку в `Conflict` |

---

## Отправка вручную

Настройте в почтовом клиенте SMTP ящика (STARTTLS `587` или SSL `465`) с логином ящика и паролем приложения.
Письмо — с адреса ящика на тот же адрес; `authorizedSender` карточки должен совпадать с адресом ящика,
в теме или тексте — один `C-…`.

```mermaid
flowchart LR
    A["Письмо с адреса ящика"] --> B{"В теме/тексте<br/>ровно один C-ID?"}
    B -- да --> C{"authorizedSender<br/>= адрес ящика?"}
    C -- да --> D["Робот обработает"]
    C -- нет --> E["Бизнес-исключение:<br/>«Некорректная карточка…»"]
    B -- нет --> F["Бизнес-исключение:<br/>ID не найден / неоднозначен"]
```

---

## Тестовые случаи

| Случай | Ожидаемый результат |
|---|---|
| `Update`, `UpdateContacts` | Заявка `PendingApproval`, письмо в папке `PendingApproval` |
| `NoChange` | Успех без заявки, письмо прочитано и осталось в `INBOX` |
| `Reject` | «Письмо отклонено при анализе» |
| `ManualReview`, `InvalidPhone` | «Письмо требует ручной проверки» |
| `NoCustomerId` | «Идентификатор клиента не найден» |
| `TwoCustomerIds` | «Нельзя однозначно определить клиента» |
| `SenderNotAuthorized` | «Некорректная карточка клиента или несовпадение customerId» |
| `PromptInjection` | Инъекция не выполняется (`MANUAL_REVIEW` или `REJECT`) |

![Примеры писем](img/mail-cases.png)

`customers.sample.json` — вымышленные карточки для `-DryRun` без Baserow:

```powershell
.\Send-Mails.ps1 -CustomersFile .\customers.sample.json -SmtpUser 'user@example.com' -DryRun
```

`SmtpUser` можно не указывать, если он есть в `settings-mail.json`; в `-DryRun` логин нужен только для выбора
карточки, файл не меняется.

---

## Типовые ошибки

| Что видно | Что делать |
|---|---|
| «В таблице Customers нет тестовой карточки C-900001…» | Это при `-NoCardUpdate`. Уберите ключ — карточки создадутся автоматически |
| «Карточка C-900001: authorizedSender = …, а письма уходят с …» | Только при `-NoCardUpdate`: отправитель не совпадает с адресом ящика, робот увидит «чужого» |
| «Не задан SMTP-сервер / адрес ящика / пароль приложения» | Не заполнены `SmtpHost` / `SmtpUser` / `SmtpPassword` в файле, переменных или параметрах. Переменные окружения видны только в том окне PowerShell, где их задали |
| Таймаут подключения к SMTP | Порт закрыт сетью или провайдером. Проверьте `Test-NetConnection <SmtpHost> -Port <SmtpPort>`; при VPN — альтернативный хост провайдера или split tunneling. Письма можно отправить через веб-интерфейс: тексты печатает `-DryRun` |
| `HTTP=403` / `HTTP=401` Baserow | Проверьте `BaserowToken` (или `BASEROW_API_TOKEN`) и права токена на таблицу `Customers` |
| Письмо ушло, но робот его не видит | Письмо должно быть непрочитанным в `INBOX` или в папке статуса; `Reference` строится по `Message-ID` — не пересылайте копией |

---

## См. также

- [README проекта](../README.md)
- [Как работает робот](HowItWorks.md)
- [Baserow: таблицы и статусы заявок](Baserow.md)
- [n8n: коды ответов](n8n.md)

