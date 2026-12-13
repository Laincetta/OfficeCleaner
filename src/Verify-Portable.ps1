#requires -Version 7.0
# PEReader is supplied by the PowerShell 7 runtime. Never load the target assembly.
param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Stop'
$file = Get-Item -LiteralPath $Path
if ($file.VersionInfo.ProductName -ne 'OfficeCleaner' -or $file.VersionInfo.ProductVersion -ne '1.1.2.0' -or
    $file.VersionInfo.FileVersion -ne '1.1.2.0' -or $file.VersionInfo.CompanyName -ne 'Аудит-Консалтинг' -or
    $file.VersionInfo.LegalCopyright -ne 'FMT') {
    throw 'OfficeCleaner branding or version mismatch.'
}

$stream = $file.OpenRead()
$reader = [Reflection.PortableExecutable.PEReader]::new($stream)
try {
    if ($reader.PEHeaders.PEHeader.Subsystem -ne 'WindowsGui') { throw 'Expected a Windows GUI executable.' }
    $metadata = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($reader)
    if ($reader.PEHeaders.CorHeader.Flags.ToString() -ne 'ILOnly') { throw 'Unexpected CLR target. Expected AnyCPU IL.' }
    $identity = $metadata.GetAssemblyDefinition()
    if ($metadata.GetString($identity.Name) -cne 'OfficeCleaner' -or $identity.Version.ToString() -ne $file.VersionInfo.FileVersion) {
        throw 'Unexpected assembly name or version.'
    }
    $approved = @('mscorlib','System','System.Drawing','System.Windows.Forms','System.Management.Automation')
    $references = @(foreach ($handle in $metadata.AssemblyReferences) {
        $ref = $metadata.GetAssemblyReference($handle)
        $metadata.GetString($ref.Name)
    })
    if (Compare-Object -ReferenceObject $approved -DifferenceObject $references -CaseSensitive) {
        throw 'Unexpected runtime dependency. Inspect the assembly references before release.'
    }
    $required = @('OfficeCleaner.ps1', 'SelfTest.ps1', 'UiShell.ps1', 'HomeView.ps1', 'DetailsViews.ps1', 'DiskMapView.ps1',
        'GrowthView.ps1', 'Core.ps1', 'Diagnostics.ps1', 'Growth.ps1', 'ProtectedFolders.txt', 'LICENSE')
    $directory = $reader.PEHeaders.CorHeader.ResourcesDirectory
    $data = [byte[]]$reader.GetSectionData($directory.RelativeVirtualAddress).GetContent(0, $directory.Size)
    $seen = @{}
    foreach ($handle in $metadata.ManifestResources) {
        $resource = $metadata.GetManifestResource($handle)
        $name = $metadata.GetString($resource.Name)
        if (-not $resource.Implementation.IsNil -or $name -cnotin $required -or $seen.ContainsKey($name)) {
            throw "Unexpected or duplicate resource: $name"
        }
        $seen[$name] = $true
        $source = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $name))
        $size = [BitConverter]::ToInt32($data, $resource.Offset)
        if ($source.Length -ne $size -or
            [Convert]::ToBase64String($source) -cne [Convert]::ToBase64String($data, ($resource.Offset + 4), $size)) {
            throw "Embedded resource differs from release source: $name"
        }
        if ($name.EndsWith('.ps1')) {
            $errors = $null
            [void][Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $PSScriptRoot $name)), [ref]$null, [ref]$errors)
            if ($errors.Count) { throw "Invalid embedded script: $name" }
        }
    }
    if ($seen.Count -ne $required.Count) { throw 'Missing embedded resources.' }
    $types = foreach ($handle in $metadata.TypeDefinitions) { $metadata.GetString($metadata.GetTypeDefinition($handle).Name) }
    if ('OfficeCleanerHost' -notin $types -or 'OfficeCleanerFile' -notin $types) {
        throw 'Missing the compiled host or file helper.'
    }
    $methods = foreach ($handle in $metadata.MethodDefinitions) {
        $metadata.GetString($metadata.GetMethodDefinition($handle).Name)
    }
    if ('get_IsSelfTest' -cnotin $methods -or 'Main' -cnotin $methods) { throw 'Missing self-test entry point.' }
} finally {
    $reader.Dispose()
    $stream.Dispose()
}

Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256
