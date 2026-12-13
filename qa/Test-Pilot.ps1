#requires -Version 5.1
# Run only on a designated pilot machine with an independently supplied hash and publisher.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-fA-F]{64}\z')][string]$ExpectedSHA256,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ExpectedSigner,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-fA-F]{40}\z')][string]$ExpectedThumbprint,
    [switch]$OnlineRevocation,
    [switch]$RunSelfTest
)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($ExpectedSigner)) { throw 'Не задан издатель.' }
$exe = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
if ($exe -notmatch '^[A-Za-z]:\\[^:]*\\OfficeCleaner\.exe$') { throw 'Выберите распакованный локальный файл OfficeCleaner.exe.' }
$log = Join-Path $PSScriptRoot ('check-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,6) + '.txt')
& (Join-Path $PSScriptRoot 'Test-OfficeCleaner.ps1') -Path $exe -ExpectedSHA256 $ExpectedSHA256 -ExpectedSigner $ExpectedSigner -ReportPath $log -OnlineRevocation:$OnlineRevocation
if ($LASTEXITCODE -ne 0) { throw 'Предварительная проверка не пройдена. Запуск запрещён.' }
$locked = $null
$result = 'Итоговая проверка не завершена. Запуск запрещён.'
try {
    $locked = [IO.File]::Open($exe,'Open','Read','Read')
    if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $ExpectedSHA256) { throw 'Файл изменился после проверки.' }
    $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    if ($version.FileVersion -ne '1.1.2.0' -or $version.ProductName -ne 'OfficeCleaner') { throw 'Ожидался OfficeCleaner 1.1.2.' }
    $auth = Get-AuthenticodeSignature -LiteralPath $exe
    if ($auth.Status -ne 'Valid' -or $auth.SignatureType -ne 'Authenticode' -or !$auth.TimeStamperCertificate -or $auth.SignerCertificate.Thumbprint -ne $ExpectedThumbprint -or
        $auth.SignerCertificate.GetNameInfo('SimpleName',$false) -ne $ExpectedSigner) { throw 'Проверьте подпись, сертификат и отметку времени.' }
    $proof = @("SHA-256 $ExpectedSHA256", "Версия $($version.FileVersion). Подпись и отпечаток подтверждены.",
        "Отпечаток сертификата службы времени $($auth.TimeStamperCertificate.Thumbprint)")
    [IO.File]::AppendAllLines($log, [string[]]$proof, [Text.Encoding]::UTF8)
    if (!$RunSelfTest) { $result = 'Файл проверен. Самопроверка запуска не запрошена.'; return }
    $result = 'Не удалось запустить самопроверку.'
    $p = Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
    try {
        if (!$p.WaitForExit(45000)) { $result = 'Таймаут самопроверки.'; $p.Kill(); throw $result }
        $result = "Самопроверка запуска, код $($p.ExitCode)."
        if ($p.ExitCode -ne 0) { throw $result }
    } finally { $p.Dispose() }
} finally {
    if ($locked) { $locked.Dispose() }
    [IO.File]::AppendAllText($log,($result + [Environment]::NewLine),[Text.Encoding]::UTF8)
    Write-Output $result
}
