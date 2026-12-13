#requires -Version 7.2
[CmdletBinding()]
param([switch]$Download)
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or ![Environment]::Is64BitOperatingSystem) { throw 'Нужна Windows x64.' }
$tools = Join-Path (Split-Path $PSScriptRoot) 'tools'
$target = Join-Path $tools 'signtool.exe'
$sha256 = '0D0189AF3356554A462C2A60D0D59F6006B68D743F5C0CC93C530B083706F075'
$version = '10.0.26100.9457'
$package = "microsoft.windows.sdk.buildtools.$version.nupkg"
$sha512 = 'bVwznDT8AETSle4ePhMLXMFrjvLjHje6AoHzX0cZgJ7nhBfixZID1t5GJvpiNANNbndO58BbLv9VfMHUbQ9mTA=='
function Test-MicrosoftTool([string]$FileName) {
    if ((Get-FileHash -LiteralPath $FileName -Algorithm SHA256).Hash -ne $sha256) { throw 'Неверный SHA-256 SignTool.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $FileName
    if ($signature.Status -ne 'Valid' -or
        $signature.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation') {
        throw 'Не удалось подтвердить подпись Microsoft у SignTool.'
    }
}
if (-not [IO.File]::Exists($target)) {
    if (!$Download) { throw 'Нет SignTool. Сначала выполните .\signing\Get-SignTool.ps1 -Download' }
    [void][IO.Directory]::CreateDirectory($tools)
    $prefix = Join-Path $tools ([Guid]::NewGuid().ToString('N'))
    $archive = "$prefix.nupkg"
    $staged = "$prefix.exe"
    try {
        Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.buildtools/$version/$package" -OutFile $archive -TimeoutSec 120
        if ([Convert]::ToBase64String([Convert]::FromHexString((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash)) -cne $sha512) {
            throw 'Не совпадает SHA-512 пакета SDK.'
        }
        $zip = [IO.Compression.ZipFile]::OpenRead($archive)
        try {
            $entry = @($zip.Entries | Where-Object FullName -match '/x64/signtool\.exe$')
            if ($entry.Count -ne 1) { throw 'Неожиданная структура SDK.' }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0],$staged)
        } finally { $zip.Dispose() }
        Test-MicrosoftTool $staged
        [IO.File]::Move($staged,$target)
    } finally { [IO.File]::Delete($archive); [IO.File]::Delete($staged) }
}
Test-MicrosoftTool $target
$target
