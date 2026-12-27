[CmdletBinding()]
param(
    [string]$RuntimeDir,
    [Parameter(Mandatory=$true)][string]$OriginalPck,
    [string]$OutDir = (Join-Path $PSScriptRoot 'dist\tests'),
    [string]$ExampleZip
)
. (Join-Path $PSScriptRoot 'common.ps1')
$runtime = Get-BpbRuntimeFiles $RuntimeDir
$original = (Resolve-Path -LiteralPath $OriginalPck).Path
$dest = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($OutDir)).FullName
$test = Invoke-BpbCompiler $dest $runtime -Test
$inputs = @($original)
if ($ExampleZip) { $inputs += (Resolve-Path -LiteralPath $ExampleZip).Path }
& $test @inputs
if ($LASTEXITCODE -ne 0) { throw '隔离测试失败。' }
