# Аудит-Консалтинг · FMT
# Windows PowerShell 5.1 / PowerShell 7. The target is opened as data only.
[CmdletBinding()]
param(
    [string] $Path,
    [string] $ExpectedSHA256,
    [string] $ReportPath,
    [string] $ExpectedSigner,
    [switch] $OnlineRevocation
)

$ErrorActionPreference = 'Stop'
$lines = [Collections.Generic.List[string]]::new()
$lines.Add('Аудит-Консалтинг · FMT')
$lines.Add('OfficeCleaner · предварительная проверка')
if ($OnlineRevocation) { $lines.Add('Проверка отзыва сертификатов - разрешены сетевые запросы Windows.') }
else { $lines.Add('Проверка отзыва сертификатов - только локальный кэш Windows.') }
$exitCode = 0

function Get-OfficeLocalPath([string] $Value, [string] $Extension) {
    # Refuse UNC, provider paths, alternate streams, network drives and junctions.
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -match '^[\\/]' -or
        ($Value -replace '^[a-zA-Z]:[\\/]', '') -match ':') { throw 'path' }
    $current = Get-Location
    if ($current.Provider.Name -ne 'FileSystem') { throw 'location' }
    $full = [IO.Path]::GetFullPath([IO.Path]::Combine($current.ProviderPath, $Value))
    if ($full -notmatch '^[a-zA-Z]:\\' -or [IO.Path]::GetExtension($full) -ine $Extension) { throw 'type' }
    $root = [IO.Path]::GetPathRoot($full)
    if ([IO.DriveInfo]::new($root).DriveType -notin 'Fixed','Removable') { throw 'drive' }
    $part = $root
    $parts = $full.Substring($root.Length).Split('\')
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($parts[$i] -match '(^((CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$))|[. ]$)') { throw 'name' }
        $part = [IO.Path]::Combine($part, $parts[$i])
        if ($i -eq $parts.Count - 1 -and $Extension -eq '.txt') { break }
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) { throw 'link' }
    }
    return $full
}

function Test-OfficeEnvironment {
    $os = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $architecture = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
    if (-not $architecture) { $architecture = $env:PROCESSOR_ARCHITECTURE }
    $client = $os.InstallationType -eq 'Client' -and [int]$os.CurrentBuildNumber -ge 10240
    $x64 = [Environment]::Is64BitOperatingSystem -and $architecture -eq 'AMD64'
    $engine = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\PowerShell\3\PowerShellEngine'
    $net = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full'
    $dll = 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
    $ps = [version]$engine.PowerShellVersion -ge [version]'5.1' -and [IO.File]::Exists([IO.Path]::Combine($env:WINDIR, $dll))
    $framework = [int]$net.Release -ge 528040
    $state = @('нет', 'да')
    $lines.Add("Windows 10/11 x64 (сборка $([int]$os.CurrentBuildNumber)) - $($state[[int]($client -and $x64)]).")
    $lines.Add("Windows PowerShell 5.1 и библиотека - $($state[[int]$ps]) · .NET Framework 4.8+ - $($state[[int]$framework]).")
    return ($client -and $x64 -and $ps -and $framework)
}

function Initialize-OfficeTrust {
    if ('FmtOfficeQa.LocalTrustV112' -as [type]) { return }
    # Compile this helper only. It never loads an assembly from the supplied path.
    # WinVerifyTrust checks embedded Authenticode, chain, timestamp and revocation.
    # By default WTD_CACHE_ONLY_URL_RETRIEVAL keeps this preflight offline.
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace FmtOfficeQa {
    public static class LocalTrustV112 {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FileInfo {
            public uint Size;
            [MarshalAs(UnmanagedType.LPWStr)] public string Path;
            public IntPtr Handle, Subject;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct TrustData {
            public uint Size;
            public IntPtr Policy, Client;
            public uint UI, Revocation, Choice;
            public IntPtr File;
            public uint Action;
            public IntPtr State, URL;
            public uint Flags, Context;
            public IntPtr Settings;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct CertificatePrefix { public uint Size; public IntPtr Cert; }
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wintrust.dll", ExactSpelling = true)]
        static extern int WinVerifyTrust(IntPtr window, ref Guid action, ref TrustData data);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wintrust.dll", ExactSpelling = true)]
        static extern IntPtr WTHelperProvDataFromStateData(IntPtr state);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wintrust.dll", ExactSpelling = true)]
        static extern IntPtr WTHelperGetProvSignerFromChain(IntPtr data, uint index, bool counter, uint counterIndex);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("wintrust.dll", ExactSpelling = true)]
        static extern IntPtr WTHelperGetProvCertFromChain(IntPtr signer, uint index);

        public static string Verify(string path, IntPtr handle, string expected, bool online) {
            Guid policy = new Guid("00AAC56B-CD44-11D0-8CC2-00C04FC295EE");
            FileInfo file = new FileInfo { Size = (uint)Marshal.SizeOf(typeof(FileInfo)), Path = path, Handle = handle };
            IntPtr mem = Marshal.AllocHGlobal((int)file.Size);
            TrustData data = new TrustData {
                Size = (uint)Marshal.SizeOf(typeof(TrustData)), UI = 2, Revocation = 1,
                Choice = 1, File = mem, Action = 1,
                // Revocation is required in both modes. Only network retrieval differs.
                Flags = (online ? 0u : 0x1000u) | 0x80u | 0x2000u
            };
            bool allocated = false;
            try {
                Marshal.StructureToPtr(file, mem, false);
                allocated = true;
                int result = WinVerifyTrust(new IntPtr(-1), ref policy, ref data);
                if (result != 0) return result.ToString("X8");
                // Read the actual signer of the verified signature, excluding countersigners.
                IntPtr provider = WTHelperProvDataFromStateData(data.State);
                if (provider == IntPtr.Zero) return "NO_SIGNER";
                IntPtr signer = WTHelperGetProvSignerFromChain(provider, 0, false, 0);
                if (signer == IntPtr.Zero) return "NO_SIGNER";
                IntPtr certPtr = WTHelperGetProvCertFromChain(signer, 0);
                if (certPtr == IntPtr.Zero) return "NO_SIGNER";
                CertificatePrefix entry = (CertificatePrefix)Marshal.PtrToStructure(certPtr, typeof(CertificatePrefix));
                if (entry.Cert == IntPtr.Zero) return "NO_SIGNER";
                using (X509Certificate2 cert = new X509Certificate2(entry.Cert)) {
                    bool codeSigning = false;
                    foreach (X509Extension ext in cert.Extensions) {
                        X509EnhancedKeyUsageExtension eku = ext as X509EnhancedKeyUsageExtension;
                        if (eku == null) continue;
                        foreach (Oid purpose in eku.EnhancedKeyUsages)
                            if (purpose.Value == "1.3.6.1.5.5.7.3.3") codeSigning = true;
                    }
                    if (!codeSigning) return "NO_EKU";
                    if (String.IsNullOrWhiteSpace(expected)) return "NO_NAME";
                    string actual = cert.GetNameInfo(X509NameType.SimpleName, false);
                    return String.Equals(actual, expected.Trim(), StringComparison.OrdinalIgnoreCase) ? "OK" : "NAME";
                }
            } finally {
                if (data.State != IntPtr.Zero) {
                    data.Action = 2;
                    WinVerifyTrust(new IntPtr(-1), ref policy, ref data);
                }
                if (allocated) Marshal.DestroyStructure(mem, typeof(FileInfo));
                Marshal.FreeHGlobal(mem);
            }
        }
    }
}
'@
}

function Get-OfficeBlockCategory([xml] $Record, [int] $EventId, [string] $VerifiedSHA256) {
    $fields = $Record.SelectNodes("//*[local-name()='Data' or local-name()='FilePath' or local-name()='FileName']")
    $matched = $false
    foreach ($field in $fields) {
        if ($field.LocalName -eq 'Data' -and $field.GetAttribute('Name') -notin 'FileName','FilePath','FileNameBuffer','File Name','Path') { continue }
        if ($field.InnerText.Trim().Trim('"') -match '(^|[\\/])OfficeCleaner\.exe$') { $matched = $true; break }
    }
    if (-not $matched) { return }
    if ($EventId -ne 3077 -or $VerifiedSHA256 -notmatch '\A[0-9A-Fa-f]{64}\z') { return 'Unknown' }

    # Code Integrity's "SHA256 Hash" is not a digest of the complete file.
    $flat = $Record.SelectNodes("//*[local-name()='EventData']/*[local-name()='Data' and @Name='SHA256 Flat Hash']")
    if ($flat.Count -ne 1) { return 'Unknown' }
    $digest = $flat[0].InnerText.Trim()
    if ($digest -notmatch '\A[0-9A-Fa-f]{64}\z' -or $digest -eq ('0' * 64)) { return 'Unknown' }
    if ($digest -eq $VerifiedSHA256) { return 'Current' }
    return 'Other'
}

function Get-OfficeBlockCount([string] $LogName, [int] $EventId, [string] $VerifiedSHA256) {
    # Consult only enforced-block event IDs from the preceding week.
    $query = "*[System[(EventID=$EventId) and TimeCreated[timediff(@SystemTime) <= 604800000]]]"
    $filter = [Diagnostics.Eventing.Reader.EventLogQuery]::new($LogName, 'LogName', $query)
    $filter.ReverseDirection = $true
    $reader = [Diagnostics.Eventing.Reader.EventLogReader]::new($filter)
    $count = @{ Current = 0; Other = 0; Unknown = 0 }
    try {
        for ($i = 0; $i -lt 512; $i++) {
            $event = $reader.ReadEvent()
            if ($null -eq $event) { break }
            try {
                $category = Get-OfficeBlockCategory $event.ToXml() $EventId $VerifiedSHA256
                if ($category) { $count[$category]++ }
            } finally { $event.Dispose() }
        }
    } finally { $reader.Dispose() }
    return $count
}

try {
    if (-not (Test-OfficeEnvironment)) { $exitCode = 1 }
} catch {
    $lines.Add('Среду Windows проверить не удалось.')
    $exitCode = 1
}

$verifiedSHA256 = $null
if ($ExpectedSHA256 -notmatch '\A[0-9A-Fa-f]{64}\z') {
    $lines.Add('Укажите -ExpectedSHA256 из 64 шестнадцатеричных знаков.')
    $exitCode = 2
} else {
    try {
        $fullPath = Get-OfficeLocalPath $Path '.exe'
        $file = [IO.File]::Open($fullPath, 'Open', 'Read', 'Read')
        try {
            $sha = [Security.Cryptography.SHA256]::Create()
            try { $actual = [BitConverter]::ToString($sha.ComputeHash($file)).Replace('-', '') }
            finally { $sha.Dispose() }
            if ($actual -ne $ExpectedSHA256) {
                $lines.Add('SHA-256 не совпадает. Проверка подписи пропущена.')
                $exitCode = 1
            } else {
                $lines.Add('SHA-256 совпадает.')
                $metadata = [Diagnostics.FileVersionInfo]::GetVersionInfo($fullPath)
                if ($metadata.ProductName -ne 'OfficeCleaner') {
                    $lines.Add('Файл не содержит ожидаемого названия продукта OfficeCleaner.')
                    $exitCode = 1
                } else {
                    $verifiedSHA256 = $actual
                    $lines.Add("Версия файла $($metadata.FileMajorPart).$($metadata.FileMinorPart).$($metadata.FileBuildPart).$($metadata.FilePrivatePart)")
                    try {
                        $file.Position = 0
                        Initialize-OfficeTrust
                        $trust = [FmtOfficeQa.LocalTrustV112]::Verify($fullPath, $file.SafeFileHandle.DangerousGetHandle(), $ExpectedSigner, [bool]$OnlineRevocation)
                        $message = switch ($trust) {
                            'OK' { 'Подпись, цепочка доверия, Code Signing и имя издателя подтверждены.' }
                            '800B0100' { 'Файл без подписи Authenticode.' }
                            '80092013' {
                                if ($OnlineRevocation) { 'Служба проверки отзыва сертификатов недоступна.' }
                                else { 'Нет свежих данных об отзыве сертификата в кэше. При наличии доступа к сети повторите проверку с -OnlineRevocation.' }
                            }
                            '800B010E' { 'Проверить отзыв сертификата не удалось.' }
                            '800B0109' { 'Корневой сертификат не входит в доверенные.' }
                            '80096010' { 'Целостность подписанного файла нарушена.' }
                            'NO_EKU' { 'В сертификате нет назначения Code Signing.' }
                            'NO_SIGNER' { 'Не удалось определить подписанта.' }
                            'NO_NAME' { 'Подпись, цепочка доверия и Code Signing подтверждены.' }
                            'NAME' { 'Имя подписанта не совпадает с ожидаемым.' }
                            default { "Windows не подтвердила подпись или доверие. Код $trust." }
                        }
                        $lines.Add($message)
                        if ($trust -ne 'OK') { $exitCode = 1 }
                    } catch {
                        $lines.Add('Проверка Authenticode недоступна.')
                        $exitCode = 1
                    }
                }
            }
        } finally { $file.Dispose() }
    } catch {
        $lines.Add('Не удалось открыть локальный EXE или проверить его содержимое.')
        $exitCode = 2
    }
}
if ([string]::IsNullOrWhiteSpace($ExpectedSigner)) {
    $lines.Add('Ожидаемое имя издателя не задано. Для полного результата нужен -ExpectedSigner.')
    if ($exitCode -eq 0) { $exitCode = 1 }
}

if (-not $verifiedSHA256) {
    $lines.Add('Сопоставление с журналами пропущено. Файл OfficeCleaner и его SHA-256 не подтверждены.')
} else {
    $lines.Add('Блокировки OfficeCleaner.exe за 7 дней · до 512 последних событий запрета в каждом журнале.')
    foreach ($channel in @(
        @{Name='AppLocker'; Log='Microsoft-Windows-AppLocker/EXE and DLL'; Id=8004},
        @{Name='Code Integrity'; Log='Microsoft-Windows-CodeIntegrity/Operational'; Id=3077}
    )) {
        try {
            $hits = Get-OfficeBlockCount $channel.Log $channel.Id $verifiedSHA256
            $lines.Add("$($channel.Name) · эта копия - $($hits.Current) · другие версии - $($hits.Other) · версия неизвестна - $($hits.Unknown).")
            if (($hits.Current -gt 0 -or $hits.Unknown -gt 0) -and $exitCode -eq 0) { $exitCode = 1 }
        } catch { $lines.Add("$($channel.Name) · журнал недоступен.") }
    }
}

if ($exitCode -eq 0) { $lines.Add('Предварительные проверки пройдены. Отпечаток, наличие отметки времени и запуск проверяются отдельно в Test-Pilot.ps1.') }
else { $lines.Add('Проверка не пройдена. Передайте результат ИТ-специалисту.') }
$lines | Write-Output
if ($PSBoundParameters.ContainsKey('ReportPath')) {
    try {
        $destination = Get-OfficeLocalPath $ReportPath '.txt'
        $report = [IO.File]::Open($destination, 'CreateNew', 'Write', 'None')
        try {
            $writer = [IO.StreamWriter]::new($report, [Text.UTF8Encoding]::new($true))
            try { foreach ($line in $lines) { $writer.WriteLine($line) } }
            finally { $writer.Dispose() }
        } finally { $report.Dispose() }
    } catch {
        Write-Output 'Отчёт не сохранён. Укажите путь к новому локальному файлу .txt.'
        $exitCode = 3
    }
}
exit $exitCode
