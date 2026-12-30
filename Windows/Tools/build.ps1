# Builds Soundiver for Windows, in Windows\build\<processor>\Soundiver.
#
#   Tools\build.ps1                    for the processor of this PC
#   Tools\build.ps1 -Processor x64     for another one: arm64 or x64
#   Tools\build.ps1 -Debug             without optimizing, much faster, and only what changed (-Jobs 4: as many at once; each takes up to 1 GB)
#   Tools\build.ps1 -Debug -KitOnly    only what the tests need once the app was built: they compile the app themselves
#
# Needs Swift 6.4 or later, Visual Studio 2022's Build Tools with the C++ tools and libraries of each processor, and a Python 3 when Swift came without one (see README.md).
param([ValidateSet("arm64","x64")][string]$Processor, [switch]$Debug, [switch]$KitOnly, [int]$Jobs = 3)
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\common.ps1"
$build = "$windows\build\$Processor"; $app = "$build\Soundiver"
if (!(Get-Command swiftc -ErrorAction SilentlyContinue)) { Stop-Build "Swift isn't there: https://www.swift.org/install/windows" }
New-Item -ItemType Directory -Force "$build\c", "$build\kit", "$build\app", "$app\Fonts", "$app\Pictures", "$app\Extensions", "$app\Models" | Out-Null

# The extension for REAPER: only for Intel, REAPER for ARM takes it too.
$path = $env:Path
Use-Tools x64
cl /nologo /std:c++17 /EHsc /O2 /MT /LD /utf-8 /W3 "$mac\ReaperPlugin\reaper_soundiver.cpp" /Fo"$build\reaper.obj" /Fe"$app\Extensions\reaper_soundiver-x64.dll" /link /IMPLIB:"$build\reaper.lib" ws2_32.lib
if ($LASTEXITCODE) { Stop-Build "The extension for REAPER doesn't compile." }
# The MIDI port for Cubase, which is for Intel too, in the program that installs it.
$port = "$build\port"; New-Item -ItemType Directory -Force $port | Out-Null
cl /nologo /std:c++17 /EHsc /O2 /MT /LD /utf-8 /W3 "$windows\CubasePort\port.cpp" /Fo"$port\port.obj" /Fe"$port\SoundiverSpot.dll" /link "/DEF:$windows\CubasePort\port.def" /IMPLIB:"$port\port.lib" winmm.lib
if ($LASTEXITCODE) { Stop-Build "The MIDI port for Cubase doesn't compile." }
rc /nologo /dSD_VERSION=$version "/dSD_VERSION_NUMBERS=$numbers" /i $port /fo "$port\setup.res" "$windows\CubasePort\setup.rc"
if ($LASTEXITCODE) { Stop-Build "The resources of the MIDI port don't compile." }
cl /nologo /std:c++17 /EHsc /O2 /MT /utf-8 /W3 "$windows\CubasePort\setup.cpp" /Fo"$port\setup.obj" /Fe"$app\Extensions\Soundiver MIDI Port.exe" /link "$port\setup.res" /SUBSYSTEM:WINDOWS /MANIFEST:EMBED "/MANIFESTUAC:level='requireAdministrator' uiAccess='false'" advapi32.lib
if ($LASTEXITCODE) { Stop-Build "The installer of the MIDI port doesn't compile." }
$env:Path = $path
Use-Tools $Processor

# The C and C++: what talks to Windows, the VST3 host shared with the Mac, SQLite.
$sqlite = "$build\c\sqlite3.obj"
if (!(Test-Path $sqlite) -or (Get-Item $sqlite).LastWriteTime -lt (Get-Item "$windows\Vendor\SQLite\sqlite3.c").LastWriteTime -or (Get-Item $sqlite).LastWriteTime -lt (Get-Item $PSCommandPath).LastWriteTime) { cl /nologo /O2 /MD /c /W0 /DSQLITE_ENABLE_FTS5 /DSQLITE_ENABLE_DBSTAT_VTAB /DSQLITE_THREADSAFE=1 /DSQLITE_DEFAULT_MEMSTATUS=0 "$windows\Vendor\SQLite\sqlite3.c" /Fo"$build\c\" }
cl @flags /MD /MP /c @sources /Fo"$build\c\"
if ($LASTEXITCODE) { Stop-Build "The platform library doesn't compile." }
lib /nologo /out:"$build\SDPlatform.lib" "$build\c\*.obj"
$c = "$build\c"
cl @flags /MD "$windows\Scanner\main.cpp" "$c\VST3Host.obj" "$c\VST3Bundle.obj" "$c\VST3InterfaceIDs.obj" "$c\funknown.obj" "$c\coreiids.obj" /Fo"$build\scanner.obj" /Fe"$app\PluginScanner.exe" /link /SUBSYSTEM:WINDOWS user32.lib shell32.lib ole32.lib
if ($LASTEXITCODE) { Stop-Build "The scanner of plug-ins doesn't compile." }

# The kit, then the modules with the names of Apple's, which only give it.
$how = "-O", "-wmo", "-num-threads", "4", "-suppress-warnings"
$swift = "-target", $target, "-swift-version", "6", "-parse-as-library", "-I", "$windows\Platform\include"
Push-Location "$build\kit"
if ($Debug) {
    Build-Changed $build kit "$windows\Kit" $Jobs @("-module-name", "SoundiverKit", "-static", "-emit-module", "-emit-module-path", "$build\SoundiverKit.swiftmodule")
} else {
    Remove-Item "$build\kit\*" -ErrorAction SilentlyContinue
    Write-Lines "$build\kit.rsp" (Get-Swift "$windows\Kit")
    swiftc @swift @how -module-name SoundiverKit -static -c -emit-module -emit-module-path "$build\SoundiverKit.swiftmodule" "@$build\kit.rsp"
}
if ($LASTEXITCODE) { Pop-Location; Stop-Build "The kit doesn't compile." }
Write-Lines "$build\kitlib.rsp" (Get-ChildItem *.o, *.obj | ForEach-Object FullName)
lib /nologo /out:"$build\SoundiverKit.lib" "@$build\kitlib.rsp"
Pop-Location
foreach ($module in $modules) {
    Set-Content "$build\$module.swift" "@_exported import SoundiverKit"
    swiftc @swift -module-name $module -static -emit-module -emit-module-path "$build\$module.swiftmodule" -I $build "$build\$module.swift" -c -o "$build\$module.obj"
}
if ($KitOnly) { Write-Host "Built: the kit"; exit 0 }

# The app: the Mac's sources, adapted.
& $python "$PSScriptRoot\adapt.py" "$mac\Sources" "$windows\Sources" "$build\adapted"
if ($LASTEXITCODE) { Stop-Build "The Mac's sources can't be adapted: see Tools\adapt.py." }
Push-Location "$build\app"
if ($Debug) {
    Build-Changed $build app "$build\adapted" $Jobs @("-module-name", "Soundiver", "-I", $build, "-default-isolation", "nonisolated")
} else {
    Remove-Item "$build\app\*" -ErrorAction SilentlyContinue
    Write-Lines "$build\app.rsp" (Get-Swift "$build\adapted")
    swiftc @swift @how -module-name Soundiver -I $build -default-isolation nonisolated -c "@$build\app.rsp"
}
if ($LASTEXITCODE) { Pop-Location; Stop-Build "The app doesn't compile." }
Write-Lines "$build\link.rsp" (@(Get-ChildItem *.o, *.obj | ForEach-Object FullName) + @($modules | ForEach-Object { "$build\$_.obj" }) | ForEach-Object { $_ -replace '\\', '/' })
Pop-Location
rc /nologo /dSD_VERSION=$version "/dSD_VERSION_NUMBERS=$numbers" /fo "$build\Soundiver.res" "$windows\Resources\Soundiver.rc"
if ($LASTEXITCODE) { Stop-Build "The resources don't compile." }
swiftc -target $target "@$build\link.rsp" -o "$app\Soundiver.exe" -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup -Xlinker "$build\Soundiver.res" -Xlinker /STACK:8388608 -Xlinker "/IMPLIB:$build\Soundiver.lib" -L $build -lSoundiverKit -lSDPlatform @libraries
if ($LASTEXITCODE) { Stop-Build "The app doesn't link." }

# What goes beside it.
& "$PSScriptRoot\fetch-speech.ps1" $Processor "$build\Speech"
Copy-Item "$build\Speech\*.dll" $app -Force
Copy-Item "$windows\Vendor\Silero\silero_vad.onnx" "$app\Models" -Force
Copy-Item "$windows\Vendor\Inter\*.ttf" "$app\Fonts" -Force
Copy-Item "$windows\Resources\Pictures\*" "$app\Pictures" -Force
& "$PSScriptRoot\copy-runtime.ps1" $Processor $app "$build\Runtime"
Write-Host "Built: $app\Soundiver.exe"
exit 0
