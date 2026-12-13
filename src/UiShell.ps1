function Get-UiColor($Hex) { [Drawing.ColorTranslator]::FromHtml($Hex) }

$theme = @{
    Canvas = Get-UiColor '#f4f7f8'; Surface = [Drawing.Color]::White; Line = Get-UiColor '#b9cbce'
    Text = Get-UiColor '#122d3b'; Muted = Get-UiColor '#395365'; Tint = Get-UiColor '#e1f1ef'
    Accent = Get-UiColor '#006263'; Danger = Get-UiColor '#a1263d'
    Nav = Get-UiColor '#102b3c'; NavText = Get-UiColor '#f4fcff'; NavMuted = Get-UiColor '#bfd8e2'
    NavActive = Get-UiColor '#126263'; Hero = Get-UiColor '#154355'
    OnAccent = [Drawing.Color]::White
}
$highContrast = [Windows.Forms.SystemInformation]::HighContrast
if ($highContrast) {
    foreach ($key in 'Canvas','Surface','Tint','Nav','Hero') { $theme[$key] = [Drawing.SystemColors]::Window }
    foreach ($key in 'Text','Muted','Line','NavText','NavMuted') { $theme[$key] = [Drawing.SystemColors]::WindowText }
    foreach ($key in 'Accent','Danger','NavActive') { $theme[$key] = [Drawing.SystemColors]::Highlight }
    $theme.OnAccent = [Drawing.SystemColors]::HighlightText
}

$fonts = @{
    Body = [Drawing.Font]::new('Segoe UI', [single]10.5)
    Small = [Drawing.Font]::new('Segoe UI', [single]9.5)
    Strong = [Drawing.Font]::new('Segoe UI', [single]10, [Drawing.FontStyle]::Bold)
    Card = [Drawing.Font]::new('Segoe UI', [single]14, [Drawing.FontStyle]::Bold)
    Heading = [Drawing.Font]::new('Segoe UI', [single]22, [Drawing.FontStyle]::Bold)
}

function New-UiLabel($Text, $Font, $Color, [int]$Height = 0) {
    $label = [Windows.Forms.Label]::new()
    $label.Text = $Text
    $label.Font = $Font
    $label.ForeColor = $Color
    $label.Dock = 'Top'
    if ($Height) { $label.Height = $Height }
    $label.UseMnemonic = $false
    $label
}

# Use the actual font metrics. Display scaling and Windows text size can differ.
function Get-UiTextSize($Label, [int]$Width = 0) {
    $flags = [Windows.Forms.TextFormatFlags]::NoPrefix
    if ($Width -gt 0) {
        $flags = $flags -bor [Windows.Forms.TextFormatFlags]::WordBreak
    } else {
        $flags = $flags -bor [Windows.Forms.TextFormatFlags]::SingleLine
        $Width = 32767
    }
    return [Windows.Forms.TextRenderer]::MeasureText($Label.Text, $Label.Font, [Drawing.Size]::new($Width, 32767), $flags)
}

function New-StyledButton($Text, $Action, $Kind = 'Secondary') {
    $button = [Windows.Forms.Button]::new()
    $button.Text = $Text
    $button.Font = $fonts.Strong
    $button.AutoSize = $true
    $button.MinimumSize = [Drawing.Size]::new(0, 36)
    $button.Margin = [Windows.Forms.Padding]::new(0, 0, 8, 8)
    $button.Padding = [Windows.Forms.Padding]::new(8, 2, 8, 2)
    if (-not $highContrast) {
        $button.FlatStyle = 'Flat'
        $button.FlatAppearance.BorderColor = $theme.Line
        $button.BackColor = $theme.Surface
        $button.ForeColor = $theme.Text
        if ($Kind -in 'Primary', 'Danger') {
            $button.FlatAppearance.BorderSize = 0
            $button.BackColor = if ($Kind -eq 'Primary') { $theme.Accent } else { $theme.Danger }
            $button.ForeColor = $theme.OnAccent
        } elseif ($Kind -eq 'Navigation') {
            $button.FlatAppearance.BorderSize = 0
            $button.FlatAppearance.MouseOverBackColor = $theme.NavActive
            $button.BackColor = $theme.Nav
            $button.ForeColor = $theme.NavText
        }
    }
    $button.Add_Click($Action)
    $button
}

$form = [Windows.Forms.Form]::new()
$form.Text = 'Аудит-Консалтинг  ·  OfficeCleaner 1.1.2  ·  FMT'
$form.KeyPreview = $true
$screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.ClientSize = [Drawing.Size]::new([Math]::Min(1200, $screen.Width - 32), [Math]::Min(740, $screen.Height - 60))
$form.MinimumSize = [Drawing.Size]::new([Math]::Min(900, $form.Width), [Math]::Min(620, $form.Height))
$form.StartPosition = 'CenterScreen'
$form.Font = $fonts.Body
$form.ForeColor = $theme.Text
$form.BackColor = $theme.Canvas

$sidebar = [Windows.Forms.Panel]::new()
$sidebar.Dock = 'Left'
$sidebar.Width = 220
$sidebar.BackColor = $theme.Nav
$brand = [Windows.Forms.Panel]::new()
$brand.Dock = 'Top'
$brand.Height = 91
$brand.Padding = [Windows.Forms.Padding]::new(16, 16, 12, 0)
$brandTitle = New-UiLabel 'Аудит-Консалтинг' $fonts.Card $theme.NavText 31
$brandCaption = New-UiLabel 'OfficeCleaner    /    FMT' $fonts.Strong $theme.NavMuted 25
$sidebar.Width = [Math]::Max($sidebar.Width, (Get-UiTextSize $brandTitle).Width + $brand.Padding.Horizontal + 4)
$brandTitle.Height = [Math]::Max(31, $fonts.Card.Height + 4)
$brandCaption.Height = [Math]::Max(25, $fonts.Strong.Height + 3)
$brand.Height = [Math]::Max(91, $brandTitle.Height + $brandCaption.Height + $brand.Padding.Vertical + 8)
$brand.Controls.AddRange(@($brandCaption, $brandTitle))

$nav = [Windows.Forms.FlowLayoutPanel]::new()
$nav.Dock = 'Fill'
$nav.FlowDirection = 'TopDown'
$nav.WrapContents = $false
$nav.AutoScroll = $true
$nav.AccessibleName = 'Разделы программы'
$nav.Padding = [Windows.Forms.Padding]::new(10, 0, 10, 0)
$sidebar.Controls.AddRange(@($nav, $brand))

$workspace = [Windows.Forms.Panel]::new()
$workspace.Dock = 'Fill'
$footer = [Windows.Forms.Panel]::new()
$footer.Dock = 'Bottom'
$footer.Height = 72
$footer.Padding = [Windows.Forms.Padding]::new(20, 3, 14, 4)
$footer.BackColor = $theme.Tint
$cancelMeasure = New-StyledButton 'Отменить замер' { Cancel-Measurement }
$cancelMeasure.Dock = 'Right'
$cancelMeasure.AutoSize = $false
$cancelMeasure.Width = 158
$cancelMeasure.Width = [Math]::Max($cancelMeasure.Width, $cancelMeasure.PreferredSize.Width)
$cancelMeasure.Visible = $false
$progress = [Windows.Forms.ProgressBar]::new()
$progress.Dock = 'Top'
$progress.Height = 5
$progress.MarqueeAnimationSpeed = 30
$progress.Visible = $false
$status = New-UiLabel '' $fonts.Small $theme.Text
$status.AccessibleName = 'Результат действия'
$status.AccessibleRole = 'StatusBar'
$status.AutoEllipsis = $true
$status.Dock = 'Fill'
$status.Padding = [Windows.Forms.Padding]::new(0, 4, 12, 0)
$footer.Controls.AddRange(@($status, $cancelMeasure, $progress))
$form.Controls.AddRange(@($workspace, $footer, $sidebar))
$ui = @{ Current = $null; Nav = @{}; Messages = @{}; Shortcuts = @{} }

function Invoke-PageShortcut([Windows.Forms.KeyEventArgs]$Key) {
    if ($Key.Modifiers -ne [Windows.Forms.Keys]::Control -or !$nav.Enabled -or !$workspace.Enabled) { return }
    $number = $Key.KeyValue - [int][Windows.Forms.Keys]::D0
    if (!$ui.Shortcuts.ContainsKey($number)) { return }
    $Key.SuppressKeyPress = $true
    Show-Page $ui.Shortcuts[$number]
}
$form.Add_KeyDown({ param($sender, $keyArgs) Invoke-PageShortcut $keyArgs })

function Get-NavLabel($Name) {
    if ($Name -eq 'Почему тормозит?') { return 'Диагностика' }
    return $Name
}

function Show-Page($View) {
    if ($ui.Current -eq $View) { return }
    if ($ui.Current) {
        $ui.Messages[$ui.Current.Page.Name] = $status.Text
        $ui.Current.Page.Hide()
    }
    $ui.Current = $View
    $View.Page.Show()
    $View.Page.BringToFront()
    if ($ui.Nav.ContainsKey($View.Page.Name)) {
        foreach ($entry in $ui.Nav.GetEnumerator()) {
            $active = $entry.Key -eq $View.Page.Name
            $caption = Get-NavLabel $entry.Key
            $entry.Value.Text = if ($active) { '›  ' + $caption } else { '    ' + $caption }
            $entry.Value.AccessibleName = if ($active) { $entry.Key + ', текущий раздел' } else { $entry.Key }
            if (-not $highContrast) { $entry.Value.BackColor = if ($active) { $theme.NavActive } else { $theme.Nav } }
        }
    }
    $status.Text = if ($ui.Messages.ContainsKey($View.Page.Name)) { $ui.Messages[$View.Page.Name] } else { $View.Ready }
}

function Add-Navigation($View) {
    $button = New-StyledButton (Get-NavLabel $View.Page.Name) { param($sender, $eventArgs) Show-Page $sender.Tag } 'Navigation'
    $button.Tag = $View
    $button.AutoSize = $false
    $available = $sidebar.Width - $nav.Padding.Horizontal - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 3
    $button.Size = [Drawing.Size]::new($available, [Math]::Max(36, $fonts.Strong.Height + 12))
    $button.MinimumSize = [Drawing.Size]::Empty
    $button.Margin = [Windows.Forms.Padding]::new(0, 0, 0, 3)
    $button.TextAlign = 'MiddleLeft'
    $number = $ui.Nav.Count + 1
    if ($number -le 9) {
        $ui.Shortcuts[$number] = $View
        $button.AccessibleDescription = "Открыть раздел клавишами Ctrl+$number"
    }
    $nav.Controls.Add($button)
    $ui.Nav[$View.Page.Name] = $button
}

function Add-NavCaption($Text) {
    $caption = New-UiLabel $Text $fonts.Small $theme.NavMuted 25
    $caption.Width = $sidebar.Width - $nav.Padding.Horizontal - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 3
    $caption.Height = [Math]::Max(25, $fonts.Small.Height + 9)
    $caption.Padding = [Windows.Forms.Padding]::new(9, 6, 0, 0)
    $caption.Margin = [Windows.Forms.Padding]::new(0, 4, 0, 2)
    $nav.Controls.Add($caption)
}

function New-PagePanel($Name) {
    $page = [Windows.Forms.Panel]::new()
    $page.Name = $Name
    $page.AccessibleName = $Name
    $page.Dock = 'Fill'
    $page.Padding = [Windows.Forms.Padding]::new(22, 16, 18, 12)
    $page.Visible = $false
    $workspace.Controls.Add($page)
    $page
}

function New-View($Name, $Hint, $Columns, [switch]$Checkable) {
    $page = New-PagePanel $Name
    $heading = New-UiLabel $Name $fonts.Heading $theme.Text 45
    $heading.Height = [Math]::Max($heading.Height, $fonts.Heading.Height + 6)
    $hintLabel = New-UiLabel $Hint $fonts.Body $theme.Muted 62
    $hintLabel.Padding = [Windows.Forms.Padding]::new(0, 4, 0, 0)
    $hintLabel.AutoEllipsis = $true
    $toolbar = [Windows.Forms.FlowLayoutPanel]::new()
    $toolbar.Dock = 'Top'
    $toolbar.AutoSize = $true
    $toolbar.AutoSizeMode = 'GrowAndShrink'
    $list = [Windows.Forms.ListView]::new()
    $list.AccessibleName = "Результаты раздела $Name"
    $toolbar.TabIndex = 0
    $list.TabIndex = 1
    $list.Dock = 'Fill'
    $list.View = 'Details'
    $list.FullRowSelect = $true
    $list.HideSelection = $false
    $list.ShowItemToolTips = $true
    $list.CheckBoxes = [bool]$Checkable
    $list.BackColor = $theme.Surface
    $list.ForeColor = $theme.Text
    foreach ($column in $Columns) { [void]$list.Columns.Add($column[0], $column[1]) }
    $page.Controls.AddRange(@($list, $toolbar, $hintLabel, $heading))
    [pscustomobject]@{ Page = $page; Bar = $toolbar; List = $list; Hint = $hintLabel; Ready = 'Выберите действие выше, чтобы начать.' }
}

function New-Action($View, $Text, $Action, $Kind = 'Secondary') {
    $button = New-StyledButton $Text $Action $Kind
    $View.Bar.Controls.Add($button)
    $button
}

function Add-Row($List, $Values, $Tag) {
    $row = [Windows.Forms.ListViewItem]::new([string]$Values[0])
    for ($index = 1; $index -lt $Values.Count; $index++) { [void]$row.SubItems.Add([string]$Values[$index]) }
    $row.Tag = $Tag
    $row.ToolTipText = $Values -join [Environment]::NewLine
    if ($List.Items.Count % 2) { $row.BackColor = $theme.Canvas }
    [void]$List.Items.Add($row)
}

function Set-UiBusy([bool]$Busy, [int]$Duration = 0) {
    $nav.Enabled = -not $Busy
    $workspace.Enabled = -not $Busy
    $progress.Value = 0
    $progress.Style = if ($Duration -gt 0) { 'Continuous' } else { 'Marquee' }
    $progress.Maximum = [Math]::Max($Duration, 1)
    $progress.Visible = $Busy
}

