# Puts beside a program the DLLs of Swift and of Visual C++ that it needs, and those that they need: copy-runtime.ps1 <arm64 or x64> <folder> <cache>.
# Swift's come from the toolchain's merge modules, which it has for every processor, the others from Visual Studio, whose tools have to be in the shell. The
# modules are opened in <cache>, once.
param([Parameter(Mandatory)][ValidateSet("arm64","x64")][string]$Processor, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Cache)
$ErrorActionPreference = "Stop"
$swift = Split-Path (Split-Path (Split-Path (Split-Path (Split-Path (Get-Command swiftc).Source))))
$name = if ($Processor -eq "x64") { "amd64" } else { "arm64" }
$module = Get-ChildItem "$swift\Redistributables\*\rtl.shared.$name.msm" | Sort-Object LastWriteTime | Select-Object -Last 1
if (!$module) { throw "The toolchain has no runtime for $Processor." }

if (!(Test-Path "$Cache\done")) {
    New-Item -ItemType Directory -Force $Cache | Out-Null
    # A merge module is a database, with a cabinet in it. The files there are named by their keys.
    Add-Type -Namespace Native -Name Msi -MemberDefinition @'
[DllImport("msi.dll", CharSet = CharSet.Unicode)] public static extern uint MsiOpenDatabase(string path, IntPtr mode, out IntPtr database);
[DllImport("msi.dll", CharSet = CharSet.Unicode)] public static extern uint MsiDatabaseOpenView(IntPtr database, string query, out IntPtr view);
[DllImport("msi.dll")] public static extern uint MsiViewExecute(IntPtr view, IntPtr record);
[DllImport("msi.dll")] public static extern uint MsiViewFetch(IntPtr view, out IntPtr record);
[DllImport("msi.dll")] public static extern uint MsiRecordReadStream(IntPtr record, uint field, byte[] data, ref uint count);
[DllImport("msi.dll", CharSet = CharSet.Unicode)] public static extern uint MsiRecordGetString(IntPtr record, uint field, System.Text.StringBuilder text, ref uint count);
[DllImport("msi.dll")] public static extern uint MsiCloseHandle(IntPtr handle);
'@
    $database = [IntPtr]::Zero; $view = [IntPtr]::Zero; $record = [IntPtr]::Zero
    if ([Native.Msi]::MsiOpenDatabase($module.FullName, [IntPtr]::Zero, [ref]$database)) { throw "$module can't be read." }
    [void][Native.Msi]::MsiDatabaseOpenView($database, "SELECT ``Data`` FROM ``_Streams`` WHERE ``Name`` = 'MergeModule.CABinet'", [ref]$view)
    [void][Native.Msi]::MsiViewExecute($view, [IntPtr]::Zero)
    if ([Native.Msi]::MsiViewFetch($view, [ref]$record)) { throw "$module has no files." }
    $output = [IO.File]::Create("$Cache\files.cab"); $block = New-Object byte[] 1048576
    do { [uint32]$count = $block.Length; [void][Native.Msi]::MsiRecordReadStream($record, 1, $block, [ref]$count); $output.Write($block, 0, $count) } while ($count)
    $output.Close(); [void][Native.Msi]::MsiCloseHandle($record); [void][Native.Msi]::MsiCloseHandle($view)
    New-Item -ItemType Directory -Force "$Cache\keys", "$Cache\bin" | Out-Null
    expand.exe "$Cache\files.cab" "-F:*" "$Cache\keys" | Out-Null
    [void][Native.Msi]::MsiDatabaseOpenView($database, "SELECT ``File``, ``FileName`` FROM ``File``", [ref]$view)
    [void][Native.Msi]::MsiViewExecute($view, [IntPtr]::Zero)
    while (![Native.Msi]::MsiViewFetch($view, [ref]$record)) {
        $texts = 1, 2 | ForEach-Object { $text = New-Object Text.StringBuilder 512; [uint32]$count = 512; [void][Native.Msi]::MsiRecordGetString($record, $_, $text, [ref]$count); $text.ToString() }
        [void][Native.Msi]::MsiCloseHandle($record)
        # "short|long".
        Move-Item "$Cache\keys\$($texts[0])" "$Cache\bin\$($texts[1].Split('|')[-1])" -Force
    }
    [void][Native.Msi]::MsiCloseHandle($view); [void][Native.Msi]::MsiCloseHandle($database)
    Remove-Item "$Cache\files.cab", "$Cache\keys" -Recurse
    New-Item "$Cache\done" | Out-Null
}

$places = "$Cache\bin", (Get-ChildItem "$env:VCToolsRedistDir\$Processor\Microsoft.VC*.CRT" | Select-Object -First 1).FullName
$seen = @{}; $left = New-Object Collections.Queue
Get-ChildItem "$Folder\*.exe", "$Folder\*.dll" | ForEach-Object { $left.Enqueue($_.FullName) }
while ($left.Count) {
    foreach ($line in (dumpbin /nologo /dependents $left.Dequeue())) {
        if ($line -notmatch '^\s+(\S+\.dll)$') { continue }
        $dll = $matches[1]
        if ($seen[$dll]) { continue }
        $seen[$dll] = $true
        # Neither there: it's one of Windows', or it's in the folder already.
        $source = $places | ForEach-Object { "$_\$dll" } | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (!$source) { continue }
        Copy-Item $source $Folder -Force
        $left.Enqueue($source)
    }
}
