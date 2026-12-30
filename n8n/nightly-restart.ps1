# Ночной перезапуск n8n: при старте выполняется VACUUM (DB_SQLITE_VACUUM_ON_STARTUP=true).
$log = Join-Path $env:USERPROFILE 'Backups\n8n\nightly-restart.log'

$output = docker restart n8n 2>&1 | Out-String
$code = $LASTEXITCODE

Add-Content -Path $log -Encoding UTF8 -Value ('{0} exit={1} {2}' -f (Get-Date -Format 's'), $code, $output.Trim())
exit $code
