[CmdletBinding()]
param(
    [string]$RuntimeDir,
    [string]$OutDir = (Join-Path $PSScriptRoot 'dist'),
    [Alias('Thumbprint')][string]$CertificateThumbprint,
    [ValidateSet('CurrentUser','LocalMachine')][string]$Store = 'CurrentUser',
    [string]$SignToolPath,
    [string]$TimestampUrl = 'http://timestamp.digicert.com'
)
. (Join-Path $PSScriptRoot 'common.ps1')
Add-Type -AssemblyName System.IO.Compression

function Write-BpbArchive([string]$Path, $Members) {
    $file = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
    try {
        $archive = [IO.Compression.ZipArchive]::new($file, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($name in $Members.Keys) {
                $entry = $archive.CreateEntry($name, [IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
                $dest = $entry.Open()
                try {
                    $bytes = [IO.File]::ReadAllBytes($Members[$name])
                    $dest.Write($bytes,0,$bytes.Length)
                } finally { $dest.Dispose() }
            }
        } finally { $archive.Dispose() }
    } finally { $file.Dispose() }
}

function Protect-BpbExecutable([string]$Executable) {
    $hash = $CertificateThumbprint.Replace(' ','').ToUpperInvariant()
    if ($hash -notmatch '\A[0-9A-F]{40}\z') { throw '请提供已安装代码签名证书的完整指纹。' }
    if ($TimestampUrl -notmatch '\Ahttps?://[^\s]+\z') { throw '时间戳 URL 无效。' }
    $cert = Get-Item -LiteralPath "Cert:\$Store\My\$hash" -ErrorAction Stop
    if (!$cert.HasPrivateKey -or $cert.NotAfter -lt (Get-Date) -or $cert.NotBefore -gt (Get-Date)) {
        throw '证书已失效或不可用于签名。'
    }
    if (!$SignToolPath) {
        $SignToolPath = (Get-Command 'signtool.exe' -CommandType Application -ErrorAction Stop).Source
    }
    $tool = (Resolve-Path -LiteralPath $SignToolPath).Path
    $opts = @('sign','/sha1',$hash,'/s','My','/fd','SHA256','/tr',$TimestampUrl,'/td','SHA256')
    if ($Store -eq 'LocalMachine') { $opts += '/sm' }
    & $tool @opts $Executable
    if ($LASTEXITCODE -ne 0) { throw '签名或时间戳失败，未打包。' }
    & $tool verify /pa /all /tw /v $Executable
    if ($LASTEXITCODE -ne 0) { throw 'SignTool 验证失败，未打包。' }
    $signature = Get-AuthenticodeSignature -LiteralPath $Executable
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.TimeStamperCertificate -or
        $signature.SignerCertificate.Thumbprint -ne $hash) { throw '签名者、信任链或时间戳核验失败，未打包。' }
    Write-Output "已验证签名 $($signature.SignerCertificate.Subject)"
}

$runtime = Get-BpbRuntimeFiles $RuntimeDir
$dest = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($OutDir)).FullName
$stage = [IO.Directory]::CreateDirectory((Join-Path $dest ('.build-' + [guid]::NewGuid().ToString('N')))).FullName
$files = @('BPB-Mods.exe','manager.zip','manager-source.zip')
try {
    $exe = Invoke-BpbCompiler $stage $runtime
    if ($PSBoundParameters.ContainsKey('CertificateThumbprint')) {
        Protect-BpbExecutable $exe
    } elseif ($PSBoundParameters.ContainsKey('SignToolPath') -or $PSBoundParameters.ContainsKey('Store') -or
              $PSBoundParameters.ContainsKey('TimestampUrl')) {
        throw '提供了签名选项但未提供证书指纹，已停止打包。'
    } else {
        Write-Warning '未提供证书，本次为未签名版本。Windows 可能显示未知发布者提示。'
    }
    $source = [ordered]@{}
    foreach ($name in 'README.md','LICENSE','.gitignore','build.ps1','common.ps1','test.ps1','TestHost.cs','Mod.cs','Pck.cs','Installer.cs','Window.cs','Maintenance.cs','ManagerUpdate.cs') {
        $source.Add($name,(Join-Path $PSScriptRoot $name))
    }
    foreach ($name in $runtime.Keys) { $source.Add("runtime/$name", $runtime[$name]) }
    Write-BpbArchive (Join-Path $stage 'manager-source.zip') $source
    Write-BpbArchive (Join-Path $stage 'manager.zip') ([ordered]@{'BPB-Mods.exe'=$exe})
    foreach ($item in $files) {
        $src = Join-Path $stage $item
        $target = Join-Path $dest $item
        if ([IO.File]::Exists($target)) {
            $old = Join-Path $stage ('previous-' + $item)
            [IO.File]::Replace($src, $target, $old)
            Remove-Item -LiteralPath $old
        }
        else { [IO.File]::Move($src, $target) }
        $digest = Get-FileHash -LiteralPath $target -Algorithm SHA256
        Write-Output "$($digest.Hash)  $target"
    }
} finally {
    foreach ($item in ($files + 'bag.ico')) {
        $temp = Join-Path $stage $item
        if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp }
    }
    [IO.Directory]::Delete($stage)
}
