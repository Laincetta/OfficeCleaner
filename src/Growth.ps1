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

# Shared by history storage and the profile editor. The native reader checks
# the resolved path, reparse attributes, link count, size and last write time.
function Get-OfficeManagedHash([string]$Path) {
    Test-PlainLocalPath $Path
    $info = [IO.FileInfo]::new($Path)
    if ($info.Length -gt 32MB) { throw "Слишком большой служебный файл. Проверьте путь $Path" }
    $hash = [OfficeCleanerFile]::HashCopy($Path, $info.Length, $info.LastWriteTimeUtc.ToFileTimeUtc())
    [BitConverter]::ToString([Convert]::FromBase64String($hash)).Replace('-', '')
}

function Assert-GrowthSnapshot($Snapshot, [string]$Root) {
    $bad = 'Некорректный снимок истории.'
    if ($Snapshot -isnot [pscustomobject] -or $Snapshot.Version -ne 1 -or
        ($Snapshot.Version -isnot [int] -and $Snapshot.Version -isnot [long]) -or
        $Snapshot.Path -isnot [string] -or $Snapshot.Path -ne $Root -or
        $Snapshot.Drive -isnot [string] -or $Snapshot.Drive -ne [IO.Path]::GetPathRoot($Root) -or
        $Snapshot.Volume -isnot [string] -or $Snapshot.Volume -notmatch '^[a-f0-9]{8}$' -or
        $Snapshot.Scope -isnot [string] -or $Snapshot.Scope -notmatch '^[a-f0-9]{64}$' -or
        $Snapshot.Folders -isnot [array] -or $Snapshot.Incomplete -isnot [array] -or
        $Snapshot.Partial -isnot [bool] -or $Snapshot.LooseUncertain -isnot [bool]) { throw $bad }
    if ($Snapshot.At -is [string]) {
        [void][DateTime]::ParseExact($Snapshot.At, 'o', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
    } elseif ($Snapshot.At -isnot [DateTime]) { throw $bad }
    foreach ($value in $Snapshot.Free, $Snapshot.Loose) {
        if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 0) { throw $bad }
    }
    $prefix = $Root.TrimEnd('\') + '\'
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $Snapshot.Folders) {
        if ($item.Name -isnot [string] -or -not $item.Name -or $item.Name -in '.', '..' -or
            $item.Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
            $item.Path -isnot [string] -or $item.Path -ne ($prefix + $item.Name) -or
            ($item.Bytes -isnot [long] -and $item.Bytes -isnot [int]) -or
            $item.Bytes -lt 0 -or -not $names.Add($item.Name)) { throw $bad }
    }
    foreach ($path in $Snapshot.Incomplete) {
        if ($path -isnot [string] -or -not (Test-InFolder $path $Root)) { throw $bad }
        if ($path -ne $Root) {
            $name = $path.Substring($prefix.Length)
            if (-not $name -or $name -in '.', '..' -or $name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { throw $bad }
        }
    }
}

function Test-KeepGrowthBaseline($Before, $After) {
    # Never discard a complete reference because this scan hit the time or
    # entry limit. Ignore stable exclusions already present in both scans.
    if (-not $Before) { return $false }
    if ($After.Partial -and -not $Before.Partial) { return $true }
    if ($Before.Volume -ne $After.Volume -or $Before.Scope -ne $After.Scope) { return $false }
    $known = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $Before.Incomplete) { [void]$known.Add($path) }
    foreach ($path in $After.Incomplete) { if (-not $known.Contains($path)) { return $true } }
    return $false
}

function Save-AndCompareGrowth($Root, $ProfilePath, $HistoryDirectory) {
    $after = Get-GrowthSnapshot $Root $ProfilePath 20
    if ($Root -in $after.Incomplete) {
        throw 'Не удалось прочитать выбранную папку целиком. Снимок не сохранён. Проверьте права доступа или выберите папку меньшего размера.'
    }
    $storageParent = [IO.Path]::GetDirectoryName($HistoryDirectory)
    Test-PlainLocalPath $storageParent
    if (-not [IO.Directory]::Exists($HistoryDirectory)) {
        [void][IO.Directory]::CreateDirectory($HistoryDirectory)
    }
    Test-PlainLocalPath $HistoryDirectory
    [OfficeCleanerFile]::CheckProtectedLocation($HistoryDirectory)
    $file = Join-Path $HistoryDirectory ((Get-TextDigest $Root.ToUpperInvariant()) + '.json')
    $before = $null
    $exists = [IO.File]::Exists($file)
    if ($exists) {
        try {
            Test-PlainLocalPath $file
            $text = [OfficeCleanerFile]::ReadSettings($file, 32MB)
            $previousHash = Get-TextDigest $text
            $text = $text.TrimStart([char]0xfeff).TrimStart()
            if (-not $text.StartsWith('{')) { throw 'Некорректный снимок истории.' }
            $before = ConvertFrom-Json -InputObject $text -ErrorAction Stop
            Assert-GrowthSnapshot $before $Root
        } catch {
            throw "Не удалось проверить прошлый снимок. Он сохранён без изменений. Проверьте файл $file"
        }
    }
    $result = Compare-GrowthSnapshots $before $after $false
    if (Test-KeepGrowthBaseline $before $after) {
        $result.Warning = 'Проверка неполная. Для следующего сравнения оставлен предыдущий снимок.'
        return $result
    }
    $record = [ordered]@{}
    foreach ($property in $after.PSObject.Properties) {
        if ($property.Name -ne 'Reasons') { $record[$property.Name] = $property.Value }
    }
    $json = ConvertTo-Json -InputObject $record -Depth 5 -Compress
    $data = [Text.Encoding]::UTF8.GetBytes($json)
    if ($data.Length -gt 32MB) { throw 'Новый снимок слишком велик. Выберите папку меньшего размера.' }
    Assert-GrowthSnapshot (ConvertFrom-Json -InputObject $json -ErrorAction Stop) $Root
    $expectedHash = Get-TextDigest $json
    $temporary = Join-Path $HistoryDirectory ([Guid]::NewGuid().ToString('N') + '.tmp')
    Test-PlainLocalPath $HistoryDirectory
    $stream = [IO.File]::Open($temporary, 'CreateNew', 'Write', 'None')
    $published = $false
    try {
        try {
            $stream.Write($data, 0, $data.Length)
        } finally { $stream.Dispose() }
        if ((Get-OfficeManagedHash $temporary) -cne $expectedHash) { throw 'Не удалось проверить новый снимок.' }
        if ($exists) {
            if ((Get-OfficeManagedHash $file) -cne $previousHash) {
                throw 'Прошлый снимок изменился. Сохранение отменено.'
            }
            $backup = $temporary + '.bak'
            [IO.File]::Replace($temporary, $file, $backup)
            $published = $true
            if ((Get-OfficeManagedHash $backup) -cne $previousHash) {
                throw "Обнаружена другая версия снимка. Она сохранена в файле $backup"
            }
            [IO.File]::Delete($backup)
        } else {
            [IO.File]::Move($temporary, $file)
            $published = $true
        }
    } finally {
        if (-not $published -and [IO.File]::Exists($temporary) -and (Get-OfficeManagedHash $temporary) -ceq $expectedHash) {
            [IO.File]::Delete($temporary)
        }
    }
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
