# Pure checks on fictional Windows path strings. No UI, drive access, native calls or file operations.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\Core.ps1')
function Assert-Rejected([scriptblock]$Check) {
    try { & $Check } catch { return }
    throw 'Expected rejection.'
}
$paths = @(ConvertFrom-ProtectionLines @('# example', '', 'D:\Перенесено\Загрузки\', 'E:\'))
if ($paths.Count -ne 2 -or $paths[0] -cne 'D:\Перенесено\Загрузки' -or $paths[1] -cne 'E:\') {
    throw 'Unexpected normalization.'
}
if (-not (Test-Protected 'D:\перенесено\Загрузки\пример.tmp' $paths)) { throw 'Child missed.' }
if (-not (Test-Protected 'E:\Пример.tmp' $paths)) { throw 'Drive root missed.' }
if (Test-Protected 'D:\Перенесено\Загрузки2\пример.tmp' $paths) { throw 'Sibling matched.' }
foreach ($invalid in 'Z:folder', '\\server\folder', 'D:\..\test', 'D:\a\.\b', 'D:\bad*', 'D:\bad:stream', 'D:\a \b') {
    Assert-Rejected { ConvertFrom-ProtectionLines @($invalid) }
}
Assert-ProtectionUnchanged 'profile-A' 'profile-A'
Assert-Rejected { Assert-ProtectionUnchanged 'profile-A' 'profile-B' }
Assert-Rejected { Assert-ProtectionUnchanged '' '' }
'PASS: protection paths, component boundaries and profile changes'
