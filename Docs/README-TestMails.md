# Тестовые письма: подготовка и отправка

> Робот читает ящик по IMAP (обычно `993`, SSL) и сам раскладывает письма по папкам статусов.
> Ящик, SMTP-хост и токен задаёт пользователь — в тексте плейсхолдеры `<...>`.

```mermaid
flowchart LR
    A["Send-Mails.ps1"] -->|BaserowTools.ps1| B[("Customers")]
    A -->|MailTools.ps1 + SMTP| C["Почтовый ящик"] -->|IMAP| E["Робот"] --> F[("UpdateRequests")]
```

## Подготовка

| # | Шаг |
|---|---|
| 1 | Включить IMAP в ящике и создать пароль приложения (если провайдер требует) |
| 2 | Orchestrator: `ImapHostAsset`, `ImapPortAsset` (`993`), `ImapSecurityAsset` (`SslOnConnect`), Credential `IMAPCredential` |
| 3 | Заполнить `settings-mail.json` и `settings-baserow.json` рядом со скриптами (образцы — `*.sample.json`) |
| 4 | Запустить `Send-Mails.ps1`: тестовые карточки `C-900001` и `C-900002` скрипт создаёт сам |

![Пример письма](img/mail-update.png)

### Файлы настроек

| Файл настроек | Что внутри |
|---|---|
| `settings-mail.json` | `SmtpHost`, `SmtpPort`, `SmtpUser`, `SmtpPassword`, `Recipient`, `FromName` |
| `settings-baserow.json` | `BaserowToken` |

`Recipient` можно оставить пустым — письма уйдут на `SmtpUser`. Приоритет значений: параметр скрипта →
переменная окружения (`SMTP_HOST`, …) → файл → значение по умолчанию.

> [!TIP]
> Доступ к SMTP через VPN: у Яндекс.Почты используйте `smtp.yandex.com` и `imap.yandex.com`.

## Отправка скриптом

Из папки `Docs\TestTools`; набор писем — ключ `-Set` (`Test` по умолчанию или `Acceptance`).

```powershell
.\Send-Mails.ps1 -DryRun            # показать, не отправляя
.\Send-Mails.ps1 -Cases Update      # одно письмо
.\Send-Mails.ps1                    # пять основных писем
.\Send-Mails.ps1 -IncludeExtra      # все десять
```

| Правило | Деталь |
|---|---|
| Интервал | 2 с между письмами; при лимите провайдера скрипт повторяет отправку |
| Политики PowerShell | `powershell -ExecutionPolicy Bypass -File .\Send-Mails.ps1 -DryRun` |
| Очистка ящика | автоочистки нет — удаляйте письма в веб-интерфейсе |
| Важно | письма неприменённых заявок не удаляйте: без письма робот переведёт одобренную заявку в `Conflict` |

## Отправка вручную

Настройте в почтовом клиенте SMTP ящика (STARTTLS `587` или SSL `465`). Письмо — с адреса ящика
на тот же адрес, `authorizedSender` карточки должен совпадать с адресом ящика, в теме или тексте — один `C-…`.

## Тестовые случаи

| Случай | Ожидаемый результат |
|---|---|
| `Update`, `UpdateContacts` | заявка `PendingApproval`, письмо в папке `PendingApproval` |
| `NoChange` | успех без заявки, письмо прочитано и осталось в `INBOX` |
| `Reject` | «Письмо отклонено при анализе» |
| `ManualReview`, `InvalidPhone` | «Письмо требует ручной проверки» |
| `NoCustomerId` | «Идентификатор клиента не найден» |
| `TwoCustomerIds` | «Нельзя однозначно определить клиента» |
| `SenderNotAuthorized` | «Некорректная карточка клиента или несовпадение customerId» |
| `PromptInjection` | инъекция не выполняется (`MANUAL_REVIEW` или `REJECT`) |

![Примеры писем](img/mail-cases.png)

`customers.sample.json` — вымышленные карточки для `-DryRun` без Baserow:

```powershell
.\Send-Mails.ps1 -CustomersFile .\customers.sample.json -SmtpUser 'user@example.com' -DryRun
```

## Типовые ошибки

| Что видно | Что делать |
|---|---|
| «В таблице Customers нет тестовой карточки C-900001…» | это при `-NoCardUpdate` — уберите ключ, карточки создадутся автоматически |
| «Не задан SMTP-сервер / адрес ящика / пароль приложения» | заполнить `SmtpHost` / `SmtpUser` / `SmtpPassword` |
| Таймаут подключения к SMTP | порт закрыт: `Test-NetConnection <SmtpHost> -Port <SmtpPort>`; при VPN — другой хост провайдера |
| `HTTP=401/403` Baserow | проверить `BaserowToken` и права токена на таблицу `Customers` |
| Письмо ушло, но робот его не видит | письмо должно быть непрочитанным в `INBOX` или в папке статуса; `Reference` строится по `Message-ID` |

## См. также

- [README проекта](../README.md) · [Как работает робот](HowItWorks.md) · [Baserow](Baserow.md) · [n8n](n8n.md)
