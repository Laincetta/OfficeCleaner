$ErrorActionPreference = 'Stop'
$portable = 'OfficeCleanerHost' -as [type]
if ($portable) {
    $profileDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'OfficeCleaner'
    $profilePath = Join-Path $profileDirectory 'ProtectedFolders.txt'
    $nativePath = $null
} else {
    $appPath = [IO.Path]::GetDirectoryName($env:OFFICE_CLEANER_SCRIPT)
    $profilePath = Join-Path $appPath 'ProtectedFolders.txt'
    $nativePath = Join-Path $appPath 'SafeFile.cs'
    if (-not ('OfficeCleanerFile' -as [type])) { Add-Type -LiteralPath $nativePath }
}

function Read-OfficeAsset($Name) {
    if ($portable) { return [OfficeCleanerHost]::ReadAsset($Name) }
    return [IO.File]::ReadAllText((Join-Path $appPath $Name))
}

$core = (Read-OfficeAsset 'Core.ps1'), (Read-OfficeAsset 'Diagnostics.ps1'), (Read-OfficeAsset 'Growth.ps1') -join [Environment]::NewLine

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
. ([scriptblock]::Create((Read-OfficeAsset 'UiShell.ps1')))
if ($portable) { $form.Icon = [OfficeCleanerHost]::ReadIcon() }

function Format-Size([long]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} ГиБ' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N2} МиБ' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} КиБ' -f ($Bytes / 1KB)) }
    return ('{0:N0} байт' -f $Bytes)
}

function Open-WindowsSettings($Page) {
    try { Start-Process "ms-settings:$Page" } catch { $status.Text = 'Не удалось открыть параметры Windows: ' + $_.Exception.Message }
}

function Select-LocalFolder($Description) {
    $picker = [Windows.Forms.FolderBrowserDialog]::new()
    $picker.ShowNewFolderButton = $false
    $picker.Description = $Description
    try {
        if ($picker.ShowDialog($form) -eq 'OK') { [IO.Path]::GetFullPath($picker.SelectedPath) }
    } finally { $picker.Dispose() }
}

$script:worker = $null
$timer = [Windows.Forms.Timer]::new()
$timer.Interval = 150

function Start-Operation($Message, $Command, $Arguments, $OnResult, $Context, [int]$MeasurementSeconds = 0, $ProgressLabel = 'Замер нагрузки') {
    if ($portable -and [OfficeCleanerHost]::IsSelfTest) { throw 'Запуск операций во время самопроверки запрещён.' }
    if ($null -ne $script:worker) { return }
    $status.Text = $Message
    Set-UiBusy $true $MeasurementSeconds
    $pipeline = [PowerShell]::Create()
    $cancellation = $null
    try {
        [void]$pipeline.AddScript("param(`$first, `$second, `$third, `$fourth)`n$core`n$Command")
        foreach ($argument in $Arguments) { [void]$pipeline.AddArgument($argument) }
        if ($MeasurementSeconds -gt 0) {
            $cancellation = [Threading.CancellationTokenSource]::new()
            [void]$pipeline.AddArgument($MeasurementSeconds).AddArgument($cancellation.Token)
        }
        $script:worker = @{
            Pipeline = $pipeline; Async = $pipeline.BeginInvoke(); Callback = $OnResult; Context = $Context
            Cancellation = $cancellation; Duration = $MeasurementSeconds; Clock = [Diagnostics.Stopwatch]::StartNew(); Label = $ProgressLabel
        }
        $cancelMeasure.Enabled = $true
        $cancelMeasure.Visible = $null -ne $cancellation
        $timer.Start()
    } catch {
        $pipeline.Dispose()
        if ($cancellation) { $cancellation.Dispose() }
        $script:worker = $null
        Set-UiBusy $false
        $status.Text = 'Не удалось начать операцию: ' + $_.Exception.Message
    }
}

function Complete-Operation {
    if ($null -eq $script:worker) { return }
    if (-not $script:worker.Async.IsCompleted) {
        if ($script:worker.Cancellation -and -not $script:worker.Cancellation.IsCancellationRequested) {
            $elapsedSeconds = [Math]::Min($script:worker.Duration, [Math]::Floor($script:worker.Clock.Elapsed.TotalSeconds))
            $progress.Value = $elapsedSeconds
            $status.Text = if ($elapsedSeconds -ge $script:worker.Duration) { 'Завершаю замер…' }
                           else { "$($script:worker.Label): $elapsedSeconds / $($script:worker.Duration) с. Дождитесь окончания замера." }
        }
        return
    }
    $timer.Stop()
    $operation = $script:worker
    $script:worker = $null
    try {
        $output = $operation.Pipeline.EndInvoke($operation.Async)
        if ($operation.Cancellation -and $operation.Cancellation.IsCancellationRequested) { $status.Text = 'Замер отменён.' }
        else {
            if ($operation.Pipeline.HadErrors) { throw $operation.Pipeline.Streams.Error[0] }
            & $operation.Callback $output $operation.Context
        }
    } catch {
        if ($operation.Cancellation -and $operation.Cancellation.IsCancellationRequested) { $status.Text = 'Замер отменён.' }
        else {
            $status.Text = 'Не удалось завершить действие. Подробности: ' + $_.Exception.GetBaseException().Message
            if ($ui.Current -eq $cleanup -and -not $cleanup.List.Items.Count) {
                $cleanup.Hint.Text = 'Проверка не завершилась. Попробуйте ещё раз или посмотрите подробности внизу.'
            }
        }
    }
    finally {
        $operation.Pipeline.Dispose()
        if ($operation.Cancellation) { $operation.Cancellation.Dispose() }
        $cancelMeasure.Visible = $false
        Set-UiBusy $false
    }
}

function Cancel-Measurement {
    if ($script:worker -and $script:worker.Cancellation) {
        $script:worker.Cancellation.Cancel()
        $cancelMeasure.Enabled = $false
        $status.Text = 'Отменяю замер…'
    }
}

$timer.Add_Tick({ Complete-Operation })
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($null -ne $script:worker) { $eventArgs.Cancel = $true; Cancel-Measurement }
})

$cleanup = New-View 'Очистка' '1. Проверьте файлы.  2. Отметьте ненужные.  3. Проверьте выбор перед удалением. Ни один файл не удаляется автоматически.' @(@('Категория',147),@('Размер',92),@('Файл',210),@('Почему найден',280),@('Путь',460)) -Checkable
$cleanup.Ready = 'Начните с кнопки «Проверить файлы». Это только просмотр, ничего не удалится.'
. ([scriptblock]::Create((Read-OfficeAsset 'DetailsViews.ps1')))
. ([scriptblock]::Create((Read-OfficeAsset 'DiskMapView.ps1')))
. ([scriptblock]::Create((Read-OfficeAsset 'GrowthView.ps1')))
$deep = New-View 'Анализ диска' 'Выберите локальный диск или папку. Анализ ничего не удаляет. Личные и указанные в профиле папки исключены.' @(@('Тип',165),@('Размер',100),@('Путь',530),@('Примечание',340))
$memory = New-View 'ОЗУ' 'Рабочий набор — физическая память процесса, включая общие страницы. Это не оценка того, сколько ОЗУ освободится при закрытии.' @(@('Процесс',300),@('PID',115),@('Рабочий набор',180))
$diagnostics = New-View 'Почему тормозит?' 'Замер на 60 секунд. ЦП — доля от мощности всего процессора. Ввод-вывод включает диск, сеть и устройства. ОЗУ — рабочий набор.' @(@('Процесс',155),@('PID',58),@('ЦП сред. / пик',115),@('Ввод-вывод ср. / пик',175),@('ОЗУ ср. / пик',160),@('Характер нагрузки',230))
$startup = New-View 'Автозагрузка' 'Список справочный и не показывает состояние переключателей. Отключайте только знакомые приложения в Windows; не трогайте VPN, антивирус и офисные агенты.' @(@('Запись',245),@('Расположение',335),@('Команда',640))
$report = New-View 'Отчёт' 'Журнал последней очистки хранится до закрытия программы. Изменение свободного места может включать параллельную работу Windows и других программ.' @(@('Результат',130),@('Путь',545),@('Подробности',590))
$cleanupState = @{ Reasons = @(); Loading = $false; Checked = 0; Bytes = [long]0; ProfileKey = ''; ProfileText = '' }
$reportState = @{ Reasons = @() }
$deepState = @{ Reasons = @(); Groups = @() }

function Start-CleanupScan {
    $cleanupState.ProfileKey = ''
    $cleanupState.ProfileText = ''
    Reset-CleanupSelection
    $cleanup.List.Items.Clear()
    $planButton.Enabled = $false
    $cleanup.Hint.Text = 'Проверяю старые временные файлы и кэш. На этом шаге ничего не удаляется.'
    $cleanupReasons.Enabled = $false
    Start-Operation 'Ищу временные файлы и кэш…' 'Find-CleanupCandidates $first $second' @($profilePath, $nativePath) {
        param($output)
        $result = $output[0]
        $cleanupState.ProfileKey = $result.ProfileKey
        $cleanupState.ProfileText = $result.ProfileText
        $cleanupState.Reasons = $result.Reasons
        $cleanupReasons.Enabled = $true
        $cache = [long]0; $temp = [long]0
        $hasCache = $false
        $cleanupState.Loading = $true
        $cleanup.List.BeginUpdate()
        try {
            foreach ($file in ($result.Files | Sort-Object Category, @{Expression='Bytes'; Descending=$true})) {
                Add-Row $cleanup.List @($file.Category, (Format-Size $file.Bytes), [IO.Path]::GetFileName($file.Path), $file.Reason, $file.Path) $file
                if ($file.InPlan) { $hasCache = $true }
                if ($file.Category -eq 'Можно очистить') { $cache += $file.Bytes } else { $temp += $file.Bytes }
            }
        } finally { $cleanup.List.EndUpdate(); $cleanupState.Loading = $false }
        $planButton.Enabled = $hasCache
        Update-CleanupSelection
        $cleanup.Hint.Text = if (-not $result.Files.Count) { 'В просмотренных папках не найдено файлов, подходящих под правила очистки.' }
                             elseif ($hasCache) { 'Отметьте ненужные файлы или нажмите «Отметить только кэш». Временные файлы не выбираются автоматически.' }
                             else { 'Найдены только временные файлы. Проверьте названия и пути, прежде чем отмечать строки.' }
        $status.Text = "Кэш: $(Format-Size $cache) · На ручную проверку: $(Format-Size $temp) · Исключено: $($result.Guarded) · Пропущено: $($result.Skipped)"
        if ($result.Partial -or $result.Warnings.Count) { $status.Text += "`r`nПроверка неполная. Подробности — «Почему пропущено?»." }
    }
}

function Update-CleanupSelection {
    $selectionSummary.Text = "Выбрано: $($cleanupState.Checked) · $(Format-Size $cleanupState.Bytes)"
    $deleteButton.Enabled = $cleanupState.Checked -gt 0
    if (-not $highContrast) {
        $deleteButton.BackColor = if ($cleanupState.Checked -gt 0) { $theme.Accent } else { $theme.Surface }
    }
    $clearSelection.Enabled = $cleanupState.Checked -gt 0
}

function Reset-CleanupSelection {
    $cleanupState.Checked = 0
    $cleanupState.Bytes = [long]0
    Update-CleanupSelection
}

$cleanup.List.Add_ItemCheck({
    param($sender, $eventArgs)
    if ($cleanupState.Loading -or $eventArgs.NewValue -eq $eventArgs.CurrentValue) { return }
    $direction = if ($eventArgs.NewValue -eq 'Checked') { 1 } else { -1 }
    $cleanupState.Checked += $direction
    $cleanupState.Bytes += $direction * $sender.Items[$eventArgs.Index].Tag.Bytes
    Update-CleanupSelection
})
[void](New-Action $cleanup 'Проверить файлы' { Start-CleanupScan } 'Primary')
$planButton = New-Action $cleanup 'Отметить только кэш' {
    $cleanupState.Loading = $true
    try {
        Reset-CleanupSelection
        foreach ($row in $cleanup.List.Items) {
            $row.Checked = [bool]$row.Tag.InPlan
            if ($row.Checked) { $cleanupState.Checked++; $cleanupState.Bytes += $row.Tag.Bytes }
        }
    } finally { $cleanupState.Loading = $false }
    Update-CleanupSelection
    $cleanup.Hint.Text = 'Отмечен кэш Direct3D. Нажмите «Предпросмотр», чтобы проверить список и полные пути.'
    $status.Text = 'Отмечен только старый кэш Direct3D. Ничего не удалено.'
}
$planButton.Enabled = $false
$clearSelection = New-StyledButton 'Снять отметки' {
    $cleanupState.Loading = $true
    try {
        foreach ($row in $cleanup.List.Items) { $row.Checked = $false }
        Reset-CleanupSelection
    } finally { $cleanupState.Loading = $false }
    $status.Text = 'Все отметки сняты. Файлы остались на месте.'
}
$clearSelection.Enabled = $false
$clearSelection.Dock = 'Right'
$deleteButton = New-StyledButton 'Предпросмотр' {
    $selection = @($cleanup.List.CheckedItems | ForEach-Object { $_.Tag })
    if (-not $selection.Count) { $status.Text = 'Сначала отметьте нужные строки.'; return }
    $size = [long]($selection | Measure-Object -Property Bytes -Sum).Sum
    if (-not $cleanupState.ProfileKey -or -not $cleanupState.ProfileText) {
        $status.Text = 'Профиль защиты не проверен. Проверьте файлы заново.'
        return
    }
    if (-not (Confirm-FileCleanup $selection $size $cleanupState.ProfileText)) {
        $status.Text = 'Файлы остались на месте. Можно изменить выбор или снять все отметки.'
        return
    }
    $cleanup.List.Items.Clear()
    Reset-CleanupSelection
    $planButton.Enabled = $false
    $cleanup.Hint.Text = 'Проверка завершена. Для нового списка нажмите «Проверить файлы».'
    $report.List.Items.Clear()
    $reportReasons.Enabled = $false
    Start-Operation 'Проверяю и удаляю только отмеченные файлы…' 'Clear-SelectedFiles $first $second $third $fourth' @(,$selection; $profilePath; $nativePath; $cleanupState.ProfileKey) {
        param($output)
        $result = $output[0]
        $reportState.Reasons = $result.Reasons
        $reportReasons.Enabled = $true
        $report.List.BeginUpdate()
        try { foreach ($entry in $result.Log) { Add-Row $report.List @($entry.Result, $entry.Path, $entry.Detail) $null } }
        finally { $report.List.EndUpdate() }
        $change = $result.After - $result.Before
        $sign = if ($change -lt 0) { '−' } else { '+' }
        $summary = "Удалено: $($result.Deleted) · размер файлов: $(Format-Size $result.Bytes) · пропущено: $($result.Log.Count - $result.Deleted)`r`nСвободно: $(Format-Size $result.Before) → $(Format-Size $result.After) ($sign$(Format-Size ([Math]::Abs($change))))"
        $report.Hint.Text = $summary
        $status.Text = 'Очистка завершена. Чтобы получить новый список, запустите проверку ещё раз.'
        Show-Page $report
        $status.Text = 'Готово. Список показывает, что удалено и что осталось.'
    }
} 'Primary'
$deleteButton.Enabled = $false
if (-not $highContrast) { $deleteButton.BackColor = $theme.Surface }
$selectionBar = [Windows.Forms.Panel]::new()
$selectionBar.Dock = 'Bottom'
$selectionBar.Height = 52
$selectionBar.BackColor = $theme.Tint
$selectionBar.Padding = [Windows.Forms.Padding]::new(12, 7, 8, 7)
$deleteButton.Dock = 'Right'
$selectionSummary = New-UiLabel 'Выбрано: 0 · 0 байт' $fonts.Strong $theme.Text
$selectionSummary.Dock = 'Fill'
$selectionSummary.TextAlign = 'MiddleLeft'
$selectionBar.Controls.AddRange(@($selectionSummary, $clearSelection, $deleteButton))
$cleanup.Page.Controls.Add($selectionBar)
$cleanup.Page.Controls.SetChildIndex($selectionBar, 1)
$cleanupReasons = New-Action $cleanup 'Почему пропущено?' { Show-ScanReasons $cleanupState.Reasons }
$cleanupReasons.Enabled = $false
$reportReasons = New-Action $report 'Почему пропущено?' { Show-ScanReasons $reportState.Reasons }
$reportReasons.Enabled = $false
[void](New-Action $cleanup 'Память Windows' { Open-WindowsSettings 'storagesense' })
function Open-ProtectionProfile {
    if ($portable -and [OfficeCleanerHost]::IsSelfTest) { throw 'Изменение профиля во время самопроверки запрещено.' }
    # Load the same path and file checks used by workers into this local scope only.
    . ([scriptblock]::Create($core))
    $folder = [IO.Path]::GetDirectoryName($profilePath)
    if ($portable) {
        Test-PlainLocalPath ([IO.Path]::GetDirectoryName($folder))
        if (-not [IO.Directory]::Exists($folder)) {
            [void][IO.Directory]::CreateDirectory($folder)
        }
    }
    Test-PlainLocalPath $folder
    [OfficeCleanerFile]::CheckProtectedLocation($folder)
    if ($portable -and -not [IO.File]::Exists($profilePath)) {
        $defaultProfile = [Text.Encoding]::UTF8.GetBytes((Read-OfficeAsset 'ProtectedFolders.txt'))
        $profileStream = [IO.File]::Open($profilePath, 'CreateNew', 'Write', 'None')
        try {
            $profileStream.Write($defaultProfile, 0, $defaultProfile.Length)
        } finally { $profileStream.Dispose() }
    }
    # The editor may save through an existing link. Reject both reparse points
    # and files with more than one hard link before handing it the path.
    [void](Get-OfficeManagedHash $profilePath)
    Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'notepad.exe') -ArgumentList ('"' + $profilePath + '"')
}
[void](New-Action $cleanup 'Профиль защиты' {
    try { Open-ProtectionProfile }
    catch { $status.Text = 'Не удалось безопасно открыть профиль защиты. Проверьте путь и права доступа. ' + $_.Exception.Message }
})

function Start-DeepScan($root, [bool]$FindDuplicates) {
    $deep.List.Items.Clear()
    $deepReasons.Enabled = $false
    $duplicateButton.Enabled = $false
    Start-Operation "Анализирую $root…" 'Find-DiskUsage $first $second $third $fourth' @($root, $profilePath, $FindDuplicates, $nativePath) {
        param($output)
        $result = $output[0]
        $deepState.Reasons = $result.Reasons
        $deepState.Groups = $result.Duplicates
        $deepReasons.Enabled = $true
        $duplicateButton.Enabled = $result.Duplicates.Count -gt 0
        $deep.List.BeginUpdate()
        try { foreach ($entry in $result.Rows) { Add-Row $deep.List @($entry.Category, (Format-Size $entry.Bytes), $entry.Path, $entry.Reason) $null } }
        finally { $deep.List.EndUpdate() }
        $status.Text = "Просмотрено файлов: $($result.Count) · защищённых элементов: $($result.Guarded) · пропущено: $($result.Skipped) · групп совпадений: $($result.Duplicates.Count)"
        if ($result.Partial) { $status.Text += "`r`nДостигнут лимит сканирования. Для полного результата выберите папку меньшего размера." }
    }
}
[void](New-Action $deep 'Выбрать папку и сканировать' {
    $root = Select-LocalFolder 'Выберите папку или локальный диск для анализа'
    if ($root) { Start-DeepScan $root $hashBox.Checked }
} 'Primary')
$hashBox = [Windows.Forms.CheckBox]::new()
$hashBox.Text = 'Искать дубликаты'
$hashBox.AccessibleDescription = 'Сравнивает размер и SHA-256 файлов от 1 МиБ.'
$hashBox.AutoSize = $true
$hashBox.Margin = [Windows.Forms.Padding]::new(8, 9, 0, 0)
$deep.Bar.Controls.Add($hashBox)
$duplicateButton = New-Action $deep 'Группы дубликатов' { Show-DuplicateGroups $deepState.Groups }
$duplicateButton.Enabled = $false
$deepReasons = New-Action $deep 'Почему пропущено?' { Show-ScanReasons $deepState.Reasons }
$deepReasons.Enabled = $false

[void](New-Action $memory 'Обновить список' {
    $memory.List.Items.Clear()
    Start-Operation 'Читаю список процессов…' 'Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 80 ProcessName, Id, WorkingSet64' @() {
        param($output)
        foreach ($process in $output) { Add-Row $memory.List @($process.ProcessName, $process.Id, (Format-Size $process.WorkingSet64)) $null }
        $status.Text = "Показано процессов: $($output.Count). Программа не завершает процессы и не сбрасывает кэш ОЗУ."
    }
})
[void](New-Action $memory 'Диспетчер задач' { Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'taskmgr.exe') })

function Format-Rate([double]$BytesPerSecond) {
    return "$(Format-Size ([long]$BytesPerSecond))/с"
}

function Show-PerformanceResults {
    if (-not $diagnosticState.Result) { return }
    $result = $diagnosticState.Result
    $sortKey = @('AvgCpu', 'AvgIO', 'AvgMemory')[$rank.SelectedIndex]
    $tip = switch ($sortKey) {
        'AvgCpu' { 'Проверьте, нет ли у лидера фоновых задач: синхронизации, обновлений или обработки файлов.' }
        'AvgIO' { 'Ввод-вывод включает сеть и устройства. Для диска по процессам откройте «Монитор ресурсов» → «Диск».' }
        'AvgMemory' { 'Сравните среднее и пик. Для знакомых приложений проверьте открытые вкладки и проекты.' }
    }
    $diagnostics.Hint.Text = $tip + "`r`n" + 'Устойчиво: ≥1% всего ЦП или ≥1 МиБ/с ввода-вывода не менее половины замера.'
    $diagnostics.List.BeginUpdate()
    try {
        $diagnostics.List.Items.Clear()
        foreach ($row in ($result.Processes | Sort-Object -Property $sortKey -Descending | Select-Object -First 40)) {
            $cpu = $io = '—'
            if ($row.Intervals -gt 0) {
                $cpu = '{0:N1}% / {1:N1}%' -f $row.AvgCpu, $row.PeakCpu
                $io = "$(Format-Rate $row.AvgIO) / $(Format-Rate $row.PeakIO)"
            }
            $memorySize = "$(Format-Size $row.AvgMemory) / $(Format-Size $row.PeakMemory)"
            $pattern = $row.Pattern
            if ($row.Seen -lt $result.Points) { $pattern += " · виден $($row.Seen)/$($result.Points) точек" }
            Add-Row $diagnostics.List @($row.Name, $row.Id, $cpu, $io, $memorySize, $pattern.TrimStart(' ', '·')) $null
        }
    } finally { $diagnostics.List.EndUpdate() }
}

$diagnosticState = @{ Result = $null }
[void](New-Action $diagnostics 'Начать замер · 60 сек' {
    $diagnosticState.Result = $null
    $diagnostics.List.Items.Clear()
    Start-Operation 'Запускаю минутный замер…' 'Measure-OfficePerformance $first $second' @() {
        param($output)
        $result = $output[0]
        $diagnosticState.Result = $result
        Show-PerformanceResults
        $disk = if ($null -ne $result.DiskRate) { Format-Rate $result.DiskRate } else { 'нет данных' }
        $status.Text = "Готово: $([Math]::Round($result.Elapsed)) с, $($result.Intervals) интервалов. Физические диски: $disk (чтение + запись, в среднем).`r`nПоказано до 40 процессов, отсортированных по среднему значению выбранной метрики."
    } -MeasurementSeconds 60
} 'Primary')
[void](New-Action $diagnostics 'Монитор ресурсов' {
    try { Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'resmon.exe') }
    catch { $status.Text = 'Не удалось открыть монитор ресурсов: ' + $_.Exception.Message }
})
$rank = [Windows.Forms.ComboBox]::new()
$rank.DropDownStyle = 'DropDownList'
$rank.Width = 155
$rank.Margin = [Windows.Forms.Padding]::new(9, 7, 0, 0)
$rank.AccessibleName = 'Сортировка результатов'
$rank.Items.AddRange(@('Лидеры по ЦП', 'По вводу-выводу', 'По ОЗУ'))
$rank.SelectedIndex = 0
$rank.Add_SelectedIndexChanged({ Show-PerformanceResults })
$diagnostics.Bar.Controls.Add($rank)

[void](New-Action $startup 'Обновить список' {
    $startup.List.Items.Clear()
    Start-Operation 'Читаю записи автозагрузки…' 'Get-CimInstance Win32_StartupCommand | Sort-Object Name | Select-Object Name, Location, Command' @() {
        param($output)
        foreach ($entry in $output) { Add-Row $startup.List @($entry.Name, $entry.Location, $entry.Command) $null }
        $status.Text = "Найдено записей: $($output.Count). Изменения и возврат настроек — в параметрах Windows."
    }
})
[void](New-Action $startup 'Управлять автозагрузкой' { Open-WindowsSettings 'startupapps' })
[void](New-Action $startup 'Установленные приложения' { Open-WindowsSettings 'appsfeatures' })

. ([scriptblock]::Create((Read-OfficeAsset 'HomeView.ps1')))
$dashboard = Initialize-HomeView
Add-NavCaption 'БЫСТРЫЙ СТАРТ'
foreach ($view in @($dashboard, $cleanup, $map, $diagnostics)) { Add-Navigation $view }
Add-NavCaption 'ИНСТРУМЕНТЫ'
foreach ($view in @($growth, $deep, $memory, $startup, $report)) { Add-Navigation $view }
Show-Page $dashboard

try {
    if ($portable -and [OfficeCleanerHost]::IsSelfTest) {
        . ([scriptblock]::Create((Read-OfficeAsset 'SelfTest.ps1')))
    } else {
        [void]$form.ShowDialog()
    }
} finally {
    $timer.Dispose()
    $mapTips.Dispose()
    if ($portable) { $form.Icon.Dispose() }
    $form.Dispose()
    foreach ($font in $fonts.Values) { $font.Dispose() }
}
