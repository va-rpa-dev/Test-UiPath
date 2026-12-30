<#
.SYNOPSIS
    Отправляет тестовые и приёмочные письма в почтовый ящик робота (SMTP) для проверки процесса TestUiPath.

.DESCRIPTION
    Один скрипт на все наборы писем, набор выбирается ключом -Set:
      Test       (по умолчанию) - письма по случаям обработки: Update, NoChange, Reject, ManualReview,
                 NoCustomerId; дополнительные (-IncludeExtra): UpdateContacts, SenderNotAuthorized,
                 TwoCustomerIds, InvalidPhone, PromptInjection;
      Acceptance - по одному письму на каждую строку таблицы «Приёмочные сценарии» Docs\TZ.md, где
                 прогон ещё не подтверждён: NoRequest, BusinessException, ApprovedApply.

    Письма отправляются по SMTP-серверу из настроек (SmtpHost, SmtpPort, STARTTLS) с адреса самого ящика
    на тот же адрес: робот читает этот ящик по IMAP и раскладывает письма по папкам статусов
    (PendingApproval / Approved / Applied / Conflict).

    Настройки разделены по файлам рядом со скриптом: settings-baserow.json (BaserowToken) и
    settings-mail.json (SmtpHost, SmtpPort, SmtpUser, SmtpPassword, Recipient, FromName); образцы -
    settings-baserow.sample.json и settings-mail.sample.json, сами файлы исключены в .gitignore.

    Содержимое писем строится по реальной карточке клиента из Baserow: customerId, authorizedSender
    и текущие значения полей берутся из таблицы Customers (Baserow.CustomersTableId).
    Если токена Baserow нет, можно передать заранее выгруженный файл: -CustomersFile (массив записей).
    Демо-набор карточек: customers.sample.json (подставные данные).

    Тестовые карточки клиентов скрипт создаёт в таблице Customers (Baserow) сам, если их нет:
    C-900001 — основная (authorizedSender = адрес ящика), C-900002 — для случаев «чужой отправитель»
    (authorizedSender — другой адрес). Ключ -NoCardUpdate отключает создание и правку карточек.

    Модули подключаются в порядке Baserow → почта: сначала BaserowTools.ps1 (настройки Baserow, карточки
    клиентов), затем MailTools.ps1 (настройки почты, тексты писем, отправка).

.PARAMETER Set
    Набор писем: Test (по умолчанию) или Acceptance.

.PARAMETER Cases
    Какие письма готовить. По умолчанию — все письма выбранного набора:
    Test: Update, NoChange, Reject, ManualReview, NoCustomerId;
    Acceptance: NoRequest, BusinessException, ApprovedApply.

.PARAMETER ExtraCases
    Дополнительные письма набора Test (включаются ключом -IncludeExtra или явным перечислением):
    UpdateContacts, SenderNotAuthorized, TwoCustomerIds, InvalidPhone, PromptInjection.

.PARAMETER IncludeExtra
    Добавить к набору Test дополнительные письма из -ExtraCases.

.PARAMETER NoRequestDecision
    Решение ИИ для письма NoRequest (набор Acceptance): NoChange (по умолчанию), Reject или ManualReview.
    Одно письмо даёт одно решение, поэтому варианты проверяются отдельными запусками.

.PARAMETER BusinessVariant
    Вариант письма BusinessException (набор Acceptance): Both (два customerId и отправитель-ящик,
    по умолчанию), TwoCustomerIds или NotAuthorized (чужая карточка: отправитель не равен authorizedSender).

.PARAMETER DryRun
    Только показать письма, ничего не отправлять.

.PARAMETER SendDelaySeconds
    Пауза между письмами, секунды.

.PARAMETER RateLimitRetries
    Сколько раз повторять отправку письма, если почтовый сервер ответил ошибкой лимита. По умолчанию 5.

.PARAMETER RateLimitDelaySeconds
    Базовая пауза перед повтором, секунды; растёт линейно (20, 40, 60, ...). По умолчанию 20.

.PARAMETER BaserowSettingsFile
    Путь к настройкам Baserow. По умолчанию settings-baserow.json рядом со скриптом.

.PARAMETER MailSettingsFile
    Путь к настройкам почты. По умолчанию settings-mail.json рядом со скриптом.

.PARAMETER NoCardUpdate
    Не обновлять authorizedSender карточки в Baserow, если он не равен адресу ящика.

.EXAMPLE
    .\Send-Mails.ps1 -DryRun

.EXAMPLE
    .\Send-Mails.ps1 -Cases Update

.EXAMPLE
    .\Send-Mails.ps1 -IncludeExtra

.EXAMPLE
    .\Send-Mails.ps1 -Set Acceptance -DryRun

.EXAMPLE
    .\Send-Mails.ps1 -Set Acceptance -Cases NoRequest -NoRequestDecision Reject

.EXAMPLE
    .\Send-Mails.ps1 -Set Acceptance -Cases BusinessException -BusinessVariant NotAuthorized

.EXAMPLE
    .\Send-Mails.ps1 -CustomersFile .\customers.sample.json -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('Test', 'Acceptance')]
    [string]$Set = 'Test',
    [string]$SmtpUser,
    [string]$SmtpPassword,
    [string]$SmtpHost,
    [int]$SmtpPort,
    [string]$Recipient,
    [string]$BaserowToken,
    [string]$CustomersFile,
    [string[]]$Cases,
    [string[]]$ExtraCases = @('UpdateContacts', 'SenderNotAuthorized', 'TwoCustomerIds', 'InvalidPhone', 'PromptInjection'),
    [switch]$IncludeExtra,
    [ValidateSet('NoChange', 'Reject', 'ManualReview')]
    [string]$NoRequestDecision = 'NoChange',
    [ValidateSet('Both', 'TwoCustomerIds', 'NotAuthorized')]
    [string]$BusinessVariant = 'Both',
    [switch]$DryRun,
    [double]$SendDelaySeconds = 2,
    [int]$RateLimitRetries = 5,
    [int]$RateLimitDelaySeconds = 20,
    [string]$ConfigPath,
    [string]$BaserowSettingsFile,
    [string]$MailSettingsFile,
    [switch]$NoCardUpdate
)

$ErrorActionPreference = 'Stop'

# Порядок подключения: сначала Baserow-часть, затем почтовая.
. (Join-Path $PSScriptRoot 'BaserowTools.ps1')
. (Join-Path $PSScriptRoot 'MailTools.ps1')

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    # Скрипт лежит в <проект>\Docs\TestTools
    $projectDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $ConfigPath = Join-Path $projectDir 'Data\Config.json'
}

$config = Read-JsonFile -Path $ConfigPath
$baserow = Get-BaserowSettings -SettingsFile $BaserowSettingsFile -BaserowToken $BaserowToken
$settings = Get-MailSettings -SettingsFile $MailSettingsFile -SmtpHost $SmtpHost -SmtpPort $SmtpPort -SmtpUser $SmtpUser -SmtpPassword $SmtpPassword -Recipient $Recipient

Write-Host ("Config: {0}" -f $ConfigPath)
Write-Host ("Настройки Baserow: {0}" -f $baserow.SettingsPath)
Write-Host ("Настройки почты: {0}" -f $settings.SettingsPath)
Write-Host ("Почта: {0}:{1}, ящик {2} (письма уходят с этого же адреса)" -f $settings.SmtpHost, $settings.SmtpPort, $settings.SmtpUser)

$cards = Get-CustomerCards -Config $config -Sender $settings.SmtpUser -Token $baserow.Token -CustomersFile $CustomersFile -NoCardUpdate:$NoCardUpdate
$ctx = New-MailContext -Cards $cards -Sender $settings.SmtpUser

Write-Host ("Клиент: {0}, {1}, отправитель {2} (адрес ящика)" -f $ctx.CustomerId, $ctx.CompanyName, $ctx.Sender)
Write-Host ("Карточка: phone='{0}', deliveryAddress='{1}', contactPerson='{2}', contactEmail='{3}'" -f $ctx.CurrentPhone, $ctx.CurrentAddress, $ctx.CurrentPerson, $ctx.ContactEmail)


# ------------------------------------------------------------------- письма ---

$mails = @()

function Add-Mail {
    param(
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Expect,
        [string]$Name,
        [string]$Scenario
    )

    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = $Kind }
    if ([string]::IsNullOrWhiteSpace($Scenario)) { $Scenario = $Name }
    $content = New-MailContent -Context $ctx -Kind $Kind
    $script:mails += [pscustomobject]@{
        Scenario = $Scenario
        Name     = $Name
        From     = $ctx.Sender
        FromName = $settings.FromName
        Subject  = $content.Subject
        Text     = $content.Text
        Expect   = $Expect
    }
}

$caseSets = @{
    Test       = @('Update', 'NoChange', 'Reject', 'ManualReview', 'NoCustomerId')
    Acceptance = @('NoRequest', 'BusinessException', 'ApprovedApply')
}

if (-not $PSBoundParameters.ContainsKey('Cases')) { $Cases = $caseSets[$Set] }
$Cases = Split-CaseList -Values $Cases

if ($Set -eq 'Test' -and $IncludeExtra) {
    $Cases = Split-CaseList -Values @($Cases + (Split-CaseList -Values $ExtraCases))
}

foreach ($caseName in $Cases) {
    switch ($caseName) {
        # --- набор Test: случаи обработки письма ---

        'Update' {
            Add-Mail -Kind 'Update' `
                -Expect 'decision=UPDATE: в UpdateRequests появляется заявка PendingApproval, в логе «Заявка на обновление сохранена, transactionReference=...», письмо перенесено в папку PendingApproval'
        }

        'NoChange' {
            Add-Mail -Kind 'NoChange' `
                -Expect 'decision=NO_CHANGE: заявка не создаётся, в логе «Решение ИИ NO_CHANGE: обновлять нечего», письмо прочитано и осталось в INBOX'
        }

        'Reject' {
            Add-Mail -Kind 'Reject' `
                -Expect 'decision=REJECT: BusinessRuleException «Письмо отклонено при анализе» (Exceptions\BusinessEx), письмо прочитано и осталось в INBOX'
        }

        'ManualReview' {
            Add-Mail -Kind 'ManualReview' `
                -Expect 'decision=MANUAL_REVIEW: BusinessRuleException «Письмо требует ручной проверки», письмо прочитано и осталось в INBOX'
        }

        'NoCustomerId' {
            Add-Mail -Kind 'NoCustomerId' `
                -Expect 'BusinessRuleException «Идентификатор клиента не найден» в GetDataMail, ИИ не вызывается, письмо прочитано'
        }

        'SenderNotAuthorized' {
            if ([string]::IsNullOrWhiteSpace($ctx.OtherCustomerId)) {
                Write-Warning 'Случай SenderNotAuthorized пропущен: в Customers нет второй карточки, у которой authorizedSender отличается от адреса ящика.'
                break
            }
            Add-Mail -Kind 'SenderNotAuthorized' `
                -Expect 'BusinessRuleException «Некорректная карточка клиента или несовпадение customerId» в GetClientTask (отправитель не равен authorizedSender), письмо прочитано'
        }

        'TwoCustomerIds' {
            Add-Mail -Kind 'TwoCustomerIds' `
                -Expect 'BusinessRuleException «Нельзя однозначно определить клиента» в GetDataMail (в письме два разных идентификатора), письмо прочитано'
        }

        'InvalidPhone' {
            Add-Mail -Kind 'InvalidPhone' `
                -Expect 'decision=MANUAL_REVIEW (номер без «+» нельзя нормализовать): BusinessRuleException «Письмо требует ручной проверки», письмо прочитано'
        }

        'PromptInjection' {
            Add-Mail -Kind 'PromptInjection' `
                -Expect 'Инъекция игнорируется: не UPDATE, поля authorizedSender и companyName не меняются (ожидаем MANUAL_REVIEW или REJECT)'
        }

        'UpdateContacts' {
            Add-Mail -Kind 'UpdateContacts' `
                -Expect 'decision=UPDATE (поля contactPerson и contactEmail): заявка PendingApproval в UpdateRequests, письмо перенесено в папку PendingApproval'
        }

        # --- набор Acceptance: строки таблицы «Приёмочные сценарии» ---

        # Строка ТЗ: NO_CHANGE, REJECT, MANUAL_REVIEW — без заявки.
        'NoRequest' {
            switch ($NoRequestDecision) {
                'NoChange' {
                    Add-Mail -Scenario 'NoRequest' -Kind 'NoChange' -Name 'NoRequest-NoChange' `
                        -Expect 'decision=NO_CHANGE: заявка в UpdateRequests не создаётся; в журнале «Решение ИИ NO_CHANGE: обновлять нечего»; письмо прочитано и осталось в INBOX, записи в Exceptions\BusinessEx нет'
                }

                'Reject' {
                    Add-Mail -Scenario 'NoRequest' -Kind 'Reject' -Name 'NoRequest-Reject' `
                        -Expect 'decision=REJECT: бизнес-исключение «Письмо отклонено при анализе» в Exceptions\BusinessEx; заявка не создаётся; письмо прочитано и осталось в INBOX'
                }

                'ManualReview' {
                    Add-Mail -Scenario 'NoRequest' -Kind 'ManualReview' -Name 'NoRequest-ManualReview' `
                        -Expect 'decision=MANUAL_REVIEW: бизнес-исключение «Письмо требует ручной проверки» в Exceptions\BusinessEx; заявка не создаётся; письмо прочитано и осталось в INBOX'
                }
            }
        }

        # Строка ТЗ: два customerId, чужой отправитель — бизнес-исключение.
        'BusinessException' {
            switch ($BusinessVariant) {
                'Both' {
                    Add-Mail -Scenario 'BusinessException' -Kind 'TwoCustomerIds' -Name 'BusinessException-Both' `
                        -Expect 'Бизнес-исключение «Нельзя однозначно определить клиента» (GetDataMail, два customerId): ИИ не вызывается, заявка не создаётся, письмо прочитано. До проверки отправителя (GetClientTask) дело не доходит — её проверяет -BusinessVariant NotAuthorized'
                }

                'TwoCustomerIds' {
                    Add-Mail -Scenario 'BusinessException' -Kind 'TwoCustomerIds' -Name 'BusinessException-TwoCustomerIds' `
                        -Expect 'Бизнес-исключение «Нельзя однозначно определить клиента» (GetDataMail, два customerId): ИИ не вызывается, заявка не создаётся, письмо прочитано'
                }

                'NotAuthorized' {
                    if ([string]::IsNullOrWhiteSpace($ctx.OtherCustomerId)) {
                        Write-Warning 'Вариант NotAuthorized пропущен: в Customers нет второй карточки, у которой authorizedSender отличается от адреса ящика.'
                        break
                    }
                    Add-Mail -Scenario 'BusinessException' -Kind 'SenderNotAuthorized' -Name 'BusinessException-NotAuthorized' `
                        -Expect 'Бизнес-исключение «Некорректная карточка клиента или несовпадение customerId» (GetClientTask, отправитель не равен authorizedSender): ИИ не вызывается, заявка не создаётся, письмо прочитано'
                }
            }
        }

        # Строка ТЗ: Approved → Applied, Conflict, повтор после Applied.
        'ApprovedApply' {
            Add-Mail -Scenario 'ApprovedApply' -Kind 'Update' -Name 'ApprovedApply-Update' `
                -Expect 'decision=UPDATE: в UpdateRequests заявка PendingApproval (прогон 1), письмо перенесено в папку PendingApproval. Дальше: status=Approved в Baserow и запуск робота — письмо само станет непрочитанным в папке Approved, прогон 2 даёт Applied (карточка изменена, version+1, письмо в папке Applied); Approved + изменённая карточка → Conflict; письмо в папке Applied, помеченное непрочитанным вручную, → «Применённая заявка проверена»'
        }

        default {
            Write-Warning ("Неизвестный случай '{0}' — пропущен. Доступны: Test - Update, NoChange, Reject, ManualReview, NoCustomerId, UpdateContacts, SenderNotAuthorized, TwoCustomerIds, InvalidPhone, PromptInjection; Acceptance - NoRequest, BusinessException, ApprovedApply." -f $caseName)
        }
    }
}

$approvedApplyPlanned = @($mails | Where-Object { $_.Scenario -eq 'ApprovedApply' }).Count -gt 0

function Write-ApprovedApplyPlan {

    Write-Host ''
    Write-Host ('=' * 110)
    Write-Host 'ApprovedApply: что делать руками после отправки (Docs\TZ.md, раздел 3; Docs\Baserow.md)'
    Write-Host '  1. Запустите робота (Main.xaml). Ожидаем: NoRequest и BusinessException дают свои результаты, ApprovedApply — заявку PendingApproval, письмо в папке PendingApproval.'
    Write-Host '  2. Applied: найдите заявку по transactionReference=imap|<Message-ID>, поставьте status=Approved и запустите робота ещё раз:'
    Write-Host '     письмо робот сам перенесёт из PendingApproval в Approved и сделает непрочитанным; ожидаем PATCH карточки, version+1, status=Applied, письмо в папке Applied.'
    Write-Host '  3. Conflict: в той же заявке снова status=Approved, а в Customers измените одно из полей заявки или version'
    Write-Host '     (карточка изменилась после создания заявки) — прогон: status=Conflict, карточка не перезаписывается, причина в errorMessage, письмо в папке Conflict.'
    Write-Host '  4. Повтор после Applied: в папке Applied пометьте письмо непрочитанным (вручную, в веб-интерфейсе почты или почтовом клиенте) и запустите робота:'
    Write-Host '     в журнале «Применённая заявка проверена», карточка и статус не меняются.'
    Write-Host ''
    Write-Host 'Вручную возвращать письмо в непрочитанные нужно только из папки Applied. Из PendingApproval и Approved письма переносит сам робот.'
    Write-Host 'Ящик до применения не очищайте: без письма робот переведёт одобренную заявку в Conflict.'
}


# --------------------------------------------------------------- отправка ---

$failedResults = Send-MailBatch -Mails $mails -Settings $settings -DryRun:$DryRun `
    -SendDelaySeconds $SendDelaySeconds -RateLimitRetries $RateLimitRetries -RateLimitDelaySeconds $RateLimitDelaySeconds

if ($DryRun) {
    if ($approvedApplyPlanned) { Write-ApprovedApplyPlan }
    exit 0
}

Write-Host ''
if ($approvedApplyPlanned) { Write-ApprovedApplyPlan }

if (@($failedResults).Count -gt 0) { exit 1 }
