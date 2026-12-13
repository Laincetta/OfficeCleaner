# OfficeCleaner

**Аудит-Консалтинг · FMT**  /  Windows x64  /  1.1.2 RC  /  MIT

OfficeCleaner показывает, какие папки занимают место, что изменилось с прошлой проверки и какие приложения нагружают компьютер. Программа работает локально. При открытии ничего не удаляется.

**Статус выпуска**
Исходный код доступен для проверки. Подписанного выпуска 1.1.2 пока нет. Если Windows запрещает запуск, оставьте защиту включённой. Не распространяйте тестовый EXE среди сотрудников.

## Что можно проверить

| Задача | Как это работает |
| --- | --- |
| Освободить место | Список старого кэша и временных файлов открывается без отметок. Перед подтверждением видны полные пути и действующие исключения. Удаление выполняется без корзины. |
| Найти большие папки | Карта показывает размеры. При неполном сканировании видна причина пропуска. Поиск одинаковых файлов ничего не удаляет. |
| Найти причину роста | Снимки одной папки сравниваются локально. Прерванное сканирование не заменяет прошлый полный результат. |
| Проверить нагрузку | Минутный замер показывает нагрузку на процессор и память. Приложения не закрываются. |

В версии 1.1.2 карточки перестраиваются на узком экране. Ctrl+1–9 переключает разделы, Ctrl+L выделяет путь в предварительном просмотре. При смене профиля защиты понадобится повторная проверка файлов.

## Сборка для разработчиков

Windows x64, Windows PowerShell 5.1, .NET Framework 4.8 и PowerShell 7.2+ x64 в режиме STA. В чистой копии репозитория запустите в разрешённой оболочке одну команду.

~~~powershell
.\Build.ps1
~~~

Сценарий проверяет правила исключений, историю и интерфейс, собирает candidate/OfficeCleaner.exe и сверяет встроенные ресурсы. Повторная сборка не перезаписывает существующий файл. Хеш относится только к своей сборке. [GitHub Actions](https://github.com/Laincetta/OfficeCleaner/actions) проверяет сборки на Windows Server. Отдельно нужны испытания на клиентских Windows 10 и 11. [Порядок подписания и проверки](RELEASE.md).

## Code signing policy

[Project maintainer](https://github.com/Laincetta) is responsible for commits, review and release approval. External changes require review before inclusion. Only builds from reviewed project sources are eligible for signing. Signing keys do not belong in this repository. No signing provider is active for this candidate. We are preparing for [SignPath Foundation](https://signpath.org/) review. This does not imply approval or endorsement.

## Privacy policy

OfficeCleaner has no telemetry and does not send files, paths or measurement results to the project. Local history is stored under %LOCALAPPDATA%\OfficeCleaner.Growth and exclusions under %LOCALAPPDATA%\OfficeCleaner. The optional IT verification tools can contact Microsoft, NuGet, a timestamp provider or a certificate authority for the requested checks. They are separate from the desktop application.

## Удаление программы

Закройте окно и удалите переносимый файл. История и список исключений остаются в профиле пользователя. При необходимости сохраните их копию перед удалением настроек. Установщик, служба и автозагрузка не используются.

[Лицензия MIT](LICENSE) · [История выпусков](https://github.com/Laincetta/OfficeCleaner/releases)
