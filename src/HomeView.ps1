function New-HomeCard($Number, $Title, $Description, $ButtonText, $Action, $Kind = 'Secondary') {
    $card = [Windows.Forms.Panel]::new()
    $card.Margin = [Windows.Forms.Padding]::new(0, 0, 10, 10)
    $card.Padding = [Windows.Forms.Padding]::new(13, 11, 10, 8)
    $card.BackColor = $theme.Surface
    $card.BorderStyle = 'FixedSingle'
    $card.AccessibleName = $Title
    $badge = New-UiLabel $Number $fonts.Strong $theme.Accent 24
    $cardTitle = New-UiLabel $Title $fonts.Card $theme.Text 33
    $cardText = New-UiLabel $Description $fonts.Body $theme.Muted
    $cardText.Dock = 'Fill'
    $actionButton = New-StyledButton $ButtonText $Action $Kind
    $actionButton.AccessibleDescription = $Description
    $actionButton.Dock = 'Bottom'
    $card.Controls.AddRange(@($cardText, $actionButton, $cardTitle, $badge))
    $card.Tag = [pscustomobject]@{ Body = $cardText; Button = $actionButton; Title = $cardTitle; Badge = $badge }
    $card
}

function Resize-HomeCards($Panel) {
    $width = $Panel.ClientSize.Width
    if ($width -le 40 -or $Panel.Tag -eq $width) { return }
    # A height change itself raises ClientSizeChanged. Reflow only when the width changes.
    $Panel.Tag = $width
    $minimum = 266
    foreach ($card in $Panel.Controls) {
        $parts = $card.Tag
        $inner = [Math]::Max((Get-UiTextSize $parts.Title).Width, (Get-UiTextSize $parts.Badge).Width)
        $inner = [Math]::Max($inner, (Get-UiTextSize $parts.Button).Width + $parts.Button.Padding.Horizontal + 12)
        $minimum = [Math]::Max($minimum, $inner + $card.Padding.Horizontal + 15)
    }
    $count = [Math]::Max(1, $Panel.Controls.Count)
    $stack = $width -lt ($minimum * $count)
    $height = if ($stack) { 164 } else { 218 }
    $cardWidth = if ($stack) { $width } else { [int][Math]::Floor(($width - (10 * ($count - 1))) / $count) }
    $Panel.SuspendLayout()
    try {
        $Panel.FlowDirection = if ($stack) { 'TopDown' } else { 'LeftToRight' }
        foreach ($card in $Panel.Controls) {
            $parts = $card.Tag
            $available = [Math]::Max(1, $cardWidth - $card.Padding.Horizontal - 4)
            $parts.Badge.Height = [Math]::Max(24, (Get-UiTextSize $parts.Badge $available).Height + 4)
            $parts.Title.Height = [Math]::Max(33, (Get-UiTextSize $parts.Title $available).Height + 7)
            $bodyHeight = (Get-UiTextSize $parts.Body $available).Height
            $buttonHeight = [Math]::Max($parts.Button.PreferredSize.Height, $parts.Button.MinimumSize.Height)
            $height = [Math]::Max($height, $card.Padding.Vertical + $parts.Title.Height + $parts.Badge.Height + $bodyHeight + $buttonHeight + 18)
            $right = if ($stack -or $card -eq $Panel.Controls[$count - 1]) { 0 } else { 10 }
            $card.Margin = [Windows.Forms.Padding]::new(0, 0, $right, 10)
        }
        $Panel.Height = ($height + 10) * $(if ($stack) { $count } else { 1 })
        foreach ($card in $Panel.Controls) { $card.Size = [Drawing.Size]::new($cardWidth, $height) }
    } finally { $Panel.ResumeLayout() }
}

function Initialize-HomeView {
    $page = New-PagePanel 'Главная'
    $page.AutoScroll = $true
    $dashboard = [pscustomobject]@{ Page = $page; Ready = 'Ctrl+1 возвращает на главную. Для остальных разделов нажмите Ctrl и цифру от 2 до 9.' }
    $hero = [Windows.Forms.Panel]::new()
    $hero.Dock = 'Top'
    $hero.Height = 120
    $hero.Padding = [Windows.Forms.Padding]::new(16, 12, 14, 8)
    $hero.BackColor = $theme.Hero
    $heroTitle = New-UiLabel 'Проверка компьютера' $fonts.Heading $theme.NavText 43
    $heroText = New-UiLabel 'Проверьте свободное место и нагрузку на компьютер. Файлы останутся на месте, приложения продолжат работать.' $fonts.Body $theme.NavText 54
    $hero.Controls.AddRange(@($heroText, $heroTitle))
    $hero.Tag = [pscustomobject]@{ Heading = $heroTitle; Body = $heroText; Width = 0 }
    $hero.Add_ClientSizeChanged({
        param($sender, $eventArgs)
        $width = $sender.ClientSize.Width - $sender.Padding.Horizontal
        $parts = $sender.Tag
        if ($width -lt 80 -or $width -eq $parts.Width) { return }
        $parts.Width = $width
        $parts.Heading.Height = [Math]::Max(43, (Get-UiTextSize $parts.Heading $width).Height + 6)
        $parts.Body.Height = (Get-UiTextSize $parts.Body $width).Height + 6
        $sender.Height = [Math]::Max(104, $sender.Padding.Vertical + $parts.Heading.Height + $parts.Body.Height)
    })

    $section = New-UiLabel 'ВЫБЕРИТЕ ДЕЙСТВИЕ' $fonts.Small $theme.Muted 33
    $section.Padding = [Windows.Forms.Padding]::new(0, 11, 0, 0)
    $section.Height = [Math]::Max(33, $fonts.Small.Height + 15)
    $cards = [Windows.Forms.FlowLayoutPanel]::new()
    $cards.Dock = 'Top'
    $cards.WrapContents = $false
    $scanCard = New-HomeCard '01    /    ПРОСМОТР' 'Временные файлы' 'Посмотрите кэш и временные файлы старше 7 дней. Все отметки изначально сняты.' 'Начать проверку' {
        Show-Page $cleanup
        Start-CleanupScan
    } 'Primary'
    $diskCard = New-HomeCard '02    /    ПРОСМОТР' 'Место на диске' 'Выберите диск или папку. Чем крупнее плитка на карте, тем больше места занимает папка.' 'Открыть карту' { Show-Page $map }
    $speedCard = New-HomeCard '03    /    ЗАМЕР 60 СЕКУНД' 'Нагрузка на ПК' 'Узнайте, какие программы используют процессор и память во время работы.' 'Открыть замер' { Show-Page $diagnostics }
    $cards.Controls.AddRange(@($scanCard, $diskCard, $speedCard))
    $cards.Add_ClientSizeChanged({ param($sender, $eventArgs) Resize-HomeCards $sender })
    Resize-HomeCards $cards
    $note = New-UiLabel 'Перед очисткой откройте "Предпросмотр". Проверьте путь к каждому файлу. Удалённые файлы в корзину не попадут.' $fonts.Strong $theme.Muted 48
    $note.Padding = [Windows.Forms.Padding]::new(0, 7, 0, 0)
    $note.Add_SizeChanged({
        param($sender, $eventArgs)
        if ($sender.Width -gt 80) {
            $sender.Height = [Math]::Max(48, (Get-UiTextSize $sender $sender.Width).Height + 12)
        }
    })
    $page.Controls.AddRange(@($note, $cards, $section, $hero))
    $dashboard
}
