function New-DetailWindow($Title) {
    $window = [Windows.Forms.Form]::new()
    $window.Text = $Title
    if ($portable) { $window.Icon = $form.Icon }
    $window.Font = $form.Font
    $window.BackColor = $theme.Canvas
    $window.ForeColor = $theme.Text
    $window.Size = [Drawing.Size]::new([Math]::Min(930, $form.Width), [Math]::Min(470, $form.Height))
    $window.MinimumSize = [Drawing.Size]::new([Math]::Min(650, $window.Width), [Math]::Min(330, $window.Height))
    $window.StartPosition = 'CenterParent'
    $window
}

function New-CleanupPreview($Selection, [long]$Bytes, [string]$ProfileText = '') {
    if (-not $Selection.Count) { throw 'Для предпросмотра выберите хотя бы один файл.' }
    $window = New-DetailWindow 'Предпросмотр  ·  Аудит-Консалтинг  ·  FMT'
    $window.Size = [Drawing.Size]::new([Math]::Min(960, $form.Width), [Math]::Min(645, $form.Height))
    $window.KeyPreview = $true
    $window.Padding = [Windows.Forms.Padding]::new(14)
    $minimumWidth = [Math]::Min(660, $window.Width)
    $textWidth = [Math]::Max(200, $minimumWidth - ($window.Width - $window.ClientSize.Width) - $window.Padding.Horizontal - 12)
    $manualCount = 0
    foreach ($item in $Selection) { if (!$item.InPlan) { $manualCount++ } }
    $heading = New-UiLabel "Выбрано файлов - $($Selection.Count)    ·    $(Format-Size $Bytes)" $fonts.Card $theme.Text 36
    $heading.Height = [Math]::Max(36, (Get-UiTextSize $heading $textWidth).Height + 8)
    $warningText = if ($manualCount) {
        "Временных файлов помимо кэша - $manualCount. Проверьте, что они вам больше не нужны."
    } else { 'Выбран только кэш Direct3D. Проверьте пути к файлам перед удалением.' }
    $warning = New-UiLabel $warningText $fonts.Body $theme.Text 48
    $warning.Height = [Math]::Max(32, (Get-UiTextSize $warning $textWidth).Height + 8)
    $profileInfo = [Windows.Forms.TextBox]::new()
    $profileInfo.TabIndex = 0
    $profileInfo.AccessibleName = 'Действующий профиль защиты'
    $profileInfo.Multiline = $true
    $profileInfo.ReadOnly = $true
    $profileInfo.TabStop = $true
    $profileInfo.Dock = 'Top'
    $profileInfo.Height = [Math]::Max(46, $fonts.Body.Height * 2 + 8)
    $profileInfo.ScrollBars = 'Vertical'
    $hasProfile = ![string]::IsNullOrWhiteSpace($ProfileText)
    $profileInfo.Text = if ($hasProfile) { $ProfileText } else { 'Не удалось проверить профиль защиты. Удаление недоступно.' }
    $list = [Windows.Forms.ListView]::new()
    $list.AccessibleName = 'Выбранные для удаления файлы'
    $list.AccessibleDescription = 'Стрелками выберите файл, затем нажмите Ctrl+L для выделения полного пути.'
    $list.TabIndex = 1
    $list.Dock = 'Fill'
    $list.View = 'Details'
    $list.FullRowSelect = $true
    $list.MultiSelect = $false
    $list.HideSelection = $false
    $list.ShowItemToolTips = $true
    [void]$list.Columns.Add('Размер', [Math]::Max(100, $fonts.Body.Height * 6))
    [void]$list.Columns.Add('Файл', 225)
    [void]$list.Columns.Add('Категория', [Math]::Max(160, $fonts.Body.Height * 9))
    [void]$list.Columns.Add('Полный путь', 285)
    $list.Add_ClientSizeChanged({
        param($sender, $eventArgs)
        if ($sender.ClientSize.Width -lt 200) { return }
        $free = $sender.ClientSize.Width - $sender.Columns[0].Width - $sender.Columns[2].Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 4
        $nameWidth = [Math]::Max(135, [Math]::Min(288, [int]($free * 0.4)))
        $pathWidth = [Math]::Max(145, $free - $nameWidth)
        if ($sender.Columns[1].Width -ne $nameWidth) { $sender.Columns[1].Width = $nameWidth }
        if ($sender.Columns[3].Width -ne $pathWidth) { $sender.Columns[3].Width = $pathWidth }
    })
    $list.BeginUpdate()
    try {
        foreach ($item in $Selection) {
            Add-Row $list @((Format-Size $item.Bytes), [IO.Path]::GetFileName($item.Path), $item.Category, $item.Path) $item
        }
    } finally { $list.EndUpdate() }
    $pathLabel = New-UiLabel 'Полный путь    ·    Ctrl+L выделяет путь для копирования' $fonts.Small $theme.Muted
    $pathLabel.Dock = 'Bottom'
    $pathLabel.Height = (Get-UiTextSize $pathLabel $textWidth).Height + 9
    $pathLabel.TextAlign = 'MiddleLeft'
    $pathBox = [Windows.Forms.TextBox]::new()
    $pathBox.TabIndex = 2
    $pathBox.AccessibleName = 'Полный путь к выбранному файлу'
    $pathBox.Multiline = $true
    $pathBox.ReadOnly = $true
    $pathBox.Dock = 'Bottom'
    $pathBox.Height = [Math]::Max(46, $fonts.Body.Height * 2 + 8)
    $pathBox.ScrollBars = 'Vertical'
    $pathBox.Text = $Selection[0].Path
    $list.Tag = $pathBox
    $list.Items[0].Selected = $true
    $window.Tag = $pathBox
    $window.Add_KeyDown({
        param($sender, $keyArgs)
        if ($keyArgs.Modifiers -eq [Windows.Forms.Keys]::Control -and $keyArgs.KeyCode -eq [Windows.Forms.Keys]::L) {
            $keyArgs.SuppressKeyPress = $true
            $sender.ActiveControl = $sender.Tag
            $sender.Tag.SelectAll()
        }
    })
    $list.Add_SelectedIndexChanged({
        param($sender, $eventArgs)
        $sender.Tag.Text = if ($sender.SelectedItems.Count) { $sender.SelectedItems[0].Tag.Path } else { '' }
    })
    $buttons = [Windows.Forms.FlowLayoutPanel]::new()
    $buttons.TabIndex = 4
    $buttons.Dock = 'Bottom'
    $buttons.Height = 53
    $buttons.Padding = [Windows.Forms.Padding]::new(0, 9, 0, 0)
    $buttons.FlowDirection = 'RightToLeft'
    $leave = New-StyledButton 'Оставить файлы' {} 'Primary'
    $leave.TabIndex = 0
    $leave.DialogResult = 'Cancel'
    $remove = New-StyledButton 'Удалить без корзины' {} 'Danger'
    $remove.TabIndex = 1
    $remove.DialogResult = 'Yes'
    $remove.Enabled = $false
    $buttonHeight = [Math]::Max($remove.PreferredSize.Height, $leave.PreferredSize.Height)
    $buttonRows = if ($remove.PreferredSize.Width + $leave.PreferredSize.Width + 16 -gt $textWidth) { 2 } else { 1 }
    $buttons.Height = ($buttonHeight + 8) * $buttonRows + $buttons.Padding.Vertical
    $confirm = [Windows.Forms.CheckBox]::new()
    $confirm.TabIndex = 3
    $confirm.Dock = 'Bottom'
    $confirm.ForeColor = if ($highContrast) { $theme.Text } else { $theme.Danger }
    $confirm.Font = $fonts.Strong
    $confirm.Text = 'Я проверил список. Понимаю, что файлы будут удалены без корзины.'
    $confirm.Height = [Math]::Max(44, (Get-UiTextSize $confirm ($textWidth - 30)).Height + 14)
    $confirm.Checked = $false
    $confirm.Enabled = $hasProfile
    $confirm.Tag = $remove
    $confirm.Add_CheckedChanged({ param($sender, $eventArgs) $sender.Tag.Enabled = $sender.Enabled -and $sender.Checked })
    $buttons.Controls.AddRange(@($leave, $remove))
    $window.Controls.AddRange(@($list, $pathLabel, $pathBox, $confirm, $buttons, $profileInfo, $warning, $heading))
    $fixedHeight = $window.Height - $window.ClientSize.Height + $window.Padding.Vertical +
        $heading.Height + $warning.Height + $profileInfo.Height + $pathLabel.Height + $pathBox.Height + $confirm.Height + $buttons.Height
    $minimumHeight = $fixedHeight + [Math]::Max(120, $fonts.Body.Height * 5)
    $window.MinimumSize = [Drawing.Size]::new($minimumWidth, [Math]::Min($form.Height, $minimumHeight))
    if ($minimumHeight -gt $form.Height) {
        $window.AutoScroll = $true
        $window.AutoScrollMinSize = [Drawing.Size]::new(0, $minimumHeight - ($window.Height - $window.ClientSize.Height))
    }
    $window.AcceptButton = $leave
    $window.CancelButton = $leave
    $window.ActiveControl = $leave
    [pscustomobject]@{ Window = $window; List = $list; Path = $pathBox; Confirm = $confirm; Remove = $remove; Leave = $leave; Summary = $warning; Profile = $profileInfo }
}

function Confirm-FileCleanup($Selection, [long]$Bytes, [string]$ProfileText) {
    if ([string]::IsNullOrWhiteSpace($ProfileText)) { return $false }
    $preview = New-CleanupPreview $Selection $Bytes $ProfileText
    try {
        return ($preview.Window.ShowDialog($form) -eq 'Yes' -and $preview.Confirm.Checked -and $preview.Remove.Enabled)
    } finally { $preview.Window.Dispose() }
}

function Show-ScanReasons($Reasons) {
    $window = New-DetailWindow 'Почему пропущено?'
    $hint = [Windows.Forms.Label]::new()
    $hint.Dock = 'Top'
    $hint.Height = 47
    $hint.Padding = [Windows.Forms.Padding]::new(8)
    $hint.Text = if ($Reasons.Count) {
        'Выберите причину, чтобы увидеть примеры. Пропущенная папка считается одним элементом независимо от её содержимого.'
    } else { 'В последней операции пропусков не зарегистрировано.' }
    $examples = [Windows.Forms.TextBox]::new()
    $examples.Dock = 'Bottom'
    $examples.Height = 125
    $examples.Multiline = $true
    $examples.ReadOnly = $true
    $examples.WordWrap = $false
    $examples.ScrollBars = 'Both'
    $list = [Windows.Forms.ListView]::new()
    $list.Dock = 'Fill'
    $list.View = 'Details'
    $list.FullRowSelect = $true
    $list.HideSelection = $false
    $list.ShowItemToolTips = $true
    $list.MultiSelect = $false
    [void]$list.Columns.Add('Причина', 565)
    [void]$list.Columns.Add('Кол-во', 95)
    foreach ($entry in ($Reasons | Sort-Object Count -Descending)) {
        Add-Row $list @($entry.Reason, $entry.Count) $entry
    }
    $list.Add_SelectedIndexChanged({
        if ($list.SelectedItems.Count) {
            $examples.Lines = @('Примеры путей (до пяти):') + @($list.SelectedItems[0].Tag.Examples)
        } else { $examples.Clear() }
    })
    $window.Controls.AddRange(@($list, $examples, $hint))
    try { [void]$window.ShowDialog($form) } finally { $window.Dispose() }
}

function Show-DuplicateGroups($Groups) {
    $window = New-DetailWindow 'Группы дубликатов'
    $hint = [Windows.Forms.Label]::new()
    $hint.Dock = 'Top'
    $hint.Height = 47
    $hint.Padding = [Windows.Forms.Padding]::new(8)
    $hint.Text = 'Разверните группу, чтобы увидеть пути. В группе совпадают размер и SHA-256. Ни один файл не отмечается и не удаляется.'
    $tree = [Windows.Forms.TreeView]::new()
    $tree.Dock = 'Fill'
    $tree.HideSelection = $false
    $index = 0
    foreach ($group in $Groups) {
        $index++
        $node = $tree.Nodes.Add("Группа $index · файлов: $($group.Count) · $(Format-Size $group.Bytes) каждый")
        foreach ($file in $group.Files) {
            $child = $node.Nodes.Add($file.Path)
            $child.Tag = $file.Path
        }
    }
    $openFolder = New-StyledButton 'Открыть папку выбранного файла' {
        try {
            $directory = [IO.Path]::GetDirectoryName($tree.SelectedNode.Tag)
            if (-not [IO.Directory]::Exists($directory)) { throw 'Папка больше не доступна.' }
            $argument = if ($directory.Length -eq 3) { $directory } else { '"' + $directory + '"' }
            Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe') -ArgumentList $argument
        } catch { [void][Windows.Forms.MessageBox]::Show($window, $_.Exception.Message, 'Не удалось открыть папку') }
    }
    $openFolder.Dock = 'Bottom'
    $openFolder.Enabled = $false
    $tree.Add_AfterSelect({ $openFolder.Enabled = [bool]$tree.SelectedNode.Tag })
    $window.Controls.AddRange(@($tree, $openFolder, $hint))
    try { [void]$window.ShowDialog($form) } finally { $window.Dispose() }
}
