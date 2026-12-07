[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $DevEcoRoot,
    [string] $CoreLibrary,
    [string] $BuildDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'DeskLinkHarmony26'),
    [ValidateSet('debug', 'release')] [string] $BuildMode = 'debug',
    [switch] $Signed
)

$ErrorActionPreference = 'Stop'
$studio = (Resolve-Path -LiteralPath $DevEcoRoot).Path
$sdk = Join-Path $studio 'sdk'
$node = Join-Path $studio 'tools/node/node.exe'
$hvigor = Join-Path $studio 'tools/hvigor/bin/hvigorw.js'
$ohpm = Join-Path $studio 'tools/ohpm/bin/ohpm.bat'
$java = Join-Path $studio 'jbr/bin/java.exe'
foreach ($tool in @($node, $hvigor, $ohpm, $java)) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw "DevEco Studio 26 tool not found: $tool"
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $sdk 'default/openharmony/native') -PathType Container)) {
    throw "HarmonyOS SDK native toolchain not found under $sdk"
}

if ($CoreLibrary) {
    $corePath = (Resolve-Path -LiteralPath $CoreLibrary).Path
} else {
    $corePath = Join-Path $PSScriptRoot 'client/out/aarch64-ohos/librustdesk.so'
}
if (-not (Test-Path -LiteralPath $corePath -PathType Leaf)) {
    throw "Build the Rust core with client/build-rust.sh first. $corePath is missing."
}
$header = [byte[]]::new(20)
$core = [IO.File]::OpenRead($corePath)
try {
    $count = $core.Read($header, 0, $header.Length)
} finally {
    $core.Dispose()
}
if ($count -ne $header.Length -or [BitConverter]::ToUInt32($header, 0) -ne 0x464C457F -or
    $header[4] -ne 2 -or $header[5] -ne 1 -or [BitConverter]::ToUInt16($header, 16) -ne 3 -or
    [BitConverter]::ToUInt16($header, 18) -ne 183) {
    throw "The Rust core must be a little-endian AArch64 ELF shared library. Check $corePath."
}

$buildRoot = [IO.Path]::GetFullPath($BuildDirectory)
if ($buildRoot -notmatch '^[A-Za-z]:\\[A-Za-z0-9 .@()_\\-]+$') {
    throw 'Choose an ASCII directory for -BuildDirectory. Hvigor rejects paths with Chinese characters.'
}
if ($buildRoot.TrimEnd('\') -ne $PSScriptRoot.TrimEnd('\')) {
    if ($buildRoot.StartsWith($PSScriptRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose a build directory outside the source project.'
    }
    [void](New-Item -Path $buildRoot -ItemType Directory -Force)
    & robocopy.exe $PSScriptRoot $buildRoot /E /XD client dist build libs .hvigor oh_modules .cxx .idea .sign /XF local.properties /NJH /NJS /NFL /NDL /NP
    if ($LASTEXITCODE -ge 8) { throw "Staging source failed ($LASTEXITCODE)" }
}

$nativeDir = Join-Path $buildRoot 'entry/libs/arm64-v8a'
[void](New-Item -Path $nativeDir -ItemType Directory -Force)
$nativeCore = Join-Path $nativeDir 'librustdesk.so'
if ($nativeCore -ne $corePath) {
    Copy-Item -LiteralPath $corePath -Destination $nativeCore
}

$previousSdk = $env:DEVECO_SDK_HOME
$previousJava = $env:JAVA_HOME
$previousPath = $env:Path
Push-Location -LiteralPath $buildRoot
try {
    $env:DEVECO_SDK_HOME = $sdk
    $env:JAVA_HOME = Join-Path $studio 'jbr'
    $env:Path = "$(Split-Path $java);$(Split-Path $node);$previousPath"
    & $ohpm install --all
    if ($LASTEXITCODE -ne 0) { throw "ohpm failed ($LASTEXITCODE)" }

    $options = @('--no-daemon', 'assembleHap', '--mode', 'module', '-p', 'module=entry@default',
        '-p', 'product=default', '-p', "buildMode=$BuildMode")
    $suffix = 'signed'
    if (-not $Signed) {
        $options += @('-p', 'enableSignTask=false')
        $suffix = 'unsigned'
    }
    & $node $hvigor @options
    if ($LASTEXITCODE -ne 0) { throw "Hvigor failed ($LASTEXITCODE)" }

    $hap = Join-Path $buildRoot "entry/build/default/outputs/default/entry-default-$suffix.hap"
    if (-not (Test-Path -LiteralPath $hap -PathType Leaf)) {
        throw "Expected HAP is missing: $hap"
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($hap)
    try {
        foreach ($file in @('ets/modules.abc', 'libs/arm64-v8a/libentry.so', 'libs/arm64-v8a/librustdesk.so')) {
            if ($null -eq $archive.GetEntry($file)) { throw "HAP is missing $file" }
        }
    } finally {
        $archive.Dispose()
    }

    $dist = Join-Path $PSScriptRoot 'dist'
    [void](New-Item -Path $dist -ItemType Directory -Force)
    $deliverySuffix = if ($Signed) { "$BuildMode-signed" } else { 'unsigned' }
    $version = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'AppScope/app.json5') |
        ConvertFrom-Json).app.versionName
    $delivery = Join-Path $dist "desklink-$version-harmonyos7-arm64-$deliverySuffix.hap"
    Copy-Item -LiteralPath $hap -Destination $delivery
    Get-FileHash -LiteralPath $delivery -Algorithm SHA256
} finally {
    Pop-Location
    $env:DEVECO_SDK_HOME = $previousSdk
    $env:JAVA_HOME = $previousJava
    $env:Path = $previousPath
}
