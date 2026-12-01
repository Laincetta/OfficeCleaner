function New-HomeCard($Number, $Title, $Description, $ButtonText, $Action, $Kind = 'Secondary') {
    $card = [Windows.Forms.Panel]::new()
    $card.Dock = 'Fill'
    $card.Margin = [Windows.Forms.Padding]::new(0, 0, 10, 10)
    $card.Padding = [Windows.Forms.Padding]::new(13, 11, 10, 8)
    $card.BackColor = $theme.Surface
    $card.BorderStyle = 'FixedSingle'
    $badge = New-UiLabel $Number $fonts.Small $theme.Accent 22
    $cardTitle = New-UiLabel $Title $fonts.Card $theme.Text 33
    $cardText = New-UiLabel $Description $fonts.Body $theme.Muted
    $cardText.Dock = 'Fill'
    $actionButton = New-StyledButton $ButtonText $Action $Kind
    $actionButton.Dock = 'Bottom'
    $card.Controls.AddRange(@($cardText, $actionButton, $cardTitle, $badge))
    $card
}

function Initialize-HomeView {
    $page = New-PagePanel 'Главная'
    $page.AutoScroll = $true
    $dashboard = [pscustomobject]@{ Page = $page; Ready = 'Готово к работе. Проверка не меняет файлы.' }
    $hero = [Windows.Forms.Panel]::new()
    $hero.Dock = 'Top'
    $hero.Height = 120
    $hero.Padding = [Windows.Forms.Padding]::new(16, 12, 14, 8)
    $hero.BackColor = $theme.Hero
    $heroTitle = New-UiLabel 'Что нужно сделать?' $fonts.Heading $theme.NavText 43
    $heroText = New-UiLabel 'Найдите, что занимает место или тормозит работу. Без автоматического удаления и без закрытия программ.' $fonts.Body $theme.NavText 54
    $hero.Controls.AddRange(@($heroText, $heroTitle))

    $section = New-UiLabel 'ВЫБЕРИТЕ ДЕЙСТВИЕ' $fonts.Small $theme.Muted 33
    $section.Padding = [Windows.Forms.Padding]::new(0, 11, 0, 0)
    $cards = [Windows.Forms.TableLayoutPanel]::new()
    $cards.Dock = 'Top'
    $cards.ColumnCount = 3
    $cards.RowCount = 1
    $cards.Height = 218
    for ($index = 0; $index -lt 3; $index++) { [void]$cards.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', [single](100.0 / 3))) }
    $scanCard = New-HomeCard '01  •  БЕЗ УДАЛЕНИЯ' 'Проверить мусор' 'Найдём старый кэш и временные файлы. Сначала только покажем список.' 'Начать проверку' {
        Show-Page $cleanup
        Start-CleanupScan
    } 'Primary'
    $diskCard = New-HomeCard '02  •  ТОЛЬКО ПРОСМОТР' 'Посмотреть диск' 'Увидьте крупные папки на карте и разберитесь, куда ушло место.' 'Открыть карту' { Show-Page $map }
    $speedCard = New-HomeCard '03  •  ЗАМЕР 1 МИНУТА' 'Что тормозит?' 'Посмотрите, какие программы нагружают компьютер. Ничего не закроется.' 'Открыть замер' { Show-Page $diagnostics }
    $cards.Controls.Add($scanCard, 0, 0)
    $cards.Controls.Add($diskCard, 1, 0)
    $cards.Controls.Add($speedCard, 2, 0)
    $note = New-UiLabel 'Удаление всегда отдельно: сначала список → затем выбор → потом подтверждение.' $fonts.Strong $theme.Muted 48
    $note.Padding = [Windows.Forms.Padding]::new(0, 7, 0, 0)
    $page.Controls.AddRange(@($note, $cards, $section, $hero))
    $dashboard
}
