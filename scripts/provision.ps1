#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$PlaywrightVersion = '1.61.1'
$NodeVersion = '24.18.0'
$ChromiumVersion = '149.0.7827.55'

function Fail {
    param([Parameter(Mandatory = $true)][string]$Message)
    throw "provision: $Message"
}

function Get-FirstNonEmpty {
    param([AllowNull()][string[]]$Values)
    foreach ($value in $Values) {
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value }
    }
    return $null
}

function Assert-HttpsUrl {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if ([string]::IsNullOrWhiteSpace($Url)) { Fail "$Label is empty" }
    $uri = $null
    if (-not [Uri]::IsWellFormedUriString($Url, [UriKind]::Absolute)) { Fail "$Label is not a valid absolute URL" }
    $uri = [Uri]$Url
    if ($uri.Scheme -ne 'https') { Fail "$Label must use HTTPS" }
    if (-not [string]::IsNullOrEmpty($uri.UserInfo)) { Fail "$Label must not contain userinfo/token" }
    if ($Url.Contains("`n") -or $Url.Contains("`r")) { Fail "$Label contains a newline" }
}

function New-TempDirectory {
    $path = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
    [void][IO.Directory]::CreateDirectory($path)
    return $path
}

function Get-Sha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

function Read-Sha256Sums {
    param([Parameter(Mandatory = $true)][string]$Path)
    $table = @{}
    foreach ($line in (Get-Content -LiteralPath $Path)) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) { continue }
        $match = [regex]::Match($line, '^([0-9a-fA-F]{64})\s+(.+)$')
        if ($match.Success) {
            $table[$match.Groups[2].Value.Trim()] = $match.Groups[1].Value.ToLowerInvariant()
        }
    }
    return $table
}

function Assert-SafeArchiveEntry {
    param([Parameter(Mandatory = $true)][string]$Entry)
    if ([string]::IsNullOrWhiteSpace($Entry)) { return }
    $name = $Entry.Replace('\', '/')
    if ($name.StartsWith('/') -or $name.StartsWith('\') -or $name -match '^[A-Za-z]:') { Fail "absolute path in archive: $Entry" }
    if ($name -match '(^|/)\.\.(/|$)') { Fail "path traversal in archive: $Entry" }
    if ($name.Contains("`n") -or $name.Contains("`r")) { Fail 'newline in archive entry' }
}

function Invoke-DownloadOrCopy {
    param(
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$SourceUrl,
        [AllowNull()][string]$LocalArtifact
    )
    if (-not [string]::IsNullOrWhiteSpace($LocalArtifact) -and (Test-Path -LiteralPath $LocalArtifact)) {
        Copy-Item -LiteralPath $LocalArtifact -Destination $Destination -Force
        return
    }
    Assert-HttpsUrl -Url $SourceUrl -Label 'source URL'
    Invoke-WebRequest -Uri $SourceUrl -OutFile $Destination -MaximumRedirection 5 -TimeoutSec 120
}

function Assert-Checksum {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$ArtifactKey,
        [Parameter(Mandatory = $true)][hashtable]$Sha256Sums
    )
    if (-not $Sha256Sums.ContainsKey($ArtifactKey)) { Fail "no real SHA256 checksum for $ArtifactKey in SHA256SUMS" }
    $expected = $Sha256Sums[$ArtifactKey]
    $actual = Get-Sha256 -Path $Path
    if ($actual -ne $expected) { Fail "checksum mismatch for $ArtifactKey: expected $expected, got $actual" }
}

function Safe-Expand-Zip {
    param(
        [Parameter(Mandatory = $true)][string]$Archive,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    [void][IO.Directory]::CreateDirectory($Destination)
    $root = [IO.Path]::GetFullPath($Destination + [IO.Path]::DirectorySeparatorChar)
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            Assert-SafeArchiveEntry -Entry $name
            if ($name.EndsWith('/')) { continue }

            $unixMode = ($entry.ExternalAttributes -shr 16) -band 0xFFFF
            if (($unixMode -band 0xF000) -eq 0xA000) { Fail "symlink in archive: $name" }

            $relative = $name.TrimStart('/')
            $target = [IO.Path]::GetFullPath((Join-Path $Destination $relative))
            if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Fail "path traversal in archive: $name" }

            $parent = [IO.Path]::GetDirectoryName($target)
            if (-not [string]::IsNullOrEmpty($parent)) { [void][IO.Directory]::CreateDirectory($parent) }

            $input = $entry.Open()
            $output = [IO.File]::Create($target)
            try {
                $input.CopyTo($output)
            } finally {
                $output.Dispose()
                $input.Dispose()
            }
        }
    } finally {
        $zip.Dispose()
    }
}

function Safe-Expand-TarGz {
    param(
        [Parameter(Mandatory = $true)][string]$Archive,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    $tar = Get-Command tar -ErrorAction Stop
    [void][IO.Directory]::CreateDirectory($Destination)
    $entries = & $tar.Source -tzf $Archive
    foreach ($entry in $entries) { Assert-SafeArchiveEntry -Entry $entry }
    $verbose = & $tar.Source -tvzf $Archive
    if ($verbose | Where-Object { $_ -match '^[lh]' }) { Fail 'symlinks/hardlinks are not allowed in archive' }
    & $tar.Source -xzf $Archive -C $Destination
    if ($LASTEXITCODE -ne 0) { Fail "tar extraction failed: $Archive" }
}

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptRoot
$artifactsDir = Get-FirstNonEmpty @($env:PLAYWRIGHT_ASSETS_ARTIFACTS_DIR, (Join-Path $repoRoot 'artifacts'))
$sha256SumsPath = Get-FirstNonEmpty @($env:PLAYWRIGHT_ASSETS_SHA256SUMS, (Join-Path $repoRoot 'SHA256SUMS'))
if (-not (Test-Path -LiteralPath $sha256SumsPath)) { Fail "SHA256SUMS not found: $sha256SumsPath" }
$sha256Sums = Read-Sha256Sums -Path $sha256SumsPath

$playwrightAssetsHome = Get-FirstNonEmpty @(
    $env:PLAYWRIGHT_ASSETS_HOME,
    (Join-Path $env:LOCALAPPDATA 'playwright-assets'),
    (Join-Path $HOME '.playwright-assets')
)
$driverDir = Get-FirstNonEmpty @(
    $env:PLAYWRIGHT_DRIVER_PATH,
    (Join-Path $playwrightAssetsHome "ms-playwright-go\$PlaywrightVersion")
)
$browserRoot = Get-FirstNonEmpty @(
    $env:PLAYWRIGHT_BROWSERS_PATH,
    (Join-Path $playwrightAssetsHome 'ms-playwright')
)
$provisionMode = Get-FirstNonEmpty @($env:PLAYWRIGHT_ASSETS_PROVISION, '')
[void][IO.Directory]::CreateDirectory($playwrightAssetsHome)

if ($provisionMode -eq 'off') {
    if (-not (Test-Path -LiteralPath (Join-Path $driverDir 'package\cli.js'))) { Fail "offline cache incomplete: missing package\cli.js" }
    if (-not (Test-Path -LiteralPath (Join-Path $driverDir 'node.exe'))) { Fail 'offline cache incomplete: missing node.exe' }
    if (-not (Test-Path -LiteralPath (Join-Path $browserRoot 'chromium-1228'))) { Fail 'offline cache incomplete: missing chromium-1228' }
    if (-not (Test-Path -LiteralPath (Join-Path $browserRoot 'chromium_headless_shell-1228'))) { Fail 'offline cache incomplete: missing chromium_headless_shell-1228' }
    if (-not (Test-Path -LiteralPath (Join-Path $browserRoot 'ffmpeg-1011'))) { Fail 'offline cache incomplete: missing ffmpeg-1011' }
    [void][IO.Directory]::CreateDirectory((Join-Path $browserRoot '.links'))
    Write-Output 'offline cache complete; no downloads'
    return
}

$npmRegistry = Get-FirstNonEmpty @(
    $env:PLAYWRIGHT_GO_NPM_REGISTRY,
    'https://registry.npmjs.org'
)
$npmRegistry = $npmRegistry.TrimEnd('/')
$nodeMirror = Get-FirstNonEmpty @(
    $env:NODE_MIRROR,
    'https://nodejs.org/dist'
)
$nodeMirror = $nodeMirror.TrimEnd('/')
$downloadHost = Get-FirstNonEmpty @($env:PLAYWRIGHT_DOWNLOAD_HOST)
if ($null -ne $downloadHost) { $downloadHost = $downloadHost.TrimEnd('/') }

Assert-HttpsUrl -Url $npmRegistry -Label 'PLAYWRIGHT_GO_NPM_REGISTRY'
Assert-HttpsUrl -Url $nodeMirror -Label 'NODE_MIRROR'
if (-not [string]::IsNullOrWhiteSpace($downloadHost)) { Assert-HttpsUrl -Url $downloadHost -Label 'PLAYWRIGHT_DOWNLOAD_HOST' }

$tempRoot = New-TempDirectory
try {
    # playwright-core-1.61.1.tgz -> driver/package
    $coreName = "playwright-core-$PlaywrightVersion.tgz"
    $coreKey = "artifacts/$coreName"
    $coreArchive = Join-Path $tempRoot $coreName
    $coreLocal = Join-Path $artifactsDir $coreName
    $coreSource = "$npmRegistry/playwright-core/-/$coreName"
    Invoke-DownloadOrCopy -Destination $coreArchive -SourceUrl $coreSource -LocalArtifact $coreLocal
    Assert-Checksum -Path $coreArchive -ArtifactKey $coreKey -Sha256Sums $sha256Sums

    $coreStage = Join-Path $tempRoot 'core-stage'
    Safe-Expand-TarGz -Archive $coreArchive -Destination $coreStage
    if (-not (Test-Path -LiteralPath (Join-Path $coreStage 'package\cli.js'))) { Fail 'playwright-core archive did not contain package\cli.js' }
    [void][IO.Directory]::CreateDirectory($driverDir)
    $packageOut = Join-Path $tempRoot 'package-out'
    [void][IO.Directory]::CreateDirectory($packageOut)
    Copy-Item -Path (Join-Path $coreStage 'package\*') -Destination $packageOut -Recurse -Force
    $packageDest = Join-Path $driverDir 'package'
    if (Test-Path -LiteralPath $packageDest) { Remove-Item -LiteralPath $packageDest -Recurse -Force }
    Move-Item -LiteralPath $packageOut -Destination $packageDest -Force

    # Node v24.18.0 win-x64.zip -> driver/node.exe
    $nodeName = "node-v$NodeVersion-win-x64.zip"
    $nodeKey = "artifacts/node/$nodeName"
    $nodeArchive = Join-Path $tempRoot $nodeName
    $nodeLocal = Join-Path $artifactsDir "node\$nodeName"
    $nodeSource = "$nodeMirror/v$NodeVersion/$nodeName"
    Invoke-DownloadOrCopy -Destination $nodeArchive -SourceUrl $nodeSource -LocalArtifact $nodeLocal
    Assert-Checksum -Path $nodeArchive -ArtifactKey $nodeKey -Sha256Sums $sha256Sums

    $nodeStage = Join-Path $tempRoot 'node-stage'
    Safe-Expand-Zip -Archive $nodeArchive -Destination $nodeStage
    $nodeExe = Get-ChildItem -LiteralPath $nodeStage -Recurse -Filter node.exe | Select-Object -First 1
    if ($null -eq $nodeExe) { Fail 'Node archive did not contain node.exe' }
    Copy-Item -LiteralPath $nodeExe.FullName -Destination (Join-Path $driverDir 'node.exe') -Force

    # Chromium + headless shell + ffmpeg under PLAYWRIGHT_ASSETS_HOME/ms-playwright
    $browserSpecs = @(
        @{ Name = 'chromium'; Dir = 'chromium-1228'; Platform = 'win64'; Artifact = 'chrome-win64.zip'; SourceRel = 'chromium-1228/win64/chrome-win64.zip'; Official = "https://cdn.playwright.dev/builds/cft/$ChromiumVersion/win64/chrome-win64.zip" },
        @{ Name = 'chromium-headless-shell'; Dir = 'chromium_headless_shell-1228'; Platform = 'win64'; Artifact = 'chrome-headless-shell-win64.zip'; SourceRel = 'chromium_headless_shell-1228/win64/chrome-headless-shell-win64.zip'; Official = "https://cdn.playwright.dev/builds/cft/$ChromiumVersion/win64/chrome-headless-shell-win64.zip" },
        @{ Name = 'ffmpeg'; Dir = 'ffmpeg-1011'; Platform = $null; Artifact = 'ffmpeg-win64.zip'; SourceRel = 'ffmpeg-1011/ffmpeg-win64.zip'; Official = 'https://cdn.playwright.dev/dbazure/download/playwright/builds/ffmpeg/1011/ffmpeg-win64.zip' }
    )

    foreach ($spec in $browserSpecs) {
        $artifactName = $spec.Artifact
        $sourceRel = $spec.SourceRel
        $artifactKey = "artifacts/browsers/$sourceRel"
        $archive = Join-Path $tempRoot $artifactName
        $localArtifact = Join-Path $artifactsDir "browsers\$($sourceRel.Replace('/', '\'))"
        if (-not [string]::IsNullOrWhiteSpace($downloadHost)) {
            $sourceUrl = "$downloadHost/$sourceRel"
        } else {
            $sourceUrl = $spec.Official
        }

        Invoke-DownloadOrCopy -Destination $archive -SourceUrl $sourceUrl -LocalArtifact $localArtifact
        Assert-Checksum -Path $archive -ArtifactKey $artifactKey -Sha256Sums $sha256Sums

        $stage = Join-Path $tempRoot ("stage-" + $spec.Dir)
        Safe-Expand-Zip -Archive $archive -Destination $stage
        $outputDir = Join-Path $browserRoot $spec.Dir
        if (Test-Path -LiteralPath $outputDir) { Remove-Item -LiteralPath $outputDir -Recurse -Force }
        [void][IO.Directory]::CreateDirectory($outputDir)
        Copy-Item -Path (Join-Path $stage '*') -Destination $outputDir -Recurse -Force
    }

    [void][IO.Directory]::CreateDirectory((Join-Path $browserRoot '.links'))
} finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Output "Playwright $PlaywrightVersion provisioned in $driverDir"
Write-Output "Chromium cache provisioned in $browserRoot"
Write-Output "Node $NodeVersion provisioned as $driverDir\node.exe"
