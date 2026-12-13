#requires -Version 5.1
# No disk snapshots are taken or written. Only synthetic history records are used.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\Core.ps1')
. (Join-Path $PSScriptRoot '..\src\Growth.ps1')
$root = 'D:\Пример'
function Get-TestRecord {
    $record = [pscustomobject]@{
        Version = 1; Path = $root; At = '2026-12-13T10:00:00.0000000Z'; Scope = 'A' * 64
        Drive = 'D:\'; Volume = '1234ABCD'; Free = [long]9GB; Loose = 0; Partial = $false
        Incomplete = @(); LooseUncertain = $false
        Folders = @([pscustomobject]@{Name='Архив'; Path='D:\Пример\Архив'; Bytes=10})
    }
    ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $record -Depth 5 -Compress)
}
$valid = Get-TestRecord
Assert-GrowthSnapshot $valid $root
$valid.Folders = @()
Assert-GrowthSnapshot $valid $root
$cases = @(
    { $record.Path = 'D:\Другая' },
    { $record.Volume = '' },
    { $record.Folders[0].Bytes = -1 },
    { $record.Folders[0].Path = 'C:\Другая' },
    { $record.Folders += $record.Folders[0] },
    { $record.Free = -1 },
    { $record.Scope = $null },
    { $record.Incomplete = @('D:\Чужая папка') },
    { $record.At = 'bad' },
    { $record.Version = 2 }
)
foreach ($case in $cases) {
    $record = Get-TestRecord
    & $case
    $rejected = $false
    try { Assert-GrowthSnapshot $record $root } catch { $rejected = $true }
    if (!$rejected) { throw "Accepted an invalid snapshot $case" }
}
'PASS  History - 2 correct records accepted, 10 malformed records rejected'

$before = Get-TestRecord
$after = Get-TestRecord
$after.Folders[0].Bytes = 25
$delta = Compare-GrowthSnapshots $before $after $false
if ($delta.Rows.Count -ne 1 -or $delta.Rows[0].Delta -ne 15 -or (Test-KeepGrowthBaseline $before $after)) {
    throw 'Expected a complete scan to advance the baseline with a correct positive change.'
}
$after.Partial = $true
if (-not (Test-KeepGrowthBaseline $before $after)) { throw 'A timed-out scan replaced a complete snapshot.' }
$after.Partial = $false
$after.Incomplete = @('D:\Пример\Архив')
Assert-GrowthSnapshot $after $root
if (-not (Test-KeepGrowthBaseline $before $after)) { throw 'Lost baseline when a folder became inaccessible.' }
$delta = Compare-GrowthSnapshots $before $after $false
if ($delta.Rows.Count -ne 0) { throw 'Reported a size change for a skipped folder.' }
$before.Incomplete = @('D:\Пример\АРХИВ')
if (Test-KeepGrowthBaseline $before $after) { throw 'Stable exclusions prevented a new baseline.' }
$after.Incomplete = @()
if (Test-KeepGrowthBaseline $before $after) { throw 'Recovery should allow a better snapshot.' }
$after.Incomplete = @('D:\Пример\Новая')
$after.Volume = '34ABCD56'
if (Test-KeepGrowthBaseline $before $after) { throw 'Previous volume incorrectly blocked a new reference.' }
$delta = Compare-GrowthSnapshots $before $after $false
if ($delta.Rows.Count -or $null -ne $delta.FreeDelta) { throw 'Compared different volumes.' }
'PASS  History - completed, interrupted, inaccessible, recovered and changed-volume scans'
