# Builds the plug-ins, as VST3, in Windows\build\VST3: build-plugins.ps1 [-Processor arm64|x64] [-Debug]. After build.ps1 for the same processor, whose kit they have.
# A bundle has a program for each processor it was built for.
param([ValidateSet("arm64","x64")][string]$Processor, [string[]]$Plugin = @("Sampler", "Host"), [switch]$Debug,
      [string]$From, [string]$To)
$ErrorActionPreference = "Continue"
. "$PSScriptRoot\common.ps1"
$build = if ($From) { $From } else { "$windows\build\$Processor" }
$out = if ($To) { $To } else { "$windows\build\VST3" }
if (!(Test-Path "$build\SoundiverKit.lib")) { Stop-Build "Tools\build.ps1 -Processor $Processor comes first." }
Use-Tools $Processor
$how = if ($Debug) { "-Onone", "-enable-batch-mode" } else { "-O", "-wmo", "-num-threads", "4", "-suppress-warnings" }
# Swift is in the plug-in: a DAW has nothing of it, and another plug-in may have another version.
$static = (Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Platforms\*\Windows.platform\Developer\SDKs\Windows.sdk\usr\lib\swift_static\windows\$(($target -split '-')[0])" -Directory | Select-Object -First 1).FullName

# The kit was built for the app, which has Swift beside it: it asks for the libraries that go with that.
$shared = "Foundation", "FoundationEssentials", "FoundationInternationalization", "swiftCore", "swiftCRT", "swiftDispatch", "swiftObservation", "swiftSwiftOnoneSupport",
          "swiftSynchronization", "swiftWinSDK", "swift_Concurrency", "swift_StringProcessing", "swift_RegexParser" | ForEach-Object { "-Xlinker", "/NODEFAULTLIB:$_.lib" }
# Whole: what is only looked up as it runs (that an Int can be in an Atomic) would be left out, without a word from the linker.
$shared += "swiftSynchronization", "swiftObservation", "swift_Concurrency", "swiftDispatch", "Foundation", "FoundationEssentials", "FoundationInternationalization" | ForEach-Object { "-Xlinker", "/WHOLEARCHIVE:$static\lib$_.lib" }
# Without optimizing, some generic functions are in several of Swift's libraries.
if ($Debug) { $shared += "-Xlinker", "/FORCE:MULTIPLE", "-Xlinker", "/IGNORE:4006,4088", "-Xlinker", "/MAP" }

# The C++ runtime, which not every PC has, in a folder of its own beside the plug-in: Windows only looks for it there when the manifest of the plug-in names it as an assembly.
$kind = if ($Processor -eq "arm64") { "arm64" } else { "amd64" }
$runtime = (Get-ChildItem "$env:VCToolsRedistDir\$Processor\Microsoft.VC*.CRT" | Select-Object -First 1).FullName
$dlls = "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll" | Where-Object { Test-Path "$runtime\$_" }
$identity = "type=""win32"" name=""Soundiver.CRT"" version=""1.0.0.0"" processorArchitecture=""$kind"""
$assembly = "<assembly xmlns=""urn:schemas-microsoft-com:asm.v1"" manifestVersion=""1.0"">"
Write-Lines "$build\Soundiver.CRT.manifest" (@($assembly, "<assemblyIdentity $identity/>") + ($dlls | ForEach-Object { "<file name=""$_""/>" }) + "</assembly>")
Write-Lines "$build\plugin.manifest" $assembly, "<dependency><dependentAssembly><assemblyIdentity $identity/></dependentAssembly></dependency>", "</assembly>"
Set-Content "$build\plugin.rc" "2 24 ""plugin.manifest"""
rc /nologo /fo "$build\plugin.res" "$build\plugin.rc"
if ($LASTEXITCODE) { Stop-Build "The manifest of the plug-ins doesn't compile." }
# The scanner, with that runtime in it.
New-Item -ItemType Directory -Force "$build\scanner" | Out-Null
cl @flags /MT "$windows\Scanner\main.cpp" "$windows\Platform\VST3Bundle.cpp" @(Get-ChildItem "$vst3\*.cpp" | ForEach-Object FullName) "$steinberg\pluginterfaces\base\funknown.cpp" "$steinberg\pluginterfaces\base\coreiids.cpp" /Fo"$build\scanner\" /Fe"$build\scanner\PluginScanner.exe" /link /SUBSYSTEM:WINDOWS user32.lib shell32.lib ole32.lib
if ($LASTEXITCODE) { Stop-Build "The scanner of plug-ins doesn't compile." }

foreach ($name in $Plugin) {
    $work = "$build\$name"; $title = "Soundiver $name"; $bundle = "$out\$title.vst3\Contents"
    $folder = if ($Processor -eq "arm64") { "arm64-win" } else { "x86_64-win" }
    New-Item -ItemType Directory -Force "$work\obj", "$bundle\$folder\Soundiver.CRT", "$bundle\Resources\Fonts", "$bundle\Resources\Pictures" | Out-Null
    & $python "$PSScriptRoot\adapt.py" "$mac\Sources" "$windows\Sources" "$work\adapted" $name
    if ($LASTEXITCODE) { Stop-Build "The Mac's sources can't be adapted: see Tools\adapt.py." }
    $isHost = [int]($name -eq "Host")
    cl /nologo /std:c++20 /EHsc /O2 /MD /utf-8 /W3 /c /DNDEBUG /DRELEASE=1 /DSD_IS_HOST=$isHost /DSD_VERSION=$version "/I$steinberg" "/I$mac\Plugins\Common" "/I$mac\Plugins\VST3" "$mac\Plugins\VST3\SDVST3.cpp" "$mac\Plugins\VST3\VST3IDs.cpp" "$windows\Plugins\VST3\SDVST3View.cpp" /Fo"$work\"
    if ($LASTEXITCODE) { Stop-Build "The wrapper of $title doesn't compile." }
    Push-Location "$work\obj"
    Remove-Item *.o, *.obj -ErrorAction SilentlyContinue
    Write-Lines "$work\swift.rsp" (Get-Swift "$work\adapted")
    swiftc -target $target -swift-version 6 -parse-as-library @how -static-stdlib -module-name "Soundiver$name" -I $build -I "$windows\Platform\include" -I "$windows\Plugins" -default-isolation nonisolated -c "@$work\swift.rsp"
    if ($LASTEXITCODE) { Pop-Location; Stop-Build "$title doesn't compile." }
    Write-Lines "$work\link.rsp" (@(Get-ChildItem *.o, *.obj | ForEach-Object FullName) + @($modules | ForEach-Object { "$build\$_.obj" }) + "$work\SDVST3.obj", "$work\VST3IDs.obj", "$work\SDVST3View.obj", "$build\plugin.res" | ForEach-Object { $_ -replace '\\', '/' })
    Pop-Location
    # Foundation has its own DllMain: before the one of the C library, which does nothing.
    swiftc -target $target -static-stdlib -emit-library "@$work\link.rsp" -o "$work\$title.vst3" -Xlinker /INCLUDE:DllMain -Xlinker "$static\CoreFoundation.lib" -Xlinker "$static\_FoundationICU.lib" -Xlinker "/IMPLIB:$work\$name.lib" -Xlinker "/IGNORE:4217,4286,4049" @shared -L $build -lSoundiverKit -lSDPlatform @libraries
    if ($LASTEXITCODE) { Stop-Build "$title doesn't link." }
    Copy-Item "$work\$title.vst3" "$bundle\$folder" -Force
    Copy-Item "$windows\Vendor\Inter\*.ttf" "$bundle\Resources\Fonts" -Force
    Copy-Item "$windows\Resources\Pictures\*" "$bundle\Resources\Pictures" -Force
    Copy-Item (@("$build\Soundiver.CRT.manifest") + ($dlls | ForEach-Object { "$runtime\$_" })) "$bundle\$folder\Soundiver.CRT" -Force
    if (!$isHost) { Copy-Item "$build\scanner\PluginScanner.exe" "$bundle\$folder" -Force }
    if ($isHost) { Copy-Item "$windows\Resources\icon.png" "$bundle\Resources" -Force }
    Write-Host "Built: $title for $Processor"
}
exit 0
