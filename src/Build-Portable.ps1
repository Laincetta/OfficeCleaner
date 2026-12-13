#requires -Version 5.1
# Example: .\Build-Portable.ps1 -OutputPath 'C:\Сборки\1.1.2\OfficeCleaner.exe'
param([ValidateNotNullOrEmpty()][string]$OutputPath = (Join-Path $PSScriptRoot 'OfficeCleaner.exe'))

$ErrorActionPreference = 'Stop'
$target = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ($target -notmatch '^[A-Za-z]:\\[^:]*\.exe$') { throw 'Specify a local output file with the .exe extension.' }
if ([IO.File]::Exists($target) -or [IO.Directory]::Exists($target)) {
    throw "Output already exists. Choose a new path: $target"
}
if ([IO.Path]::GetFileName($target) -cne 'OfficeCleaner.exe') { throw 'Use OfficeCleaner.exe to keep the assembly name consistent.' }
Add-Type -AssemblyName System.Drawing

function Write-OfficeIcon($Path) {
    $sizes = @(16, 24, 32, 48, 64, 128, 256)
    $frames = [Collections.Generic.List[byte[]]]::new()
    $background = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(0, 98, 99))
    $front = [Drawing.SolidBrush]::new([Drawing.Color]::White)
    $accent = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(120, 241, 203))
    $rounded = [Drawing.Drawing2D.GraphicsPath]::new()
    try {
        $rounded.AddArc(4, 4, 36, 36, 180, 90)
        $rounded.AddArc(88, 4, 36, 36, 270, 90)
        $rounded.AddArc(88, 88, 36, 36, 0, 90)
        $rounded.AddArc(4, 88, 36, 36, 90, 90)
        $rounded.CloseFigure()
        $broom = [Drawing.Point[]]@(
            [Drawing.Point]::new(76, 25), [Drawing.Point]::new(86, 31), [Drawing.Point]::new(66, 66),
            [Drawing.Point]::new(76, 73), [Drawing.Point]::new(61, 100), [Drawing.Point]::new(54, 95),
            [Drawing.Point]::new(62, 81), [Drawing.Point]::new(58, 78), [Drawing.Point]::new(48, 91),
            [Drawing.Point]::new(40, 86), [Drawing.Point]::new(50, 73), [Drawing.Point]::new(47, 70),
            [Drawing.Point]::new(35, 83), [Drawing.Point]::new(28, 77), [Drawing.Point]::new(48, 56),
            [Drawing.Point]::new(57, 61)
        )
        $spark = [Drawing.Point[]]@(
            [Drawing.Point]::new(99, 44), [Drawing.Point]::new(103, 55), [Drawing.Point]::new(114, 59), [Drawing.Point]::new(103, 63),
            [Drawing.Point]::new(99, 74), [Drawing.Point]::new(95, 63), [Drawing.Point]::new(84, 59), [Drawing.Point]::new(95, 55)
        )
        foreach ($size in $sizes) {
            $bitmap = [Drawing.Bitmap]::new($size, $size, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $graphics = [Drawing.Graphics]::FromImage($bitmap)
            $memory = [IO.MemoryStream]::new()
            try {
                $graphics.SmoothingMode = 'AntiAlias'
                $graphics.ScaleTransform($size / 128, $size / 128)
                $graphics.FillPath($background, $rounded)
                $graphics.FillPolygon($front, $broom)
                $graphics.FillPolygon($accent, $spark)
                $bitmap.Save($memory, [Drawing.Imaging.ImageFormat]::Png)
                $frames.Add($memory.ToArray())
            } finally { $memory.Dispose(); $graphics.Dispose(); $bitmap.Dispose() }
        }
    } finally { $rounded.Dispose(); $accent.Dispose(); $front.Dispose(); $background.Dispose() }

    $writer = [IO.BinaryWriter]::new([IO.File]::Open($Path, 'CreateNew', 'Write', 'None'))
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        $offset = 6 + 16 * $sizes.Count
        for ($index = 0; $index -lt $sizes.Count; $index++) {
            $edge = [byte]($sizes[$index] % 256)
            $writer.Write($edge)
            $writer.Write($edge)
            $writer.Write([uint16]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$frames[$index].Length)
            $writer.Write([uint32]$offset)
            $offset += $frames[$index].Length
        }
        foreach ($frame in $frames) { $writer.Write($frame) }
    } finally { $writer.Dispose() }
}

$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not [IO.File]::Exists($framework)) { $framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
$automation = Join-Path $env:WINDIR 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
if (-not ([IO.File]::Exists($framework) -and [IO.File]::Exists($automation))) { throw 'The Windows .NET Framework compiler and Windows PowerShell are required to build.' }

$assets = @('OfficeCleaner.ps1', 'SelfTest.ps1', 'UiShell.ps1', 'HomeView.ps1', 'DetailsViews.ps1',
    'DiskMapView.ps1', 'GrowthView.ps1', 'Core.ps1', 'Diagnostics.ps1', 'Growth.ps1', 'ProtectedFolders.txt', 'LICENSE')
$entry = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'OfficeCleaner.ps1'))
if (-not $entry.Contains('[OfficeCleanerHost]::IsSelfTest') -or -not $entry.Contains("'SelfTest.ps1'")) {
    throw 'The packaged entry point must support --self-test.'
}
$parent = [IO.Path]::GetDirectoryName($target)
[void][IO.Directory]::CreateDirectory($parent)
# Stage on the destination volume. File.Move without replacement also protects
# an existing signed build if a second build publishes its result concurrently.
$stage = Join-Path $parent ('oc-' + [Guid]::NewGuid().ToString('N').Substring(0, 12))
if ([IO.Directory]::Exists($stage)) { throw 'Temporary build directory already exists.' }
[void][IO.Directory]::CreateDirectory($stage)
$icon = Join-Path $stage 'OfficeCleaner.ico'
$candidate = Join-Path $stage 'OfficeCleaner.exe'
try {
    Write-OfficeIcon $icon
    $compilerArgs = @(
        '/nologo', '/target:winexe', '/platform:anycpu', '/optimize+', '/codepage:65001',
        '/reference:System.Drawing.dll', '/reference:System.Windows.Forms.dll', "/reference:$automation",
        "/win32icon:$icon", "/win32manifest:$(Join-Path $PSScriptRoot 'Portable.manifest')", "/out:$candidate"
    )
    foreach ($asset in $assets) {
        $compilerArgs += "/resource:$(Join-Path $PSScriptRoot $asset),$asset"
    }
    $compilerArgs += (Join-Path $PSScriptRoot 'PortableHost.cs'), (Join-Path $PSScriptRoot 'SafeFile.cs')
    & $framework @compilerArgs
    if ($LASTEXITCODE -ne 0) { throw "Compiler exit code: $LASTEXITCODE" }
    if ([Diagnostics.FileVersionInfo]::GetVersionInfo($candidate).FileVersion -ne '1.1.2.0') {
        throw 'Unexpected OfficeCleaner file version.'
    }
    [IO.File]::Move($candidate, $target)
    Get-Item -LiteralPath $target
} finally {
    # Only the two known outputs in the private build folder can be removed.
    [IO.File]::Delete($icon)
    [IO.File]::Delete($candidate)
    [IO.Directory]::Delete($stage, $false)
}
