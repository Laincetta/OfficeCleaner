function Get-TextDigest([string]$Text) {
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '') }
    finally { $algorithm.Dispose() }
}

function Get-GrowthSnapshot($Root, $ProfilePath, [int]$ScanSeconds) {
    Test-PlainLocalPath $Root
    if (-not [IO.Directory]::Exists($Root)) { throw 'Выбранная папка не найдена.' }
    $protected = @(Get-ProtectedFolders $ProfilePath)
    if (Test-Protected $Root $protected) { throw 'Эта папка исключена профилем защиты.' }
    $policy = @(foreach ($path in $protected) { if (Test-InFolder $path $Root) { $path.ToUpperInvariant() } })
    $driveRoot = [IO.Path]::GetPathRoot($Root)
    $drive = [IO.DriveInfo]::new($driveRoot)
    $volume = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($driveRoot.TrimEnd('\'))'" -Property VolumeSerialNumber -OperationTimeoutSec 5
    if (-not $volume.VolumeSerialNumber) { throw 'Не удалось определить идентификатор локального диска.' }
    $storage = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'OfficeCleaner.Growth'
    $scan = Get-FolderSnapshot $Root ($protected + $storage) $ScanSeconds
    [pscustomobject]@{
        Version = 1; Path = $Root; At = [DateTime]::UtcNow.ToString('o'); Scope = Get-TextDigest (($policy | Sort-Object -Unique) -join [Environment]::NewLine)
        Drive = $driveRoot; Volume = $volume.VolumeSerialNumber; Free = $drive.TotalFreeSpace
        Folders = $scan.Folders; Loose = $scan.Loose; LooseUncertain = $scan.LooseUncertain
        Incomplete = $scan.Incomplete; Partial = $scan.Partial; Reasons = $scan.Reasons
    }
}

function Compare-GrowthSnapshots($Before, $After, [bool]$OnlyGrowth) {
    $rows = [Collections.Generic.List[object]]::new()
    $reason = $null
    $sameDisk = $Before -and $Before.Drive -eq $After.Drive -and $Before.Volume -eq $After.Volume
    if ($Before) {
        if (-not $sameDisk) { $reason = 'Локальный том сменился; сравнение недоступно.' }
        elseif ($Before.Scope -ne $After.Scope) { $reason = 'Профиль защиты изменился; сравнение папок недоступно.' }
        elseif ($Before.Path -in $Before.Incomplete -or $After.Path -in $After.Incomplete) { $reason = 'Не удалось полностью просмотреть верхний уровень; сравнение папок недоступно.' }
        else {
            $sizes = @{}
            $blocked = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($path in @($Before.Incomplete) + @($After.Incomplete)) { if ($path) { [void]$blocked.Add($path) } }
            foreach ($folder in $Before.Folders) { $sizes[$folder.Path] = -[long]$folder.Bytes }
            foreach ($folder in $After.Folders) { $sizes[$folder.Path] = [long]$sizes[$folder.Path] + [long]$folder.Bytes }
            foreach ($entry in $sizes.GetEnumerator()) {
                if ($blocked.Contains($entry.Key) -or $entry.Value -eq 0 -or ($OnlyGrowth -and $entry.Value -lt 0)) { continue }
                $rows.Add([pscustomobject]@{ Name = [IO.Path]::GetFileName($entry.Key); Path = $entry.Key; Delta = $entry.Value })
            }
            $looseDelta = [long]$After.Loose - [long]$Before.Loose
            if (-not ($Before.LooseUncertain -or $After.LooseUncertain) -and $looseDelta -ne 0 -and (-not $OnlyGrowth -or $looseDelta -gt 0)) {
                $rows.Add([pscustomobject]@{ Name = 'Файлы в этой папке'; Path = $After.Path; Delta = $looseDelta })
            }
            if ($blocked.Count -or $Before.Partial -or $After.Partial) {
                $reason = 'Неполные и недоступные ветки исключены из сравнения.'
            }
        }
    }
    [pscustomobject]@{
        Rows = @($rows.ToArray() | Sort-Object Delta -Descending); Warning = $reason
        Current = $After; Previous = $Before; FreeDelta = $(if ($sameDisk) { [long]$After.Free - [long]$Before.Free })
    }
}

function Save-AndCompareGrowth($Root, $ProfilePath, $HistoryDirectory) {
    $after = Get-GrowthSnapshot $Root $ProfilePath 20
    $storageParent = [IO.Path]::GetDirectoryName($HistoryDirectory)
    Test-PlainLocalPath $storageParent
    [void][IO.Directory]::CreateDirectory($HistoryDirectory)
    Test-PlainLocalPath $HistoryDirectory
    $file = Join-Path $HistoryDirectory ((Get-TextDigest $Root.ToUpperInvariant()) + '.json')
    $before = $null
    $readWarning = $null
    $exists = [IO.File]::Exists($file)
    if ($exists) {
        Test-PlainLocalPath $file
        try {
            if ([IO.FileInfo]::new($file).Length -gt 32MB) { throw 'Invalid history size' }
            $before = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
            if ($before.Version -ne 1 -or $before.Path -ne $Root -or -not $before.At -or -not $before.Volume -or -not $before.Scope) {
                throw 'Invalid history snapshot'
            }
        } catch { $before = $null; $readWarning = 'Предыдущий снимок не прочитан.' }
    }
    $result = Compare-GrowthSnapshots $before $after $false
    if ($readWarning) { $result.Warning = $readWarning }
    $record = [ordered]@{}
    foreach ($property in $after.PSObject.Properties) {
        if ($property.Name -ne 'Reasons') { $record[$property.Name] = $property.Value }
    }
    $temporary = Join-Path $HistoryDirectory ([Guid]::NewGuid().ToString('N') + '.tmp')
    $stream = [IO.File]::Open($temporary, 'CreateNew', 'Write', 'None')
    try {
        try {
            $data = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $record -Depth 5 -Compress))
            $stream.Write($data, 0, $data.Length)
        } finally { $stream.Dispose() }
        if ($exists) {
            $backup = $temporary + '.bak'
            [IO.File]::Replace($temporary, $file, $backup)
            [IO.File]::Delete($backup)
        } else { [IO.File]::Move($temporary, $file) }
    } finally { [IO.File]::Delete($temporary) }
    $result
}

function Watch-FolderGrowth($Root, $ProfilePath, [int]$Seconds, $Cancellation) {
    if ($Cancellation.IsCancellationRequested) { return }
    $before = Get-GrowthSnapshot $Root $ProfilePath 7
    if ($Cancellation.WaitHandle.WaitOne($Seconds * 1000)) { return }
    $after = Get-GrowthSnapshot $Root $ProfilePath 7
    if ($Cancellation.IsCancellationRequested) { return }
    Compare-GrowthSnapshots $before $after $true
}
