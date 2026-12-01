function Show-GrowthResult($Result) {
    $growth.State = $Result
    $growthReasons.Enabled = $true
    $growth.List.BeginUpdate()
    try {
        $growth.List.Items.Clear()
        foreach ($row in $Result.Rows) {
            $sign = if ($row.Delta -gt 0) { '+' } else { '−' }
            Add-Row $growth.List @($row.Name, ($sign + (Format-Size ([Math]::Abs($row.Delta)))), $row.Path) $row.Path
        }
    } finally { $growth.List.EndUpdate() }

    $currentTime = ([DateTimeOffset]::Parse($Result.Current.At)).ToLocalTime().ToString('dd.MM.yyyy HH:mm:ss')
    $free = "$(Format-Size $Result.Current.Free) свободно на $($Result.Current.Drive)"
    if (-not $Result.Previous) {
        $status.Text = "Первый снимок сохранён ($currentTime). $free. Сравните этот путь ещё раз позже."
        if ($Result.Current.Partial -or $Result.Current.Incomplete.Count) {
            $status.Text += [Environment]::NewLine + 'Неполные и недоступные ветки не будут сравниваться.'
        }
    } else {
        $earlier = ([DateTimeOffset]::Parse($Result.Previous.At)).ToLocalTime().ToString('dd.MM.yyyy HH:mm:ss')
        if ($null -ne $Result.FreeDelta) {
            $diff = if ($Result.FreeDelta -lt 0) { 'меньше на ' + (Format-Size (-$Result.FreeDelta)) }
                    elseif ($Result.FreeDelta -gt 0) { 'больше на ' + (Format-Size $Result.FreeDelta) }
                    else { 'без изменений' }
            $free = "Свободное место на $($Result.Current.Drive): $diff (сейчас $(Format-Size $Result.Current.Free))."
        }
        $summary = if ($Result.Rows.Count) { "Изменений в списке: $($Result.Rows.Count)." } else { 'В сопоставимых папках изменений по этому режиму не найдено.' }
        $status.Text = "$earlier → $currentTime. $free" + [Environment]::NewLine + $summary
    }
    if ($Result.Warning) { $status.Text += [Environment]::NewLine + $Result.Warning }
}

function Start-GrowthScan([bool]$Live) {
    if (-not $growthScope.Path) {
        $path = Select-LocalFolder 'Выберите диск или папку для сравнения'
        if (-not $path) { return }
        Set-GrowthScope $path
    }
    $growth.List.Items.Clear()
    $growth.State = $null
    $growthReasons.Enabled = $false
    if ($Live) {
        Start-Operation 'Снимаю исходные размеры папок…' 'Watch-FolderGrowth $first $second $third $fourth' @($growthScope.Path, $profilePath) {
            param($output)
            Show-GrowthResult $output[0]
        } -MeasurementSeconds 15 -ProgressLabel 'Замер роста папок'
    } else {
        Start-Operation 'Снимаю размеры папок и сравниваю с историей…' 'Save-AndCompareGrowth $first $second $third' @($growthScope.Path, $profilePath, $historyDirectory) {
            param($output)
            Show-GrowthResult $output[0]
        }
    }
}

function Set-GrowthScope($Path) {
    $growthScope.Path = $Path
    $growth.List.Items.Clear()
    $growth.State = $null
    $growthReasons.Enabled = $false
    $growth.Hint.Text = $Path + [Environment]::NewLine + 'Размеры папок — логические; свободное место измеряется для всего тома. Двойной клик открывает карту.'
}

$growth = New-View 'Куда делись ГБ?' 'Первый снимок — база для сравнения. Повторите сканирование того же пути или запустите короткий замер роста без сохранения истории.' @(@('Папка',230),@('Изменение',140),@('Путь',560))
$growth | Add-Member -NotePropertyName State -NotePropertyValue $null
$growthScope = @{ Path = $null }
$historyDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'OfficeCleaner.Growth'
[void](New-Action $growth 'Выбрать путь' {
    $path = Select-LocalFolder 'Выберите диск или папку для сравнения'
    if ($path) { Set-GrowthScope $path; $status.Text = 'Путь выбран. Сделайте снимок или запустите короткий замер.' }
})
[void](New-Action $growth 'Снимок / сравнить' { Start-GrowthScan $false } 'Primary')
[void](New-Action $growth 'Рост за 15 сек' { Start-GrowthScan $true })
$growthReasons = New-Action $growth 'Почему пропущено?' { Show-ScanReasons $growth.State.Current.Reasons }
$growthReasons.Enabled = $false
$growth.List.Add_ItemActivate({
    if (-not $growth.List.SelectedItems.Count) { return }
    $path = $growth.List.SelectedItems[0].Tag
    if ($path -ne $growthScope.Path) {
        $parent = [IO.Path]::GetDirectoryName($path)
        if (-not $parent -or $parent.TrimEnd('\') -ne $growthScope.Path.TrimEnd('\')) { return }
    }
    if (-not [IO.Directory]::Exists($path)) { $status.Text = 'Этой папки больше нет или она недоступна.'; return }
    Show-Page $map
    Start-DiskMapScan $path $true
})
