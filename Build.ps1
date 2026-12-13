#requires -Version 7.2
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or ![Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell 7 on Windows.' }
$target = Join-Path $PSScriptRoot 'candidate\OfficeCleaner.exe'
$pin = Join-Path $PSScriptRoot 'candidate\SHA256.txt'
if ((Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $pin)) { throw 'Candidate already exists. Build in a clean checkout.' }
if ((Get-FileHash -LiteralPath "$PSScriptRoot\LICENSE").Hash -ne (Get-FileHash -LiteralPath "$PSScriptRoot\src\LICENSE").Hash) {
    throw 'Embedded and repository licenses differ.'
}
& "$PSScriptRoot\tests\Safety.Tests.ps1"
& "$PSScriptRoot\tests\History.Tests.ps1"
& "$PSScriptRoot\src\Test-Preview.ps1"
[void](& "$PSScriptRoot\src\Build-Portable.ps1" -OutputPath $target)
$hash = (& "$PSScriptRoot\src\Verify-Portable.ps1" -Path $target).Hash
if ($hash -cnotmatch '\A[0-9A-F]{64}\z') { throw 'Invalid candidate hash.' }
$writer = [IO.File]::Open($pin,'CreateNew','Write','None')
try {
    $data = [Text.Encoding]::ASCII.GetBytes($hash + [Environment]::NewLine)
    $writer.Write($data,0,$data.Length)
} finally { $writer.Dispose() }
& "$PSScriptRoot\tests\Release.Tests.ps1"
if ((Get-FileHash -LiteralPath $target).Hash -cne $hash) { throw 'Candidate changed after verification.' }
Write-Host "Verified unsigned candidate SHA-256 $hash"
Write-Host 'No EXE was launched or signed. Do not distribute this candidate.'
