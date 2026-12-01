param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Stop'
$file = Get-Item -LiteralPath $Path
if ($file.VersionInfo.ProductName -ne 'OfficeCleaner' -or -not $file.VersionInfo.ProductVersion) {
    throw 'Missing OfficeCleaner product metadata.'
}

$stream = $file.OpenRead()
$reader = [Reflection.PortableExecutable.PEReader]::new($stream)
try {
    if ($reader.PEHeaders.PEHeader.Subsystem -ne 'WindowsGui') { throw 'Expected a Windows GUI executable.' }
    $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($reader)
    $embedded = @(
        foreach ($handle in $metadata.ManifestResources) {
            $resource = $metadata.GetManifestResource($handle)
            if ($resource.Implementation.IsNil) { $metadata.GetString($resource.Name) }
        }
    )
    $required = @('OfficeCleaner.ps1', 'UiShell.ps1', 'HomeView.ps1', 'DetailsViews.ps1', 'DiskMapView.ps1',
        'GrowthView.ps1', 'Core.ps1', 'Diagnostics.ps1', 'Growth.ps1', 'ProtectedFolders.txt', 'LICENSE')
    foreach ($asset in $required) {
        if ($asset -notin $embedded) { throw "Missing embedded asset: $asset" }
    }
    $types = foreach ($handle in $metadata.TypeDefinitions) { $metadata.GetString($metadata.GetTypeDefinition($handle).Name) }
    if ('OfficeCleanerHost' -notin $types -or 'OfficeCleanerFile' -notin $types) {
        throw 'Missing the compiled host or file helper.'
    }
} finally {
    $reader.Dispose()
    $stream.Dispose()
}

Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256
