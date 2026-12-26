# The libraries that run Parakeet: sherpa-onnx 2.0.4 (Apache 2.0) with ONNX Runtime (MIT), as its authors publish them on NuGet. Too large for the repository.
# fetch-speech.ps1 <arm64 or x64> <folder>: puts both there, once checked.
param([Parameter(Mandatory)][ValidateSet("arm64","x64")][string]$Processor, [Parameter(Mandatory)][string]$Folder)
$ErrorActionPreference = "Stop"; $ProgressPreference = "SilentlyContinue"
$sums = @{ arm64 = "21ccfff7ef5a69c539ec89fd762b4724f9aba9e1d44bae26db2efb4959fe961e"; x64 = "0be6ec94ff038281433a58a7f88d28f44efd33f6b2e7d72d2200e02df3f7d40d" }
$names = "sherpa-onnx-c-api.dll", "onnxruntime.dll"
if (!($names | Where-Object { !(Test-Path "$Folder\$_") })) { exit 0 }
New-Item -ItemType Directory -Force $Folder | Out-Null
$package = "$Folder\package.zip"
Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/org.k2fsa.sherpa.onnx.runtime.win-$Processor/2.0.4/org.k2fsa.sherpa.onnx.runtime.win-$Processor.2.0.4.nupkg" -OutFile $package -UseBasicParsing
if ((Get-FileHash $package -Algorithm SHA256).Hash -ne $sums[$Processor]) { Remove-Item $package; throw "The package isn't the one expected." }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($package)
try {
    foreach ($name in $names) {
        $entry = $archive.Entries | Where-Object { $_.FullName -eq "runtimes/win-$Processor/native/$name" }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, "$Folder\$name", $true)
    }
} finally { $archive.Dispose() }
Remove-Item $package
