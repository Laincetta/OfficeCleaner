#requires -Version 5.1
# Source-only layout test. The separate --self-test validates the packaged host.
$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Run this test in an STA session.' }
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$portable = $false
function Format-Size([long]$Bytes) { "$Bytes байт" }
. (Join-Path $PSScriptRoot 'UiShell.ps1')
. (Join-Path $PSScriptRoot 'HomeView.ps1')
. (Join-Path $PSScriptRoot 'DetailsViews.ps1')
try {
    $dashboard = Initialize-HomeView
    Show-Page $dashboard
    if ($form.Text -notlike '*Аудит-Консалтинг*1.1.2*FMT*' -or $ui.Current -ne $dashboard) { throw 'Unexpected dashboard' }
    $cleanup = New-View 'Тест' '' @(@('Категория',147),@('Размер',92),@('Путь',460)) -Checkable
    Add-Navigation $dashboard
    Add-Navigation $cleanup
    $toCleanup = [Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Control -bor [Windows.Forms.Keys]::D2)
    $toHome = [Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Control -bor [Windows.Forms.Keys]::D1)
    Invoke-PageShortcut ([Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::D2))
    if ($ui.Current -ne $dashboard) { throw 'Unmodified number changed the page' }
    $workspace.Enabled = $false
    Invoke-PageShortcut $toCleanup
    if ($toCleanup.SuppressKeyPress -or $ui.Current -ne $dashboard) { throw 'Shortcut allowed while busy' }
    $workspace.Enabled = $true
    Invoke-PageShortcut $toCleanup
    if (!$form.KeyPreview -or !$toCleanup.SuppressKeyPress -or $ui.Current -ne $cleanup) { throw 'Ctrl+2 navigation failed' }
    Invoke-PageShortcut $toHome
    if ($ui.Current -ne $dashboard -or $ui.Nav['Главная'].AccessibleName -notlike '*текущий*') { throw 'Ctrl+1 navigation failed' }
    $demo = @(
        [pscustomobject]@{ Path='C:\Пример\Временная папка\Фото.tmp'; Category='Требует решения'; Bytes=17; InPlan=$false },
        [pscustomobject]@{ Path='C:\Пример\кэш.cache'; Category='Можно очистить'; Bytes=29; InPlan=$true }
    )
    foreach ($file in $demo) { Add-Row $cleanup.List @($file.Category, $file.Bytes, $file.Path) $file }
    if ($cleanup.List.CheckedItems.Count -ne 0) { throw 'Unexpected initial selection' }
    $preview = New-CleanupPreview $demo 46 'Тестовый профиль защиты'
    try {
        if ($preview.Window.Visible -or $preview.List.Items.Count -ne 2 -or -not $preview.Path.ReadOnly -or $preview.Path.Text -cne $demo[0].Path -or $preview.List.Items[1].SubItems[3].Text -ne $demo[1].Path) { throw 'Preview missing file paths' }
        if ($preview.Confirm.Checked -or $preview.Remove.Enabled -or $preview.Window.AcceptButton -ne $preview.Leave -or $preview.Window.CancelButton -ne $preview.Leave -or $preview.Window.ActiveControl -ne $preview.Leave) { throw 'Unsafe preview' }
        if ($preview.Summary.Text -notlike '*кэша - 1.*' -or !$preview.Profile.ReadOnly -or !$preview.Window.KeyPreview -or $preview.Window.Tag -ne $preview.Path) { throw 'Missing file summary, profile or shortcut' }
        if ($preview.Leave.TabIndex -ge $preview.Remove.TabIndex -or $preview.Confirm.TabIndex -le $preview.Path.TabIndex) { throw 'Unsafe preview tab order' }
        foreach ($width in 920,660,920) {
            $preview.Window.Width = $width
            $preview.Window.PerformLayout()
            $columns = ($preview.List.Columns | Measure-Object Width -Sum).Sum
            if ($columns -gt $preview.List.ClientSize.Width -and $preview.List.Columns[3].Width -gt 145) { throw 'Unnecessary preview horizontal scroll' }
        }
        $preview.Confirm.Checked=$true
        if (!$preview.Remove.Enabled) { throw 'Confirm did not enable action' }
        $preview.Confirm.Checked=$false
        if ($preview.Remove.Enabled) { throw 'Confirm did not disable action' }
    } finally { $preview.Window.Dispose() }
    $noProfile = New-CleanupPreview @($demo[1]) 29 ' '
    try {
        $noProfile.Confirm.Checked = $true
        if ($noProfile.Confirm.Enabled -or $noProfile.Remove.Enabled) { throw 'Removal possible without confirmed profile' }
        if ($noProfile.Summary.Text -notlike '*только кэш*') { throw 'Unexpected cache-only summary' }
    } finally { $noProfile.Window.Dispose() }
    $panels = @($dashboard.Page.Controls | Where-Object { $_ -is [Windows.Forms.FlowLayoutPanel] })
    if ($panels.Count -ne 1 -or $panels[0].Controls.Count -ne 3) {throw 'Expected three cards'}
    $cards = $panels[0]
    $cards.Dock='None'
    $firstDirection = $null
    foreach ($width in 960,800,630,485,960) {
        $cards.Width=$width
        Resize-HomeCards $cards
        $cards.PerformLayout()
        if ($width -eq 960) {
            if ($null -eq $firstDirection) { $firstDirection = $cards.FlowDirection }
            elseif ($cards.FlowDirection -ne $firstDirection) { throw 'Card layout depends on previous width' }
        }
        if ($width -le 630 -and $cards.FlowDirection -ne 'TopDown') { throw 'Narrow cards should stack' }
        $combinedWidth = 0
        $combinedHeight = 0
        foreach ($card in $cards.Controls) {
            if ($card.Right -gt $width -or $card.Bottom -gt $cards.Height) {throw 'Card outside the viewport'}
            $combinedWidth += $card.Width + $card.Margin.Horizontal
            $combinedHeight += $card.Height + $card.Margin.Vertical
            $parts = $card.Tag
            $space = $card.Width - $card.Padding.Horizontal - 4
            $body = (Get-UiTextSize $parts.Body $space).Height
            if ($card.Height -lt $card.Padding.Vertical + $parts.Title.Height + $parts.Badge.Height + $parts.Button.PreferredSize.Height + $body) { throw 'Clipped card text' }
            if (!$parts.Button.AccessibleDescription) { throw 'Missing action description' }
        }
        if ($cards.FlowDirection -eq 'TopDown' -and $combinedHeight -gt $cards.Height) { throw 'Clipped vertical stack' }
        if ($cards.FlowDirection -eq 'LeftToRight' -and $combinedWidth -gt $width) { throw 'Clipped row' }
        'Layout ' + $width + ' ' + $cards.FlowDirection + ' ' + $cards.Controls[0].Size
    }
    $large = [Drawing.Font]::new('Segoe UI', [single]21, [Drawing.FontStyle]::Bold)
    try {
        $cards.Controls[0].Tag.Title.Font = $large
        $cards.Width = 910
        Resize-HomeCards $cards
        $title = $cards.Controls[0].Tag.Title
        if ($title.Height -lt (Get-UiTextSize $title 860).Height) { throw 'Enlarged heading is clipped' }
    } finally { $cards.Controls[0].Tag.Title.Font = $fonts.Card; $large.Dispose() }
    if ($form.Visible) { throw 'Layout test displayed a window' }
    'PASS: shortcuts, busy state, dashboard layout, enlarged title, paths, profile guard, safe confirmation'
} finally {
    $form.Dispose()
    foreach ($font in $fonts.Values) { $font.Dispose() }
}
