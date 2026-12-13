#requires -Version 7.2
# These tests require no key, never ask the OS to sign, and never start the candidate.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$exe = Join-Path $root 'candidate\OfficeCleaner.exe'
$sha = [IO.File]::ReadAllText((Join-Path $root 'candidate\SHA256.txt')).Trim()
$publish = Join-Path $root 'signing\Publish-OfficeCleaner.ps1'
$pilot = Join-Path $root 'qa\Test-Pilot.ps1'
function Assert-Refused([string]$Label, [string]$Message, [scriptblock]$Action) {
    $caught = $false
    try { & $Action | Out-Null } catch {
        if (!$_.Exception.Message.Contains($Message)) { throw }
        $caught = $true
    }
    if (!$caught) { throw "Не сработал запрет. $Label" }
    "PASS  $Label"
}
if ($sha -notmatch '\A[A-F0-9]{64}\z' -or (Get-FileHash -LiteralPath $exe).Hash -ne $sha) { throw 'Изменён входной файл.' }
if ((Get-AuthenticodeSignature -LiteralPath $exe).Status -ne 'NotSigned') { throw 'Для отрицательных тестов нужен неподписанный оригинал.' }
$bad = '0' * 64
$thumb = '0' * 40
Assert-Refused 'Сборка не заменяет файл' 'Output already exists' { & (Join-Path $root 'src\Build-Portable.ps1') -OutputPath $exe }
Assert-Refused 'Чужой хеш не принят к подписи' 'утверждённый SHA-256' { & $publish -Sign -ApprovedSHA256 $bad }
Assert-Refused 'Нет автоматического выбора ключа' 'отпечаток' { & $publish -Sign -ApprovedSHA256 $sha }
Assert-Refused 'Без службы времени выпуск отменён' 'RFC 3161' { & $publish -Sign -ApprovedSHA256 $sha -Thumbprint $thumb -ExpectedSigner 'TEST' }
Assert-Refused 'Адрес HTTP отклонён до подключения' 'RFC 3161' { & $publish -Sign -ApprovedSHA256 $sha -Thumbprint $thumb -ExpectedSigner 'TEST' -TimestampUrl 'http://example.invalid' }
foreach ($url in 'https://example.invalid/?token=test','https://user@example.invalid/','https://example.invalid/#value','relative-url') {
    Assert-Refused 'Адрес с параметрами, именем, фрагментом или без схемы отклонён до подключения' 'RFC 3161' {
        & $publish -Sign -ApprovedSHA256 $sha -Thumbprint $thumb -ExpectedSigner 'TEST' -TimestampUrl $url
    }
}
Assert-Refused 'Перенос строки в отпечатке отклонён' 'отпечаток' {
    & $publish -Sign -ApprovedSHA256 $sha -Thumbprint ($thumb + [char]10) -ExpectedSigner 'TEST' -TimestampUrl 'https://example.invalid'
}
$previousExit = $global:LASTEXITCODE
Assert-Refused 'Неподписанный файл отклонён до запуска' 'Предварительная проверка не пройдена' {
    & $pilot -Path $exe -ExpectedSHA256 $sha -ExpectedThumbprint $thumb -ExpectedSigner 'TEST'
}
# The negative QA probe intentionally returns 1 for an unsigned executable.
# Do not leak its status to CI once that precise expected outcome was checked.
if ($global:LASTEXITCODE -ne 1) { throw 'Expected an explicit unsigned-file rejection (exit 1).' }
$global:LASTEXITCODE = $previousExit
if ((Get-FileHash -LiteralPath $exe).Hash -ne $sha) { throw 'Изменён исходный EXE.' }
'PASS  Исходная сборка не изменилась'
