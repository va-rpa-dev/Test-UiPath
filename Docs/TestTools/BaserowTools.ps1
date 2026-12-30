<#
.SYNOPSIS
    Функции Baserow для Send-скрипта (Send-Mails.ps1).

.DESCRIPTION
    Файл подключается точечным импортом: . (Join-Path $PSScriptRoot 'BaserowTools.ps1').
    Почтовые функции и тексты писем - в MailTools.ps1; здесь только Baserow:

      - токен из settings-baserow.json рядом со скриптами (поле BaserowToken); приоритет -
        параметр скрипта > переменная окружения BASEROW_API_TOKEN > settings-baserow.json;
      - запросы к таблице Customers: чтение, создание и правка строк;
      - Get-CustomerCards: две карточки для писем (Base и Other) из Baserow или из -CustomersFile.
#>

$ErrorActionPreference = 'Stop'
$script:UserAgent = 'TestUiPath-TestMails/1.0'

# ---------------------------------------------------------------- настройки ---

# Токен Baserow: параметр скрипта > переменная окружения BASEROW_API_TOKEN > settings-baserow.json.
function Get-BaserowSettings {
    param(
        [string]$SettingsFile,
        [string]$BaserowToken
    )

    $settingsPath = if ([string]::IsNullOrWhiteSpace($SettingsFile)) { Join-Path $PSScriptRoot 'settings-baserow.json' } else { $SettingsFile }

    $file = $null
    if (Test-Path -LiteralPath $settingsPath) {
        $raw = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8
        if (-not [string]::IsNullOrWhiteSpace($raw)) { $file = $raw | ConvertFrom-Json }
    }

    $token = ''
    if ($null -ne $file -and (@($file.PSObject.Properties.Name) -contains 'BaserowToken')) {
        $token = [string]$file.BaserowToken
    }

    $envToken = [Environment]::GetEnvironmentVariable('BASEROW_API_TOKEN')
    if (-not [string]::IsNullOrWhiteSpace($envToken)) { $token = $envToken }
    if (-not [string]::IsNullOrWhiteSpace($BaserowToken)) { $token = $BaserowToken }

    return [pscustomobject]@{
        Token         = $token.Trim()
        SettingsPath  = $settingsPath
        SettingsFound = ($null -ne $file)
    }
}

# ------------------------------------------------------------------ Baserow ---

function Invoke-JsonGetUtf8 {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][hashtable]$Headers
    )

    $response = Invoke-WebRequest -Method Get -Uri $Uri -Headers $Headers -UseBasicParsing -UserAgent $script:UserAgent
    $bytes = $response.RawContentStream.ToArray()
    $json = [System.Text.Encoding]::UTF8.GetString($bytes)
    return ($json | ConvertFrom-Json)
}

function Find-BaserowCustomer {
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$TableId,
        [Parameter(Mandatory)][string]$FieldId,
        [Parameter(Mandatory)][string]$CustomerId
    )

    $uri = '{0}/api/database/rows/table/{1}/?user_field_names=true&filter__field_{2}__equal={3}' -f $BaseUrl.TrimEnd('/'), $TableId, $FieldId, [System.Uri]::EscapeDataString($CustomerId)
    $headers = @{ Authorization = "Token $Token"; Accept = 'application/json' }
    $response = Invoke-JsonGetUtf8 -Uri $uri -Headers $headers
    return (@($response.results) | Select-Object -First 1)
}

function New-BaserowCustomer {
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$TableId,
        [Parameter(Mandatory)]$Fields
    )

    $uri = '{0}/api/database/rows/table/{1}/?user_field_names=true' -f $BaseUrl.TrimEnd('/'), $TableId
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($Fields | ConvertTo-Json -Compress))
    $headers = @{ Authorization = "Token $Token"; Accept = 'application/json' }
    return Invoke-RestMethod -Method Post -Uri $uri -Headers $headers -Body $bytes -ContentType 'application/json; charset=utf-8' -UserAgent $script:UserAgent
}

function Set-BaserowCustomerSender {
    param(
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$TableId,
        [Parameter(Mandatory)][int]$RowId,
        [Parameter(Mandatory)][string]$FieldName,
        [Parameter(Mandatory)][string]$Value
    )

    $uri = '{0}/api/database/rows/table/{1}/{2}/?user_field_names=true' -f $BaseUrl.TrimEnd('/'), $TableId, $RowId
    $body = @{}
    $body[$FieldName] = $Value
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Compress))
    $headers = @{ Authorization = "Token $Token"; Accept = 'application/json' }
    Invoke-RestMethod -Method Patch -Uri $uri -Headers $headers -Body $bytes -ContentType 'application/json; charset=utf-8' -UserAgent $script:UserAgent | Out-Null
}

function Get-CustomersFromFile {    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Не найден файл с карточками клиентов: $Path"
    }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    $parsed = $raw | ConvertFrom-Json
    if ($null -ne $parsed -and $parsed.PSObject.Properties.Name -contains 'results') {
        $parsed = $parsed.results
    }
    return @($parsed)
}

# Две карточки для писем: Base (authorizedSender = адрес ящика) и Other (чужой отправитель).
# -Sender - адрес ящика (с него уходят письма), -Token - токен Baserow; при -CustomersFile токен не нужен.
function Get-CustomerCards {
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][string]$Sender,
        [string]$Token,
        [string]$CustomersFile,
        [switch]$NoCardUpdate
    )

    $baserowBaseUrl = [string]$Config.URL.BaserowBaseUrl
    $customersTableId = [string]$Config.Baserow.CustomersTableId
    $customerIdFieldId = [string]$Config.Baserow.CustomerIdFieldId
    $senderField = [string]$Config.Customers.FieldAuthorizedSender
    if ([string]::IsNullOrWhiteSpace($senderField)) { $senderField = 'authorizedSender' }

    $smtpUser = $Sender
    $baserowToken = $Token

    $testCustomerId = 'C-900001'
    $testOtherCustomerId = 'C-900002'
    $otherSender = 'user.q5h4gy7d@example.com'
    if ($otherSender.ToLowerInvariant() -eq $smtpUser.ToLowerInvariant()) { $otherSender = 'user.lm2tq9av@example.com' }

    $base = $null
    $otherCard = $null

    if (-not [string]::IsNullOrWhiteSpace($CustomersFile)) {
        $customers = Get-CustomersFromFile -Path $CustomersFile
        $completeCards = @($customers | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.customerId) -and
            -not [string]::IsNullOrWhiteSpace([string]$_.authorizedSender) -and
            -not [string]::IsNullOrWhiteSpace([string]$_.contactEmail) -and
            (
                -not [string]::IsNullOrWhiteSpace([string]$_.phone) -or
                -not [string]::IsNullOrWhiteSpace([string]$_.deliveryAddress) -or
                -not [string]::IsNullOrWhiteSpace([string]$_.contactPerson)
            )
        })
        $base = $completeCards | Where-Object { ([string]$_.authorizedSender).Trim().ToLowerInvariant() -eq $smtpUser.ToLowerInvariant() } | Select-Object -First 1
        if ($null -eq $base) { $base = $completeCards | Select-Object -First 1 }
        if ($null -eq $base) { throw 'В файле карточек нет подходящей карточки: нужны customerId, authorizedSender, contactEmail и хотя бы одно из полей phone / deliveryAddress / contactPerson.' }
        if (([string]$base.authorizedSender).Trim().ToLowerInvariant() -ne $smtpUser.ToLowerInvariant()) {
            $base.authorizedSender = $smtpUser
            Write-Host ("Карточка {0}: authorizedSender принят равным адресу ящика ({1}); файл карточек не изменяется." -f ([string]$base.customerId).Trim(), $smtpUser)
        }
        $otherCard = $completeCards | Where-Object {
            ([string]$_.customerId).Trim() -ne ([string]$base.customerId).Trim() -and
            ([string]$_.authorizedSender).Trim().ToLowerInvariant() -ne $smtpUser.ToLowerInvariant()
        } | Select-Object -First 1
    }
    elseif (-not [string]::IsNullOrWhiteSpace($baserowToken)) {
        $base = Find-BaserowCustomer -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -FieldId $customerIdFieldId -CustomerId $testCustomerId
        if ($null -eq $base) {
            if ($NoCardUpdate) { throw ("В таблице Customers нет тестовой карточки {0}. Уберите -NoCardUpdate, чтобы скрипт создал её." -f $testCustomerId) }
            $fields = [ordered]@{ customerId = $testCustomerId; companyName = 'ООО «Северный Ветер»'; phone = '+7 906 662 95 60'; contactPerson = 'Казаков Евгений Вячеславович'; contactEmail = 'user.v9ia5nrg@example.com'; deliveryAddress = '395016, г. Новосибирск, ул. Менделеева, д. 4, офис 12'; version = 1 }
            $fields[$senderField] = $smtpUser
            $created = New-BaserowCustomer -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -Fields $fields
            $base = [pscustomobject]@{ id = $created.id; customerId = $testCustomerId; companyName = [string]$fields['companyName']; phone = [string]$fields['phone']; contactPerson = [string]$fields['contactPerson']; contactEmail = [string]$fields['contactEmail']; deliveryAddress = [string]$fields['deliveryAddress']; version = 1; authorizedSender = $smtpUser }
            Write-Host ("Тестовая карточка {0} создана в Customers (id {1}), authorizedSender = {2}." -f $testCustomerId, $base.id, $smtpUser)
        }
        elseif (([string]$base.authorizedSender).Trim().ToLowerInvariant() -ne $smtpUser.ToLowerInvariant()) {
            if ($NoCardUpdate) {
                Write-Warning ("Карточка {0}: authorizedSender = {1}, а письма уходят с {2}; робот увидит «чужого» отправителя." -f $testCustomerId, ([string]$base.authorizedSender).Trim(), $smtpUser)
            }
            else {
                Set-BaserowCustomerSender -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -RowId ([int]$base.id) -FieldName $senderField -Value $smtpUser
                $base.authorizedSender = $smtpUser
                Write-Host ("Тестовая карточка {0}: authorizedSender в Baserow обновлён на адрес ящика ({1})." -f $testCustomerId, $smtpUser)
            }
        }
        else {
            Write-Host ("Тестовая карточка {0} найдена в Customers (id {1})." -f $testCustomerId, $base.id)
        }

        $otherCard = Find-BaserowCustomer -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -FieldId $customerIdFieldId -CustomerId $testOtherCustomerId
        if ($null -eq $otherCard) {
            if (-not $NoCardUpdate) {
                $fields2 = [ordered]@{ customerId = $testOtherCustomerId; companyName = 'ООО «Ладога-Транс»'; phone = '+7 992 794 07 88'; contactPerson = 'Макарова Сабина Аркадьевна'; contactEmail = 'user.uhizabqi@example.com'; deliveryAddress = '529971, г. Санкт-Петербург, наб. реки Ломоносова, д. 58, офис 7'; version = 1 }
                $fields2[$senderField] = $otherSender
                $created2 = New-BaserowCustomer -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -Fields $fields2
                $otherCard = [pscustomobject]@{ id = $created2.id; customerId = $testOtherCustomerId; companyName = [string]$fields2['companyName']; authorizedSender = $otherSender }
                Write-Host ("Тестовая карточка {0} создана в Customers (id {1}), authorizedSender = {2}." -f $testOtherCustomerId, $otherCard.id, $otherSender)
            }
        }
        elseif (([string]$otherCard.authorizedSender).Trim().ToLowerInvariant() -eq $smtpUser.ToLowerInvariant() -and -not $NoCardUpdate) {
            Set-BaserowCustomerSender -Token $baserowToken -BaseUrl $baserowBaseUrl -TableId $customersTableId -RowId ([int]$otherCard.id) -FieldName $senderField -Value $otherSender
            $otherCard.authorizedSender = $otherSender
            Write-Host ("Тестовая карточка {0}: authorizedSender в Baserow обновлён на {1}." -f $testOtherCustomerId, $otherSender)
        }
    }
    else {
        throw 'Нет доступа к карточкам клиентов: задайте BaserowToken в settings-baserow.json (или переменную окружения BASEROW_API_TOKEN), либо параметр -CustomersFile.'
    }

    return [pscustomobject]@{
        Base        = $base
        Other       = $otherCard
        OtherSender = $otherSender
        SenderField = $senderField
        BaseUrl     = $baserowBaseUrl
        TableId     = $customersTableId
    }
}
