# Executed in the host's STA runspace before the form is displayed.
# Only in-memory UI and bundled data are inspected. No button is clicked.
if (-not $portable -or -not [OfficeCleanerHost]::IsSelfTest) { throw 'Self-test requires the portable host.' }
if ($PSVersionTable.PSVersion -lt [version]'5.1' -or
    [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'Unsupported runspace.' }
if (-not ('OfficeCleanerFile' -as [type]) -or
    [string]::IsNullOrWhiteSpace((Read-OfficeAsset 'ProtectedFolders.txt')) -or
    (Read-OfficeAsset 'LICENSE') -notmatch 'MIT License') { throw 'Missing packaged components.' }

# The background program is parsed, never invoked.
$parseErrors = $null
$tokens = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($core, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -or [string]::IsNullOrWhiteSpace($core)) { throw 'Invalid worker source.' }
if ($form.Visible -or $form.IsDisposed -or $null -eq $form.Icon -or
    $form.Text -notlike '*Аудит-Консалтинг*FMT*' -or $ui.Current -ne $dashboard) { throw 'Unexpected dashboard.' }
foreach ($testPage in @($dashboard, $cleanup, $map, $diagnostics, $growth, $deep, $memory, $startup, $report)) {
    if ($null -eq $testPage.Page -or $ui.Nav[$testPage.Page.Name].Tag -ne $testPage) { throw 'Missing navigation target.' }
}
if ($script:worker -or $timer.Enabled -or $cleanup.List.Items.Count -or $cleanupState.Checked -or
    $planButton.Enabled -or $deleteButton.Enabled -or $clearSelection.Enabled) { throw 'Unsafe initial state.' }

$sampleRows = @(
    [pscustomobject]@{ Path='C:\Пример\Временная папка\Фото.tmp'; Category='Требует решения'; Bytes=17; InPlan=$false },
    [pscustomobject]@{ Path='C:\Пример\Кэш.cache'; Category='Можно очистить'; Bytes=29; InPlan=$true }
)
foreach ($sample in $sampleRows) {
    Add-Row $cleanup.List @($sample.Category, $sample.Bytes, $sample.Path, '', $sample.Path) $sample
}
if ($cleanup.List.CheckedItems.Count -or $deleteButton.Enabled) { throw 'Unexpected file selection.' }
if ($ui.Shortcuts.Count -ne 9 -or $ui.Nav.Count -ne 9) { throw 'Incorrect navigation count.' }
for ($number = 1; $number -le 9; $number++) {
    $expected = $ui.Shortcuts[$number]
    if (!$expected -or $ui.Nav[$expected.Page.Name].Tag -ne $expected) { throw 'Shortcut has no corresponding view.' }
}
$missingProfile = New-CleanupPreview $sampleRows 46 ''
try {
    $missingProfile.Confirm.Checked = $true
    if ($missingProfile.Remove.Enabled) { throw 'Confirmation accepted without a verified profile.' }
} finally { $missingProfile.Window.Dispose() }
$sampleProfile = 'Тестовый профиль защиты · C:\Пример\Документы'
$previewTest = New-CleanupPreview $sampleRows 46 $sampleProfile
try {
    $profileFound = $false
    foreach ($control in $previewTest.Window.Controls) {
        if ($control -is [Windows.Forms.TextBox] -and $control.ReadOnly -and $control.Text -ceq $sampleProfile) {
            $profileFound = $true
        }
    }
    if (-not $profileFound) { throw 'Protection profile missing from preview.' }
    if ($previewTest.Window.Visible -or $previewTest.List.Items.Count -ne 2 -or
        $previewTest.Path.Text -cne $sampleRows[0].Path -or -not $previewTest.Path.ReadOnly -or
        $previewTest.List.Items[1].SubItems[3].Text -cne $sampleRows[1].Path) { throw 'Invalid preview.' }
    if ($previewTest.Confirm.Checked -or $previewTest.Remove.Enabled -or
        $previewTest.Window.AcceptButton -ne $previewTest.Leave -or
        $previewTest.Window.CancelButton -ne $previewTest.Leave -or
        $previewTest.Window.ActiveControl -ne $previewTest.Leave) { throw 'Unsafe preview defaults.' }
    $previewTest.Confirm.Checked = $true
    if (-not $previewTest.Remove.Enabled) { throw 'Confirmation did not enable the action.' }
    $previewTest.Confirm.Checked = $false
    if ($previewTest.Remove.Enabled) { throw 'Revoking confirmation did not disable the action.' }
} finally {
    $previewTest.Window.Dispose()
}
if ($script:worker -or $timer.Enabled -or $form.Visible) { throw 'Unexpected activity during self-test.' }
'OfficeCleaner.SelfTest.Passed'
