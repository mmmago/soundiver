# What the builds of the app and of the plug-ins share. They have $Processor, or it's this PC's.
$windows = Split-Path $PSScriptRoot; $root = Split-Path $windows; $mac = "$root\macOS"
# This PC's, not the shell's: on ARM, one made for x64 is told "AMD64".
$host_ = if ((Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment").PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
if (!$Processor) { $Processor = $host_ }
$target = if ($Processor -eq "arm64") { "aarch64-unknown-windows-msvc" } else { "x86_64-unknown-windows-msvc" }
# Those with the names of Apple's: they only give the kit.
$modules = "SwiftUI", "AppKit", "CoreGraphics", "QuartzCore", "UniformTypeIdentifiers", "AVFoundation", "AudioToolbox", "CoreAudio", "CoreMedia", "Accelerate", "simd", "Darwin", "Carbon", "CryptoKit", "GRPCCore", "GRPCNIOTransportHTTP2"
$libraries = "user32", "gdi32", "d2d1", "dwrite", "d3d11", "dxgi", "dxguid", "windowscodecs", "ole32", "oleaut32", "shell32", "shlwapi", "dwmapi", "comdlg32", "advapi32", "uuid", "imm32", "mfplat", "mfreadwrite", "mfuuid", "propsys", "avrt", "winmm", "ws2_32", "winhttp", "bcrypt" | ForEach-Object { "-l$_" }
$version = (Select-String -Path "$mac\project.yml" -Pattern 'MARKETING_VERSION: "([\d.]+)"' | Select-Object -First 1).Matches[0].Groups[1].Value
$numbers = (($version -split "\.") + "0", "0", "0")[0..3] -join ","
# Swift comes with a Python of its own.
$python = Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Python-*", "$env:ProgramFiles\Swift\Python-*" -Recurse -Filter python.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (!$python) { $python = "python" }

function Stop-Build([string]$what) { Write-Host $what -ForegroundColor Red; exit 1 }
# Sets up Visual Studio's tools in this shell, for a processor.
function Use-Tools([string]$for) {
    $where = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (!(Test-Path $where)) { Stop-Build "Visual Studio's Build Tools aren't there." }
    $studio = & $where -products * -latest -property installationPath
    $name = if ($host_ -eq $for) { $for } elseif ($host_ -eq "arm64") { "arm64_amd64" } else { "amd64_arm64" }
    if ($name -eq "x64") { $name = "amd64" }
    cmd /c "`"$studio\VC\Auxiliary\Build\vcvarsall.bat`" $name >nul 2>&1 && set" | ForEach-Object { if ($_ -match "^([^=]+)=(.*)$") { Set-Item "env:$($matches[1])" $matches[2] } }
}
function Get-Swift([string]$folder) { Get-ChildItem -Recurse $folder -Filter *.swift | ForEach-Object { $_.FullName -replace '\\', '/' } }
# Compiles the Swift of a folder, not optimized, in $work\$name: only what changed since the last time, and what depends on it. $LASTEXITCODE says whether it compiles.
function Build-Changed([string]$work, [string]$name, [string]$sources, [int]$jobs, [string[]]$more) {
    New-Item -ItemType Directory -Force "$work\$name" | Out-Null
    $files = @(Get-Swift $sources); $map = @{ "" = @{ "swift-dependencies" = "$work/$name/master.swiftdeps" -replace '\\', '/' } }
    foreach ($file in $files) { $one = "$work/$name/$(($file.Substring($sources.Length + 1) -replace '[/\\]', '_') -replace '\.swift$')" -replace '\\', '/'; $map[$file] = @{ object = "$one.obj"; "swift-dependencies" = "$one.swiftdeps" } }
    # Those of the sources that are gone would be linked too, and those of the other way of building.
    $names = @($files | ForEach-Object { [IO.Path]::GetFileName($map[$_].object) }); Get-ChildItem "$work\$name\*" -Include *.obj, *.o | Where-Object { $_.Name -notin $names } | Remove-Item
    [IO.File]::WriteAllText("$work\$name.json", ($map | ConvertTo-Json -Depth 4)); Write-Lines "$work\$name.rsp" $files
    swiftc -target $target -swift-version 6 -parse-as-library -Onone -enable-batch-mode -j $jobs -incremental -output-file-map "$work\$name.json" -I "$windows\Platform\include" @more -c "@$work\$name.rsp"
}
function Write-Lines([string]$path, $lines) { [IO.File]::WriteAllLines($path, [string[]]$lines) }

# The C++: what talks to Windows, and the VST3 host shared with the Mac.
$steinberg = "$mac\Vendor\VST3SDK"; $vst3 = "$mac\Sources\Effects\VST3"
$flags = "/nologo", "/std:c++20", "/EHsc", "/O2", "/utf-8", "/W3", "/D_CRT_SECURE_NO_WARNINGS", "/DNDEBUG", "/DRELEASE=1", "/I$steinberg", "/I$vst3", "/I$windows\Platform", "/I$windows\Vendor\sherpa-onnx"
$sources = @(Get-ChildItem "$windows\Platform\*.cpp", "$vst3\*.cpp" | ForEach-Object FullName) + "$steinberg\pluginterfaces\base\funknown.cpp", "$steinberg\pluginterfaces\base\coreiids.cpp"
