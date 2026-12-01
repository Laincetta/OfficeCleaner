function New-DetailWindow($Title) {
    $window = [Windows.Forms.Form]::new()
    $window.Text = $Title
    if ($portable) { $window.Icon = $form.Icon }
    $window.Font = $form.Font
    $window.BackColor = $theme.Canvas
    $window.ForeColor = $theme.Text
    $window.Size = [Drawing.Size]::new(930, 470)
    $window.MinimumSize = [Drawing.Size]::new(650, 330)
    $window.StartPosition = 'CenterParent'
    $window
}

function Confirm-FileCleanup($Selection, [long]$Bytes) {
    $window = New-DetailWindow 'Проверка перед удалением'
    $window.Padding = [Windows.Forms.Padding]::new(14)
    $heading = New-UiLabel "Удалить $($Selection.Count) выбранных файлов?" $fonts.Card $theme.Text 34
    $warning = New-UiLabel "$(Format-Size $Bytes) по размеру файлов. Удаление без корзины. Если сомневаетесь, нажмите «Оставить файлы»." $fonts.Body $theme.Danger 51
    $list = [Windows.Forms.ListView]::new()
    $list.Dock = 'Fill'
    $list.View = 'Details'
    $list.FullRowSelect = $true
    $list.ShowItemToolTips = $true
    [void]$list.Columns.Add('Размер', 100)
    [void]$list.Columns.Add('Файл', 160)
    [void]$list.Columns.Add('Полный путь', 610)
    $list.BeginUpdate()
    try {
        foreach ($item in $Selection) {
            Add-Row $list @((Format-Size $item.Bytes), [IO.Path]::GetFileName($item.Path), $item.Path) $null
        }
    } finally { $list.EndUpdate() }
    $buttons = [Windows.Forms.FlowLayoutPanel]::new()
    $buttons.Dock = 'Bottom'
    $buttons.Height = 53
    $buttons.Padding = [Windows.Forms.Padding]::new(0, 9, 0, 0)
    $buttons.FlowDirection = 'RightToLeft'
    $leave = New-StyledButton 'Оставить файлы' {} 'Primary'
    $leave.DialogResult = 'Cancel'
    $remove = New-StyledButton 'Удалить без корзины' {} 'Danger'
    $remove.DialogResult = 'Yes'
    $buttons.Controls.AddRange(@($leave, $remove))
    $window.Controls.AddRange(@($list, $buttons, $warning, $heading))
    $window.AcceptButton = $leave
    $window.CancelButton = $leave
    $window.ActiveControl = $leave
    try { return $window.ShowDialog($form) -eq 'Yes' } finally { $window.Dispose() }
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
            Start-Process explorer.exe -ArgumentList $argument
        } catch { [void][Windows.Forms.MessageBox]::Show($window, $_.Exception.Message, 'Не удалось открыть папку') }
    }
    $openFolder.Dock = 'Bottom'
    $openFolder.Enabled = $false
    $tree.Add_AfterSelect({ $openFolder.Enabled = [bool]$tree.SelectedNode.Tag })
    $window.Controls.AddRange(@($tree, $openFolder, $hint))
    try { [void]$window.ShowDialog($form) } finally { $window.Dispose() }
}
