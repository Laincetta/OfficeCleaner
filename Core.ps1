$ErrorActionPreference = 'Stop'

function Test-InFolder($Path, $Folder) {
    $prefix = $Folder.TrimEnd('\')
    return $Path.Equals($prefix, [StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($prefix + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Test-Protected($Path, $Folders) {
    foreach ($folder in $Folders) { if (Test-InFolder $Path $folder) { return $true } }
    return $false
}

function Get-ProtectedFolders($ProfilePath) {
    $homePath = [Environment]::GetFolderPath('UserProfile')
    $localPath = [Environment]::GetFolderPath('LocalApplicationData')
    $paths = @('MyDocuments', 'DesktopDirectory', 'MyPictures', 'MyMusic', 'MyVideos' | ForEach-Object { [Environment]::GetFolderPath($_) })
    $paths += @((Join-Path $homePath 'Downloads'), (Join-Path $homePath 'OneDrive'), (Join-Path $localPath 'Google\Chrome\User Data'), (Join-Path $localPath 'Microsoft\Edge\User Data'), (Join-Path $localPath 'Mozilla\Firefox'), (Join-Path $localPath 'Microsoft\Outlook'), $env:OneDrive, $env:OneDriveCommercial, $env:OneDriveConsumer)
    $profileLines = if (Test-Path -LiteralPath $ProfilePath) { [IO.File]::ReadAllLines($ProfilePath) }
                    elseif ('OfficeCleanerHost' -as [type]) { [OfficeCleanerHost]::ReadAsset('ProtectedFolders.txt') -split '\r?\n' }
    if ($profileLines) {
        foreach ($line in $profileLines) {
            $value = [Environment]::ExpandEnvironmentVariables($line.Trim())
            if (-not $value -or $value.StartsWith('#')) { continue }
            if ($value -notmatch '^[A-Za-z]:\\' -or $value.Contains('%') -or $value.Substring(2).IndexOfAny([char[]]'*?:') -ge 0) { throw "Некорректный путь в профиле: $value" }
            $paths += $value
        }
    }
    foreach ($path in $paths) { if ($path -match '^[A-Za-z]:\\') { [IO.Path]::GetFullPath($path).TrimEnd('\') } }
}

function Get-CleanupRules {
    $localPath = [Environment]::GetFolderPath('LocalApplicationData')
    if (-not $localPath) { throw 'Не удалось определить LocalAppData.' }
    @(
        [pscustomobject]@{ Root = Join-Path $localPath 'D3DSCache'; Category = 'Можно очистить'; Reason = 'Кэш шейдеров Direct3D старше 7 дней; Windows пересоздаст его.'; Extensions = @('.bin', '.cache', '.tmp'); InPlan = $true },
        [pscustomobject]@{ Root = Join-Path $localPath 'Temp'; Category = 'Требует решения'; Reason = 'Временный файл старше 7 дней; закройте связанные приложения и проверьте путь.'; Extensions = @('.tmp', '.temp'); InPlan = $false }
    )
}

function Test-PlainLocalPath($Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2).Contains(':')) { throw 'Нужен обычный локальный путь.' }
    if ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path)).DriveType -ne 'Fixed') { throw 'Поддерживаются только локальные несъёмные диски.' }
    $current = $Path
    while ($current) {
        if ([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) { throw "Пропущена ссылка или точка подключения: $current" }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function Add-ScanReason($Reasons, $Reason, $Path) {
    if ($null -eq $Reasons) { return }
    if (-not $Reasons.Contains($Reason)) {
        $Reasons[$Reason] = [pscustomobject]@{ Reason = $Reason; Count = 0; Examples = [Collections.Generic.List[string]]::new() }
    }
    $Reasons[$Reason].Count++
    if ($Reasons[$Reason].Examples.Count -lt 5) { $Reasons[$Reason].Examples.Add($Path) }
}

function Get-SkipReason($Exception) {
    while ($Exception.InnerException) { $Exception = $Exception.InnerException }
    if ($Exception -is [UnauthorizedAccessException]) { return 'Нет доступа' }
    $code = $Exception.HResult -band 0xffff
    if ($Exception -is [ComponentModel.Win32Exception]) { $code = $Exception.NativeErrorCode }
    if ($code -in 2,3) { return 'Файл или папка исчезли' }
    if ($code -eq 5) { return 'Нет доступа' }
    if ($code -in 32,33) { return 'Файл занят другой программой' }
    if ($Exception.Message -eq 'File changed since scanning.') { return 'Файл изменился после сканирования' }
    if ($Exception.Message -eq 'Protected or linked file.') { return 'Защищённый файл или жёсткая ссылка' }
    if ($Exception.Message -like 'Resolved path differs*' -or $Exception.Message -like 'Пропущена ссылка*') { return 'Ссылка или изменившийся путь' }
    return 'Ошибка чтения или доступа'
}

function Get-TopFolder($Path, $Root) {
    $prefix = $Root.TrimEnd('\') + '\'
    if ($Path.TrimEnd('\') -eq $Root.TrimEnd('\')) { return $Root }
    $separator = $Path.IndexOf('\', $prefix.Length)
    if ($separator -lt 0) { return $Path }
    return $Path.Substring(0, $separator)
}

function Read-LocalTree($Root, $Protected, $Clock, [int]$Seconds = 20, $Reasons) {
    Test-PlainLocalPath $Root
    $files = [Collections.Generic.List[object]]::new()
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push([IO.DirectoryInfo]::new($Root))
    $incomplete = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $skipped = 0; $guarded = 0; $visited = 0; $partial = $false
    :walk while ($pending.Count) {
        if ($Clock.Elapsed.TotalSeconds -ge $Seconds) { $partial = $true; break }
        $directory = $pending.Pop()
        try {
            if (Test-Protected $directory.FullName $Protected) { $guarded++; Add-ScanReason $Reasons 'Защищённая папка' $directory.FullName; continue }
            if ([IO.File]::GetAttributes($directory.FullName) -band 0x441400) {
                $skipped++; Add-ScanReason $Reasons 'Ссылка, точка подключения или облачный элемент' $directory.FullName
                [void]$incomplete.Add((Get-TopFolder $directory.FullName $Root))
                continue
            }
            foreach ($entry in $directory.EnumerateFileSystemInfos()) {
                if (++$visited -gt 60000 -or $Clock.Elapsed.TotalSeconds -ge $Seconds) {
                    [void]$incomplete.Add((Get-TopFolder $directory.FullName $Root))
                    $partial = $true
                    break walk
                }
                try {
                    if (Test-Protected $entry.FullName $Protected) { $guarded++; Add-ScanReason $Reasons 'Защищённая папка или файл' $entry.FullName; continue }
                    if ($entry.Attributes -band 0x441400) {
                        $skipped++; Add-ScanReason $Reasons 'Ссылка, точка подключения или облачный элемент' $entry.FullName
                        [void]$incomplete.Add((Get-TopFolder $entry.FullName $Root))
                        continue
                    }
                    if ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry); continue }
                    $files.Add([pscustomobject]@{ Path = $entry.FullName; Bytes = $entry.Length; Modified = $entry.LastWriteTimeUtc; Extension = $entry.Extension })
                } catch {
                    $skipped++; Add-ScanReason $Reasons (Get-SkipReason $_.Exception) $entry.FullName
                    [void]$incomplete.Add((Get-TopFolder $entry.FullName $Root))
                }
            }
        } catch {
            $skipped++; Add-ScanReason $Reasons (Get-SkipReason $_.Exception) $directory.FullName
            [void]$incomplete.Add((Get-TopFolder $directory.FullName $Root))
        }
    }
    if ($partial) {
        Add-ScanReason $Reasons 'Достигнут лимит сканирования' $Root
        foreach ($remaining in $pending) { [void]$incomplete.Add((Get-TopFolder $remaining.FullName $Root)) }
    }
    [pscustomobject]@{ Files = $files; Skipped = $skipped; Guarded = $guarded; Partial = $partial; Incomplete = @($incomplete) }
}

function Initialize-NativeFile($NativePath) {
    if (-not ('OfficeCleanerFile' -as [type])) { Add-Type -Path $NativePath }
}

function Find-CleanupCandidates($ProfilePath, $NativePath) {
    Initialize-NativeFile $NativePath
    $protected = @(Get-ProtectedFolders $ProfilePath)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $cutoff = [DateTime]::UtcNow.AddDays(-7)
    $candidates = [Collections.Generic.List[object]]::new()
    $warnings = [Collections.Generic.List[string]]::new()
    $reasons = [ordered]@{}
    $skipped = 0; $guarded = 0; $partial = $false
    foreach ($rule in Get-CleanupRules) {
        if (-not [IO.Directory]::Exists($rule.Root)) { continue }
        try { $tree = Read-LocalTree $rule.Root $protected $clock -Reasons $reasons } catch {
            $warnings.Add($_.Exception.Message)
            Add-ScanReason $reasons (Get-SkipReason $_.Exception) $rule.Root
            continue
        }
        $skipped += $tree.Skipped; $guarded += $tree.Guarded; $partial = $partial -or $tree.Partial
        foreach ($file in $tree.Files) {
            if ($file.Extension -notin $rule.Extensions) { $guarded++; Add-ScanReason $reasons 'Расширение не входит в правила очистки' $file.Path; continue }
            if ($file.Modified -ge $cutoff) { $guarded++; Add-ScanReason $reasons 'Файл изменялся в последние 7 дней' $file.Path; continue }
            if ($clock.Elapsed.TotalSeconds -ge 25 -or $candidates.Count -ge 5000) {
                $partial = $true; Add-ScanReason $reasons 'Достигнут лимит отбора' $rule.Root; break
            }
            try {
                $snapshot = [OfficeCleanerFile]::Snapshot($file.Path, $cutoff.ToFileTimeUtc())
                $candidates.Add([pscustomobject]@{ Path = $file.Path; Bytes = [long]$snapshot.Split(':')[-1]; Category = $rule.Category; Reason = $rule.Reason; Snapshot = $snapshot; InPlan = $rule.InPlan })
            } catch { $skipped++; Add-ScanReason $reasons (Get-SkipReason $_.Exception) $file.Path }
        }
    }
    [pscustomobject]@{ Files = $candidates; Skipped = $skipped; Guarded = $guarded; Partial = $partial; Warnings = $warnings; Reasons = @($reasons.Values) }
}

function Clear-SelectedFiles($Selection, $ProfilePath, $NativePath) {
    Initialize-NativeFile $NativePath
    $protected = @(Get-ProtectedFolders $ProfilePath)
    $rules = Get-CleanupRules
    $cutoff = [DateTime]::UtcNow.AddDays(-7).ToFileTimeUtc()
    $disk = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($rules[0].Root))
    $before = $disk.AvailableFreeSpace
    $log = [Collections.Generic.List[object]]::new()
    $reasons = [ordered]@{}
    $deleted = 0; $bytes = [long]0
    foreach ($item in $Selection) {
        $reason = $null
        try {
            $path = [IO.Path]::GetFullPath($item.Path)
            if ($path -cne $item.Path) { $reason = 'Путь изменился'; throw $reason }
            if (Test-Protected $path $protected) { $reason = 'Защищённая папка или файл'; throw $reason }
            $allowed = $false
            foreach ($rule in $rules) {
                if ((Test-InFolder $path $rule.Root) -and [IO.Path]::GetExtension($path) -in $rule.Extensions) { $allowed = $true; break }
            }
            if (-not $allowed) { $reason = 'Путь не входит в правила очистки'; throw $reason }
            Test-PlainLocalPath $path
            [OfficeCleanerFile]::DeleteSelected($path, $item.Snapshot, $cutoff)
            $deleted++; $bytes += $item.Bytes
            $log.Add([pscustomobject]@{ Result = 'Удалено'; Path = $path; Detail = '' })
        } catch {
            if (-not $reason) { $reason = Get-SkipReason $_.Exception }
            Add-ScanReason $reasons $reason $item.Path
            $log.Add([pscustomobject]@{ Result = 'Пропущено'; Path = $item.Path; Detail = $reason + ' · ' + $_.Exception.Message })
        }
    }
    [pscustomobject]@{ Deleted = $deleted; Bytes = $bytes; Before = $before; After = $disk.AvailableFreeSpace; Log = $log; Reasons = @($reasons.Values) }
}

function Get-FolderSnapshot($Root, $Protected, [int]$Seconds = 20) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $reasons = [ordered]@{}
    $tree = Read-LocalTree $Root $Protected $clock $Seconds $reasons
    $prefix = $Root.TrimEnd('\') + '\'
    $sizes = @{}
    $loose = [long]0
    $total = [long]0
    foreach ($file in $tree.Files) {
        $relative = $file.Path.Substring($prefix.Length)
        $separator = $relative.IndexOf('\')
        if ($separator -ge 0) {
            $name = $relative.Substring(0, $separator)
            $sizes[$name] = [long]$sizes[$name] + $file.Bytes
        } else { $loose += $file.Bytes }
        $total += $file.Bytes
    }
    $folders = @(foreach ($entry in ($sizes.GetEnumerator() | Sort-Object @{Expression='Value'; Descending=$true}, Key)) {
        [pscustomobject]@{ Name = $entry.Key; Bytes = $entry.Value; Path = $prefix + $entry.Key }
    })
    $looseUncertain = $false
    foreach ($unread in $tree.Incomplete) {
        if ($unread -eq $Root -or -not $sizes.ContainsKey([IO.Path]::GetFileName($unread))) { $looseUncertain = $true; break }
    }
    [pscustomobject]@{ Path = $Root; Folders = $folders; Loose = $loose; Total = $total; Scanned = $tree.Files.Count; Skipped = $tree.Skipped; Guarded = $tree.Guarded; Partial = $tree.Partial; Incomplete = $tree.Incomplete; LooseUncertain = $looseUncertain; Reasons = @($reasons.Values) }
}

function Get-DiskMapLevel($Root, $ProfilePath) {
    Get-FolderSnapshot $Root @(Get-ProtectedFolders $ProfilePath)
}

function Find-DiskUsage($Root, $ProfilePath, [bool]$FindDuplicates, $NativePath) {
    $protected = @(Get-ProtectedFolders $ProfilePath)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $reasons = [ordered]@{}
    $tree = Read-LocalTree $Root $protected $clock -Reasons $reasons
    $rows = [Collections.Generic.List[object]]::new()
    $folders = @{}
    $byLength = @{}
    $prefix = $Root.TrimEnd('\') + '\'
    foreach ($file in $tree.Files) {
        $relative = $file.Path.Substring($prefix.Length)
        $separator = $relative.IndexOf('\')
        if ($separator -ge 0) {
            $folder = $prefix + $relative.Substring(0, $separator)
            $folders[$folder] = [long]$folders[$folder] + $file.Bytes
        }
        if ($FindDuplicates -and $file.Bytes -ge 1MB) {
            if (-not $byLength.ContainsKey($file.Bytes)) { $byLength[$file.Bytes] = [Collections.Generic.List[object]]::new() }
            $byLength[$file.Bytes].Add($file)
        }
    }
    foreach ($folder in ($folders.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 50)) {
        $rows.Add([pscustomobject]@{ Category = 'Папка'; Bytes = $folder.Value; Path = $folder.Key; Reason = 'Сумма размеров просмотренных файлов' })
    }
    foreach ($file in ($tree.Files | Sort-Object Bytes -Descending | Select-Object -First 120)) {
        $category = switch ($file.Extension) { { $_ -in '.msi','.exe','.msix','.iso' } { 'Установщик / образ'; break } { $_ -in '.zip','.7z','.rar','.tar','.gz' } { 'Архив'; break } default { 'Файл' } }
        $rows.Add([pscustomobject]@{ Category = $category; Bytes = $file.Bytes; Path = $file.Path; Reason = "Изменён $($file.Modified.ToLocalTime().ToString('dd.MM.yyyy')) · только анализ" })
    }
    $duplicates = [Collections.Generic.List[object]]::new()
    if ($FindDuplicates) { Initialize-NativeFile $NativePath }
    $hashPartial = $false; $hashedBytes = [long]0; $hashSkipped = 0
    :hashing foreach ($group in ($byLength.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 } | Sort-Object Key)) {
        $byHash = @{}
        foreach ($file in $group.Value) {
            if ($clock.Elapsed.TotalSeconds -ge 30 -or $hashedBytes + $file.Bytes -gt 512MB) { $hashPartial = $true; break }
            $hashedBytes += $file.Bytes
            try {
                Test-PlainLocalPath $file.Path
                $hash = [OfficeCleanerFile]::HashCopy($file.Path, $file.Bytes, $file.Modified.ToFileTimeUtc())
                if (-not $byHash.ContainsKey($hash)) { $byHash[$hash] = [Collections.Generic.List[object]]::new() }
                $byHash[$hash].Add($file)
            } catch { $hashSkipped++; Add-ScanReason $reasons (Get-SkipReason $_.Exception) $file.Path }
        }
        foreach ($matchesByHash in $byHash.Values) {
            if ($matchesByHash.Count -lt 2) { continue }
            $duplicates.Add([pscustomobject]@{ Bytes = [long]$matchesByHash[0].Bytes; Count = $matchesByHash.Count; Files = @($matchesByHash.ToArray() | Sort-Object Path) })
        }
        if ($hashPartial) { break hashing }
    }
    if ($hashPartial) { Add-ScanReason $reasons 'Достигнут лимит чтения для поиска дубликатов' $Root }
    [pscustomobject]@{ Rows = $rows; Count = $tree.Files.Count; Skipped = $tree.Skipped + $hashSkipped; Guarded = $tree.Guarded; Partial = $tree.Partial -or $hashPartial; Duplicates = @($duplicates.ToArray() | Sort-Object Bytes -Descending); Reasons = @($reasons.Values) }
}
