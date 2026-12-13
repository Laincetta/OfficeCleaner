#requires -Version 7.2
# By default, inspect only. No signing without an explicitly approved input and certificate.
[CmdletBinding()]
param(
    [switch]$Sign,
    [ValidateSet('CurrentUser','LocalMachine')][string]$Store='CurrentUser',
    [string]$Thumbprint,
    [string]$ExpectedSigner,
    [string]$ApprovedSHA256,
    [uri]$TimestampUrl
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$inputFile = Join-Path $root 'candidate\OfficeCleaner.exe'
$pin = [IO.File]::ReadAllText((Join-Path $root 'candidate\SHA256.txt')).Trim()
if ($pin -cnotmatch '\A[A-F0-9]{64}\z') { throw 'Неверный формат эталонного SHA-256.' }
if ((Get-FileHash -LiteralPath $inputFile -Algorithm SHA256).Hash -ne $pin) { throw 'SHA-256 кандидата изменился. Выпуск остановлен.' }
if ((Get-AuthenticodeSignature -LiteralPath $inputFile).Status -ne 'NotSigned') { throw 'Для этого шага нужен исходный неподписанный кандидат.' }
[void](& (Join-Path $root 'src\Verify-Portable.ps1') -Path $inputFile)
Write-Host "OfficeCleaner 1.1.2.0, ресурсы и SHA-256 совпадают ($pin)."
function Test-CodeKey($Cert) {
    $eku = @($Cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' } | ForEach-Object { $_.EnhancedKeyUsages } | ForEach-Object { $_.Value })
    return ($Cert.HasPrivateKey -and $Cert.NotBefore -le (Get-Date) -and $Cert.NotAfter -gt (Get-Date) -and
        '1.3.6.1.5.5.7.3.3' -in $eku -and $Cert.Subject -ne $Cert.Issuer)
}
if (!$Sign) {
    [void](& (Join-Path $PSScriptRoot 'Get-SignTool.ps1'))
    $found = 0
    foreach ($scope in 'CurrentUser','LocalMachine') {
        $keys = @(Get-ChildItem -LiteralPath "Cert:\$scope\My" -CodeSigningCert | Where-Object { Test-CodeKey $_ })
        Write-Host "$scope\My - подходящих по назначению и сроку сертификатов с ключом $($keys.Count)"
        $found += $keys.Count
    }
    if (!$found) { throw 'Нет доступного сертификата Code Signing с ключом. Пакет для сотрудников не создан.' }
    Write-Host 'Предварительные проверки пройдены. Сертификат для выпуска должен отдельно утвердить владелец ключа. Файл не подписан.'
    return
}
if ($ApprovedSHA256 -notmatch '\A[a-fA-F0-9]{64}\z' -or $ApprovedSHA256 -ne $pin) { throw 'Укажите утверждённый SHA-256 из независимого источника.' }
if ($Thumbprint -notmatch '\A[a-fA-F0-9]{40}\z' -or [string]::IsNullOrWhiteSpace($ExpectedSigner)) { throw 'Нужны отпечаток и точное имя утверждённого издателя.' }
if (!$TimestampUrl -or !$TimestampUrl.IsAbsoluteUri -or $TimestampUrl.Scheme -ne 'https' -or
    $TimestampUrl.UserInfo -or $TimestampUrl.Fragment -or $TimestampUrl.Query) { throw 'Нужен адрес HTTPS службы времени RFC 3161 без ключей и параметров.' }
$tool = & (Join-Path $PSScriptRoot 'Get-SignTool.ps1')
$cert = Get-Item -LiteralPath "Cert:\$Store\My\$Thumbprint"
if (!(Test-CodeKey $cert) -or $cert.GetNameInfo('SimpleName',$false) -ne $ExpectedSigner -or
    $cert.Thumbprint -ne $Thumbprint) { throw 'Не совпадает издатель, назначение или срок сертификата.' }
$chain = [Security.Cryptography.X509Certificates.X509Chain]::new()
try {
    $chain.ChainPolicy.RevocationMode = 'Online'
    $chain.ChainPolicy.RevocationFlag = 'ExcludeRoot'
    $chain.ChainPolicy.UrlRetrievalTimeout = [TimeSpan]::FromSeconds(15)
    [void]$chain.ChainPolicy.ApplicationPolicy.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
    if (!$chain.Build($cert)) { throw 'Невозможно подтвердить доверие к сертификату и проверить отзыв.' }
} finally { $chain.Dispose() }

$final = Join-Path $root 'pilot-1.1.2'
if (Test-Path -LiteralPath $final) { throw 'Каталог пилота уже существует. Перезапись запрещена.' }
$work = Join-Path $root ('staging-' + [Guid]::NewGuid().ToString('N'))
$files = Join-Path $work 'OfficeCleaner'
[void][IO.Directory]::CreateDirectory($files)
$exe = Join-Path $files 'OfficeCleaner.exe'
[IO.File]::Copy($inputFile,$exe,$false)
if ((Get-FileHash -LiteralPath $exe).Hash -ne $pin) { throw 'Изменение файла при копировании.' }
$arguments = @('sign','/s','My','/fd','SHA256','/sha1',$Thumbprint,'/tr',$TimestampUrl.AbsoluteUri,'/td','SHA256')
if ($Store -eq 'LocalMachine') { $arguments += '/sm' }
try {
    # Keep the verified executable locked against replacement for both SignTool invocations.
    $sdkLock = [IO.File]::Open($tool, 'Open', 'Read', 'Read')
    $locked = $null
    try {
        $verifiedTool = & (Join-Path $PSScriptRoot 'Get-SignTool.ps1')
        if ($verifiedTool -cne $tool) { throw 'Путь к SignTool изменился.' }
        if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $pin) { throw 'Перед подписью изменился EXE.' }
        & $tool @arguments $exe
        if ($LASTEXITCODE -ne 0) { throw "Ошибка подписи или отметки времени. Код $LASTEXITCODE." }
        $locked = [IO.File]::Open($exe,'Open','Read','Read')
        & $tool verify /pa /all /tw /v $exe
        if ($LASTEXITCODE -ne 0) { throw "SignTool не подтвердил подпись и отметку времени. Код $LASTEXITCODE." }
        $sig = Get-AuthenticodeSignature -LiteralPath $exe
        if ($sig.Status -ne 'Valid' -or $sig.SignatureType -ne 'Authenticode' -or !$sig.TimeStamperCertificate -or $sig.SignerCertificate.Thumbprint -ne $Thumbprint -or
            $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -ne $ExpectedSigner) { throw 'Ошибка проверки подписи, отметки времени или издателя.' }
        $hash = (& (Join-Path $root 'src\Verify-Portable.ps1') -Path $exe).Hash
        if ($hash -notmatch '\A[A-F0-9]{64}\z' -or $hash -eq $pin) { throw 'Ошибка проверки подписанной сборки.' }
        $p = Start-Process -FilePath $exe -WorkingDirectory $files -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
        try {
            if (!$p.WaitForExit(45000)) { $p.Kill(); throw 'Время самопроверки истекло.' }
            if ($p.ExitCode -ne 0) { throw "Не пройдена самопроверка подписанного файла. Код $($p.ExitCode)." }
        } finally { $p.Dispose() }
        [IO.File]::Copy((Join-Path $PSScriptRoot 'Инструкция.txt'), (Join-Path $files 'Инструкция.txt'))
        [IO.File]::Copy((Join-Path $root 'src\LICENSE'), (Join-Path $files 'LICENSE.txt'))
        $bundle = Join-Path $work 'OfficeCleaner-1.1.2-pilot.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory($files,$bundle)
        $zip = [IO.Compression.ZipFile]::OpenRead($bundle)
        try {
            $contents = [ordered]@{
                'OfficeCleaner.exe' = $hash
                'Инструкция.txt' = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'Инструкция.txt')).Hash
                'LICENSE.txt' = (Get-FileHash -LiteralPath (Join-Path $root 'src\LICENSE')).Hash
            }
            if ($zip.Entries.Count -ne $contents.Count) { throw 'Неверная структура архива.' }
            foreach ($name in $contents.Keys) {
                $entry = $zip.GetEntry($name)
                if (!$entry) { throw "В архиве отсутствует файл $name." }
                $stream = $entry.Open()
                try {
                    if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -cne $contents[$name]) {
                        throw "Неверная контрольная сумма файла $name в архиве."
                    }
                } finally { $stream.Dispose() }
            }
        } finally { $zip.Dispose() }
        [ordered]@{
            Product = 'OfficeCleaner'; Version = '1.1.2.0'; Stage = 'Pilot'; Publisher = $ExpectedSigner
            Thumbprint = $Thumbprint; HasTimestamp = $true; InputSHA256 = $pin; ExeSHA256 = $hash
            TimestampThumbprint = $sig.TimeStamperCertificate.Thumbprint; FilesSHA256 = $contents
            ZipSHA256 = (Get-FileHash -LiteralPath $bundle).Hash; SelfTest = 0
            VerifiedUTC = [DateTime]::UtcNow.ToString('o')
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $work 'verification.json') -Encoding utf8
    } finally {
        if ($locked) { $locked.Dispose() }
        $sdkLock.Dispose()
    }
    $resolvedRoot = (Get-Item -LiteralPath $root).FullName
    foreach ($directory in $work,$files) {
        $current = Get-Item -LiteralPath $directory -Force
        if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            !$current.FullName.StartsWith($resolvedRoot + '\',[StringComparison]::OrdinalIgnoreCase)) {
            throw 'Изменился каталог подготовки выпуска.'
        }
    }
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($final)) -ne $resolvedRoot -or
        [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($work)) -ne $resolvedRoot) {
        throw 'Некорректный путь к выпуску.'
    }
    [IO.Directory]::Move($work,$final)
    Write-Host "Пилот готов к отдельной проверке на Windows 10 и 11. Папка $final"
} catch {
    Write-Warning "Выпуск остановлен. Рабочие материалы в $work не предназначены для распространения."
    throw
}
