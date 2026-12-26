# Makes the installers, Windows\build\Soundiver-<version>-Windows-<processor>.exe: package.ps1 [-Processor arm64,x64]. The plug-ins are in them. Needs Inno Setup (winget install JRSoftware.InnoSetup).
param([ValidateSet("arm64","x64")][string[]]$Processor = @("arm64", "x64"))
$ErrorActionPreference = "Stop"
$windows = Split-Path $PSScriptRoot
$inno = "$env:LOCALAPPDATA\Programs", ${env:ProgramFiles(x86)}, $env:ProgramFiles | ForEach-Object { "$_\Inno Setup 6\ISCC.exe" } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (!$inno) { throw "Inno Setup isn't there: winget install JRSoftware.InnoSetup" }
$version = (Select-String -Path "$(Split-Path $windows)\macOS\project.yml" -Pattern 'MARKETING_VERSION: "([\d.]+)"' | Select-Object -First 1).Matches[0].Groups[1].Value
Remove-Item "$windows\build\VST3" -Recurse -ErrorAction SilentlyContinue
foreach ($one in $Processor) {
    & "$PSScriptRoot\build.ps1" -Processor $one
    if ($LASTEXITCODE) { exit 1 }
    & "$PSScriptRoot\build-plugins.ps1" -Processor $one
    if ($LASTEXITCODE) { exit 1 }
}
# Once the plug-ins are there for all of them: on an ARM PC, many DAWs are still for x64.
foreach ($one in $Processor) {
    & $inno /Qp "/DProcessor=$one" "/DVersion=$version" "/DSource=$windows\build\$one\Soundiver" "$windows\Installer\Soundiver.iss"
    if ($LASTEXITCODE) { throw "The installer for $one can't be made." }
}
