Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-BpbRuntimeFiles([string]$RuntimeDir) {
    if (!$RuntimeDir) {
        $RuntimeDir = Join-Path $PSScriptRoot 'runtime'
        if (!(Test-Path -LiteralPath $RuntimeDir -PathType Container)) {
            $RuntimeDir = Split-Path $PSScriptRoot -Parent
        }
    }
    $RuntimeDir = (Resolve-Path -LiteralPath $RuntimeDir).Path
    $files = [ordered]@{}
    foreach ($name in 'market_runtime.gd','market_store.gd','market_maintenance.gd','market_cache.gd','market_transfer.gd','market_order.gd','market_ui.gd','market_widgets.gd','market_dialog.gd') {
        $path = Join-Path $RuntimeDir $name
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
            $group = if ($name -in 'market_ui.gd','market_widgets.gd','market_dialog.gd') { 'market_panel' } else { 'mod_manager' }
            $path = Join-Path (Join-Path $RuntimeDir $group) $name
        }
        $item = Get-Item -LiteralPath $path
        if ($item.Length -lt 16 -or $item.Length -gt 1048576 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "运行时文件无效 $name"
        }
        $files.Add($name, $item.FullName)
    }
    return $files
}

function New-BpbIcon([string]$Path) {
    Add-Type -AssemblyName System.Drawing
    $bitmap = [Drawing.Bitmap]::new(64,64)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $dark = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(49,39,27))
    $gold = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(251,191,90))
    $strap = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(155,83,41))
    $moss = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(53,126,97))
    $paper = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255,232,172))
    try {
        $g.Clear([Drawing.Color]::Transparent)
        $g.FillRectangle($dark,21,2,22,16)
        $g.FillRectangle($gold,25,6,14,7)
        $g.FillRectangle($dark,4,26,56,28)
        $g.FillRectangle($dark,9,13,46,48)
        $g.FillRectangle($dark,14,10,36,10)
        $g.FillRectangle($strap,7,31,50,17)
        $g.FillRectangle($moss,13,17,38,40)
        $g.FillRectangle($dark,16,34,32,19)
        $g.FillRectangle($strap,19,38,26,12)
        $g.FillRectangle($dark,13,19,38,13)
        $g.FillRectangle($gold,14,15,36,12)
        $g.FillRectangle($dark,26,21,12,15)
        $g.FillRectangle($paper,29,24,6,9)
        $icon = [Drawing.Icon]::FromHandle($bitmap.GetHicon())
        $file = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
        try { $icon.Save($file) } finally { $file.Dispose(); $icon.Dispose() }
    } finally {
        foreach ($obj in $g,$bitmap,$dark,$gold,$strap,$moss,$paper) { $obj.Dispose() }
    }
}

function Invoke-BpbCompiler([string]$Directory, $Runtime, [switch]$Test) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (!(Test-Path -LiteralPath $compiler)) { throw '缺少 .NET Framework 4.x x64 编译器。' }
    $options = @('/nologo','/platform:x64','/codepage:65001','/optimize+','/warnaserror+',
        '/r:System.Web.Extensions.dll','/r:System.IO.Compression.dll','/r:System.Runtime.Serialization.dll')
    $sources = @('Mod.cs','Pck.cs','Installer.cs','Maintenance.cs','ManagerUpdate.cs')
    $icon = Join-Path $Directory ('bag-' + [Guid]::NewGuid().ToString('N') + '.ico')
    New-BpbIcon $icon
    $options += "/win32icon:$icon"
    if ($Test) {
        $sources += @('Window.cs','TestHost.cs')
        $options += '/main:BackpackMods.TestHost'
        $destination = Join-Path $Directory 'TestHost.exe'
        $options += '/target:exe'
    } else {
        $sources += 'Window.cs'
        $destination = Join-Path $Directory 'BPB-Mods.exe'
        $options += '/target:winexe'
    }
    foreach ($name in $Runtime.Keys) { $options += "/resource:$($Runtime[$name]),$name" }
    $options += "/out:$destination"
    foreach ($source in $sources) { $options += (Join-Path $PSScriptRoot $source) }
    try { & $compiler @options | Out-Host }
    finally { Remove-Item -LiteralPath $icon }
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $destination -PathType Leaf)) { throw '编译失败。' }
    return $destination
}
