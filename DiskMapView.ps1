function Get-MapTiles($Entries, [Drawing.Rectangle]$Bounds) {
    if ($Entries.Count -eq 0 -or $Bounds.Width -lt 2 -or $Bounds.Height -lt 2) { return }
    if ($Entries.Count -eq 1) {
        [pscustomobject]@{ Entry = $Entries[0]; Bounds = $Bounds }
        return
    }
    $total = ($Entries | Measure-Object -Property Bytes -Sum).Sum
    $firstSize = 0.0
    $split = 0
    do { $firstSize += $Entries[$split].Bytes; $split++ }
    while ($split -lt $Entries.Count - 1 -and $firstSize + $Entries[$split].Bytes / 2 -lt $total / 2)
    $ratio = $firstSize / $total
    if ($Bounds.Width -ge $Bounds.Height) {
        $width = [Math]::Max(1, [Math]::Min($Bounds.Width - 1, [int]($Bounds.Width * $ratio)))
        $first = [Drawing.Rectangle]::new($Bounds.X, $Bounds.Y, $width, $Bounds.Height)
        $second = [Drawing.Rectangle]::new($Bounds.X + $width, $Bounds.Y, $Bounds.Width - $width, $Bounds.Height)
    } else {
        $height = [Math]::Max(1, [Math]::Min($Bounds.Height - 1, [int]($Bounds.Height * $ratio)))
        $first = [Drawing.Rectangle]::new($Bounds.X, $Bounds.Y, $Bounds.Width, $height)
        $second = [Drawing.Rectangle]::new($Bounds.X, $Bounds.Y + $height, $Bounds.Width, $Bounds.Height - $height)
    }
    Get-MapTiles @($Entries[0..($split - 1)]) $first
    Get-MapTiles @($Entries[$split..($Entries.Count - 1)]) $second
}

function Update-DiskMap {
    $mapPanel.SuspendLayout()
    try {
        for ($index = $mapPanel.Controls.Count - 1; $index -ge 0; $index--) { $mapPanel.Controls[$index].Dispose() }
        if (-not $mapState.Data) { return }
        $data = $mapState.Data
        $folders = @($data.Folders | Where-Object Bytes -gt 0)
        $entries = @($folders | Select-Object -First 12)
        if ($data.Loose -gt 0) { $entries += [pscustomobject]@{ Name = 'Файлы в этой папке'; Bytes = $data.Loose; Path = $null } }
        if ($folders.Count -gt 12) {
            $others = [long]($folders | Select-Object -Skip 12 | Measure-Object -Property Bytes -Sum).Sum
            $entries += [pscustomobject]@{ Name = 'Остальные папки'; Bytes = $others; Path = $null }
        }
        if ($entries.Count -eq 0) {
            $empty = [Windows.Forms.Label]::new()
            $empty.Text = 'Нет просмотренных файлов ненулевого размера.'
            $empty.Dock = 'Fill'
            $empty.TextAlign = 'MiddleCenter'
            $mapPanel.Controls.Add($empty)
            return
        }
        $width = $mapPanel.ClientSize.Width - 12
        $height = $mapPanel.ClientSize.Height - 10
        if ($width -lt 2 -or $height -lt 2) { return }
        $tiles = @(Get-MapTiles @($entries | Sort-Object Bytes -Descending) ([Drawing.Rectangle]::new(6, 4, $width, $height)))
        $colors = @('#16476e', '#0a6358', '#4a4273', '#245c77', '#2e5443')
        $index = 0
        foreach ($tile in $tiles) {
            if ($tile.Bounds.Width -lt 5 -or $tile.Bounds.Height -lt 5) { continue }
            $entry = $tile.Entry
            $label = $entry.Name + [Environment]::NewLine + (Format-Size $entry.Bytes)
            if ($entry.Path) {
                $block = [Windows.Forms.Button]::new()
                $block.UseMnemonic = $false
                if (-not $highContrast) {
                    $block.FlatStyle = 'Flat'
                    $block.FlatAppearance.BorderSize = 0
                }
                $block.Tag = $entry.Path
                $block.Add_Click({ param($sender, $eventArgs) Start-DiskMapScan $sender.Tag $false })
                $color = $colors[$index % $colors.Count]
            } else {
                $block = [Windows.Forms.Label]::new()
                $block.TextAlign = 'MiddleCenter'
                $color = '#455568'
            }
            $index++
            $block.Text = $label
            $block.AccessibleName = $label
            if (-not $highContrast) {
                $block.BackColor = [Drawing.ColorTranslator]::FromHtml($color)
                $block.ForeColor = [Drawing.Color]::White
            }
            $block.Bounds = [Drawing.Rectangle]::new($tile.Bounds.X, $tile.Bounds.Y, $tile.Bounds.Width - 2, $tile.Bounds.Height - 2)
            $mapTips.SetToolTip($block, $label.Replace([Environment]::NewLine, ' · '))
            $mapPanel.Controls.Add($block)
        }
    } finally { $mapPanel.ResumeLayout() }
}

function Start-DiskMapScan($Path, [bool]$NewRoot) {
    Start-Operation "Строю карту: $Path…" 'Get-DiskMapLevel $first $second' @($Path, $profilePath) {
        param($output, $setRoot)
        $data = $output[0]
        if ($setRoot) { $mapState.Root = $data.Path }
        $mapState.Data = $data
        $mapReasons.Enabled = $true
        $mapBack.Enabled = $data.Path -ne $mapState.Root
        $map.Hint.Text = $data.Path + [Environment]::NewLine + 'Клик по цветной плитке или двойной клик по строке справа открывает папку.'
        $map.List.BeginUpdate()
        try {
            $map.List.Items.Clear()
            foreach ($folder in ($data.Folders | Select-Object -First 250)) {
                Add-Row $map.List @($folder.Name, (Format-Size $folder.Bytes)) $folder.Path
            }
        } finally { $map.List.EndUpdate() }
        Update-DiskMap
        $status.Text = "Просмотрено: $($data.Scanned) файлов · $(Format-Size $data.Total) · исключено: $($data.Guarded) · пропущено: $($data.Skipped)."
        if ($data.Partial) { $status.Text += [Environment]::NewLine + 'Карта частичная: достигнут лимит сканирования. Выберите подпапку для отдельного анализа.' }
        elseif ($data.Folders.Count -gt 250) { $status.Text += [Environment]::NewLine + 'Справа показаны 250 крупнейших папок. Другую папку можно выбрать вручную.' }
    } -Context $NewRoot
}

$map = New-View 'Карта диска' 'Размер плитки соответствует сумме просмотренных файлов. Защищённые папки исключены. Карта ничего не удаляет.' @(@('Папка',168),@('Размер',92))
$mapState = @{ Root = $null; Data = $null }
$mapTips = [Windows.Forms.ToolTip]::new()
$map.List.Dock = 'Right'
$map.List.Width = 283
$mapPanel = [Windows.Forms.Panel]::new()
$mapPanel.Dock = 'Fill'
$mapPanel.BackColor = $theme.Tint
$map.Page.Controls.Add($mapPanel)
$map.Page.Controls.SetChildIndex($mapPanel, 0)
$mapPanel.Add_Resize({ Update-DiskMap })
$map.List.Add_ItemActivate({
    if ($map.List.SelectedItems.Count) { Start-DiskMapScan $map.List.SelectedItems[0].Tag $false }
})
[void](New-Action $map 'Выбрать диск или папку' {
    $path = Select-LocalFolder 'Выберите диск или папку для карты'
    if ($path) { Start-DiskMapScan $path $true }
} 'Primary')
$mapBack = New-Action $map 'На уровень выше' {
    if ($mapState.Data.Path -ne $mapState.Root) {
        $parent = [IO.Path]::GetDirectoryName($mapState.Data.Path)
        if ($parent) { Start-DiskMapScan $parent $false }
    }
}
$mapBack.Enabled = $false
$mapReasons = New-Action $map 'Почему пропущено?' { Show-ScanReasons $mapState.Data.Reasons }
$mapReasons.Enabled = $false
