# Runs the Mac's tests on Windows: test.ps1 [-Filter <suites or tests, a regular expression>] [-NoBuild]. After build.ps1 -Debug for this PC.
# The app is compiled once more, so that the tests can see what is in it. They have their own library, and ports that no DAW listens on.
param([string]$Filter, [switch]$NoBuild, [string]$From, [int]$Jobs = 2)
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\common.ps1"
$build = if ($From) { $From } else { "$windows\build\$Processor" }
# In a folder of their own, with all that the app has: nothing of theirs gets in an installer.
$work = "$build\tests"; $app = "$work\run"
Use-Tools $Processor
$testing = (Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Platforms\*\Windows.platform\Developer\Library\Testing-*\usr" -Directory | Sort-Object LastWriteTime | Select-Object -Last 1).FullName
$bin = if ($Processor -eq "arm64") { "bin64a" } else { "bin64" }

function Compile([string]$name, [string]$sources, [string[]]$more) {
    New-Item -ItemType Directory -Force "$work\$name" | Out-Null
    $files = @(Get-Swift $sources); $map = @{ "" = @{ "swift-dependencies" = "$work/$name/master.swiftdeps" -replace '\\', '/' } }
    foreach ($file in $files) { $one = "$work/$name/$(($file.Substring($sources.Length + 1) -replace '[/\\]', '_') -replace '\.swift$')" -replace '\\', '/'; $map[$file] = @{ object = "$one.obj"; "swift-dependencies" = "$one.swiftdeps" } }
    # Those of the sources that are gone would be linked too.
    $names = @($files | ForEach-Object { [IO.Path]::GetFileName($map[$_].object) }); Get-ChildItem "$work\$name\*.obj" | Where-Object { $_.Name -notin $names } | Remove-Item
    [IO.File]::WriteAllText("$work\$name.json", ($map | ConvertTo-Json -Depth 4)); Write-Lines "$work\$name.rsp" $files
    swiftc -target $target -swift-version 6 -parse-as-library -Onone -enable-batch-mode -j $Jobs -incremental -output-file-map "$work\$name.json" -module-name $name -I $build -I "$windows\Platform\include" -default-isolation nonisolated @more -c "@$work\$name.rsp"
    if ($LASTEXITCODE) { Stop-Build "$name doesn't compile." }
}

if (!$NoBuild) {
    & $python "$PSScriptRoot\adapt.py" "$mac\Sources" "$windows\Sources" "$work\adapted\app"; if ($LASTEXITCODE) { Stop-Build "The Mac's sources can't be adapted." }
    & $python "$PSScriptRoot\adapt.py" "$mac\Tests" "$windows\Tests" "$work\adapted\tests"; if ($LASTEXITCODE) { Stop-Build "The Mac's tests can't be adapted." }
    # An effect and a command for them, in place of the Mac's own.
    New-Item -ItemType Directory -Force "$work\tools", $app | Out-Null
    Get-ChildItem "$build\Soundiver" -Exclude Soundiver.exe | Copy-Item -Destination $app -Recurse -Force
    cl @flags /MT /Fo"$work\tools\\" "$windows\Tests\Lowpass.cpp" "$vst3\VST3InterfaceIDs.cpp" "$steinberg\pluginterfaces\base\funknown.cpp" "$steinberg\pluginterfaces\base\coreiids.cpp" /LD /Fe"$app\Lowpass.vst3" /link /IMPLIB:"$work\tools\Lowpass.lib" user32.lib ole32.lib
    if ($LASTEXITCODE) { Stop-Build "The effect of the tests doesn't compile." }
    cl /nologo /O2 /MT /utf-8 /W3 /D_CRT_SECURE_NO_WARNINGS /Fo"$work\tools\\" "$windows\Tests\TestTool.cpp" /Fe"$app\TestTool.exe"
    if ($LASTEXITCODE) { Stop-Build "The command of the tests doesn't compile." }
    # The tests have the program's beginning.
    Compile Soundiver "$work\adapted\app" @("-enable-testing", "-emit-module", "-emit-module-path", "$work\Soundiver.swiftmodule", "-Xfrontend", "-entry-point-function-name", "-Xfrontend", "soundiver_main")
    Compile SoundiverTests "$work\adapted\tests" @("-I", $work, "-I", "$testing\lib\swift\windows", "-L", "$testing\lib\swift\windows\$(($target -split '-')[0])", "-plugin-path", "$(Split-Path (Get-Command swiftc).Source)")
    Write-Lines "$work\link.rsp" (@(Get-ChildItem "$work\Soundiver\*.obj", "$work\SoundiverTests\*.obj" | ForEach-Object FullName) + @($modules | ForEach-Object { "$build\$_.obj" }) | ForEach-Object { $_ -replace '\\', '/' })
    swiftc -target $target "@$work\link.rsp" -o "$app\SoundiverTests.exe" -Xlinker /STACK:8388608 -Xlinker "/IMPLIB:$work\tests.lib" -L "$testing\lib\swift\windows\$(($target -split '-')[0])" -L $build -lSoundiverKit -lSDPlatform @libraries
    if ($LASTEXITCODE) { Stop-Build "The tests don't link." }
    Copy-Item "$testing\$bin\*.dll" $app -Force
}
$library = "$env:TEMP\SoundiverTests\Library.sqlite"
New-Item -ItemType Directory -Force (Split-Path $library) | Out-Null
# One after the other: they share the keyboard and the front of the screen.
$arguments = "--no-parallel", "-ptslPort", "31499", "-livePort", "31498", "-reaperPort", "31497", "-premierePort", "31496", "-soundcraftPort", "31495", "-libraryPath", $library
if ($Filter) { $arguments += "--filter", $Filter }
& "$app\SoundiverTests.exe" @arguments
exit $LASTEXITCODE
