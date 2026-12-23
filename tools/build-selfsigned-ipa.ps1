#Requires -Version 5.1
<#
.SYNOPSIS
  Build an unsigned SelfSigned IPA for HQMY natively on Windows using xcross (for SideStore re-signing).
#>
[CmdletBinding()]
param(
  [switch]$Clean,
  [switch]$StripPlugins,
  [switch]$NoStrip,
  [switch]$Fast,
  [switch]$SkipBuild,
  [switch]$VerboseBuild,
  [int]$HeartbeatSeconds = 15,
  [string]$XcrossRoot = 'D:\xcross-env',
  [string]$ScoopRoot = 'D:\Software\Scoop'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $repoRoot 'build\xcross-ios'
$appPath = Join-Path $outDir 'mtsk.app'
$rawIpaPath = Join-Path $outDir 'mtsk.ipa'
$intermediatesDir = Join-Path $outDir 'intermediates'

# Keep all xcross config, cache, SwiftPM checkouts, and temp files off C: drive.
$env:XCROSS_CONFIG = Join-Path $XcrossRoot 'config\config.yaml'
$env:XCROSS_CACHE_DIR = Join-Path $XcrossRoot 'cache'
$env:TEMP = Join-Path $XcrossRoot 'tmp'
$env:TMP = Join-Path $XcrossRoot 'tmp'
$env:XCROSS_NO_UPDATE_CHECK = '1'
New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null

$swiftRoot = Get-ChildItem (Join-Path $ScoopRoot 'apps\swift') -Directory -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -ne 'current' } |
  Sort-Object Name -Descending |
  Select-Object -First 1
if ($swiftRoot) {
  $winSdk = Join-Path $swiftRoot.FullName 'Platforms\Windows.platform\Developer\SDKs\Windows.sdk'
  if (Test-Path $winSdk) { $env:SDKROOT = $winSdk }
}

$prependBins = @(
  (Join-Path $XcrossRoot 'xcross\bin'),
  $(if ($swiftRoot) { Join-Path $swiftRoot.FullName 'Toolchains\usr\bin' }),
  $(if ($swiftRoot) { Join-Path $swiftRoot.FullName 'Runtimes\usr\bin' }),
  (Join-Path $ScoopRoot 'apps\llvm\current\bin'),
  (Join-Path $ScoopRoot 'shims')
) | Where-Object { $_ -and (Test-Path $_) }

$env:Path = ((@($prependBins) + ($env:Path -split ';')) | Where-Object { $_ } | Select-Object -Unique) -join ';'

foreach ($cmd in 'xcross', 'python', 'git') {
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
    throw "Required command '$cmd' not found on PATH."
  }
}
$llvmStripExe = $null
if (-not $NoStrip) {
  $llvmStripCmd = Get-Command 'llvm-strip' -ErrorAction SilentlyContinue
  if (-not $llvmStripCmd) { throw "Required command 'llvm-strip' not found on PATH (pass -NoStrip to skip)." }
  $llvmStripExe = $llvmStripCmd.Source
}

function Get-ExpectedSwiftObjCount {
  param([string]$ObjRoot, [string]$RepoRoot)
  $targetsDir = Join-Path $ObjRoot 'targets'
  $sum = 0
  if (Test-Path -LiteralPath $targetsDir) {
    Get-ChildItem -LiteralPath $targetsDir -Recurse -Filter '*-output-file-map.json' -ErrorAction SilentlyContinue | ForEach-Object {
      try {
        $json = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        $sum += @($json.PSObject.Properties).Count
      } catch {}
    }
  }
  if ($sum -gt 0) { return $sum }
  $fallback = @(Get-ChildItem (Join-Path $RepoRoot 'mtsk'), (Join-Path $RepoRoot 'mtskWidgets'), (Join-Path $RepoRoot 'WidgetShared') -Recurse -Filter '*.swift' -ErrorAction SilentlyContinue).Count
  return [math]::Max(1, $fallback)
}

function Format-BuildProgressBar {
  param([double]$Percent, [int]$Width = 20)
  $clamped = [math]::Max(0.0, [math]::Min(100.0, $Percent))
  $filled = [int][math]::Floor($clamped * $Width / 100.0)
  return '[' + ('#' * $filled) + ('-' * ($Width - $filled)) + ']'
}

function Invoke-XcrossWithHeartbeat {
  param(
    [string[]]$BuildArgs,
    [string]$LogPath,
    [string]$ObjRoot,
    [string]$RepoRoot,
    [int]$IntervalSeconds,
    [bool]$VerboseOutput
  )

  if (Test-Path $LogPath) { Remove-Item -LiteralPath $LogPath -Force }
  New-Item -ItemType File -Path $LogPath -Force | Out-Null

  $quotedArgs = ($BuildArgs | ForEach-Object {
    if ($_ -match '\s|"') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
  }) -join ' '
  $cmdLine = "xcross $quotedArgs > `"$LogPath`" 2>&1"

  $buildStartTime = [DateTime]::Now
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'cmd.exe'
  $psi.Arguments = "/d /c $cmdLine"
  $psi.WorkingDirectory = $RepoRoot
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $proc = [System.Diagnostics.Process]::Start($psi)
  $buildSw = [Diagnostics.Stopwatch]::StartNew()
  $lastBeat = [TimeSpan]::Zero
  $totalObjs = Get-ExpectedSwiftObjCount -ObjRoot $ObjRoot -RepoRoot $RepoRoot
  $state = @{
    Offset          = [long]0
    StageIdx        = 1
    Stage           = '[1/6] 检查/编译 SPM 依赖'
    FirstObjElapsed = $null
  }
  if (-not $VerboseOutput) {
    Write-Host "  --> $($state.Stage)"
  }
  $utf8 = New-Object System.Text.UTF8Encoding $false

  $drainLog = {
    if (-not (Test-Path $LogPath)) { return }
    $fs = [System.IO.File]::Open($LogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      if ($fs.Length -le $state.Offset) { return }
      [void]$fs.Seek($state.Offset, [System.IO.SeekOrigin]::Begin)
      $len = [int]($fs.Length - $state.Offset)
      $buf = New-Object byte[] $len
      $read = $fs.Read($buf, 0, $len)
      $state.Offset += $read
      if ($read -le 0) { return }
      $text = $utf8.GetString($buf, 0, $read)
      foreach ($rawLine in ($text -split "`r?`n")) {
        $line = $rawLine.TrimEnd()
        if (-not $line) { continue }
        $t = $line.Trim()

        $nextIdx = $state.StageIdx
        $nextStage = $state.Stage
        if ($t -match '^\[swift package resolve\]|^\[module warm-up\]|^\[swift build plan|^\[swift build\]') {
          if ($nextIdx -lt 1) { $nextIdx = 1; $nextStage = '[1/6] 检查/编译 SPM 依赖' }
        } elseif ($t -match '^Compiling Swift sources for mtskWidgets:') {
          if ($nextIdx -lt 2) { $nextIdx = 2; $nextStage = '[2/6] 编译 Widget (mtskWidgets)' }
        } elseif ($t -match '^Compiling Swift sources for mtsk:') {
          if ($nextIdx -lt 3) { $nextIdx = 3; $nextStage = '[3/6] 编译主 App (mtsk Swift)' }
        } elseif ($t -match '^clang:.*MTSKObjCExceptionGuard|^swiftc:.*swiftc-link-') {
          if ($nextIdx -lt 4) { $nextIdx = 4; $nextStage = '[4/6] 编译 ObjC & 链接主二进制' }
        } elseif ($t -match '^app icon:|^Assets\.car:|^embedded entitlements|^Wrote unsigned') {
          if ($nextIdx -lt 5) { $nextIdx = 5; $nextStage = '[5/6] 编译资源 Assets.car & 打包 IPA' }
        }

        if ($nextIdx -gt $state.StageIdx) {
          $state.StageIdx = $nextIdx
          $state.Stage = $nextStage
          if (-not $VerboseOutput) {
            Write-Host "  --> $nextStage"
          }
        }

        if ($VerboseOutput -or $t -match '^(Assets\.car:|Wrote unsigned|embedded entitlements|.+:\d+:\d+: (?:error|fatal error):)') {
          Write-Host "  $line"
        }
      }
    } finally {
      $fs.Dispose()
    }
  }

  try {
    while (-not $proc.HasExited) {
      Start-Sleep -Milliseconds 500
      & $drainLog

      if ($IntervalSeconds -gt 0 -and ($buildSw.Elapsed - $lastBeat).TotalSeconds -ge $IntervalSeconds) {
        $lastBeat = $buildSw.Elapsed
        $mapObjs = Get-ExpectedSwiftObjCount -ObjRoot $ObjRoot -RepoRoot $RepoRoot
        if ($mapObjs -gt $totalObjs) { $totalObjs = $mapObjs }

        $doneObjs = if (Test-Path $ObjRoot) {
          @(Get-ChildItem $ObjRoot -Recurse -Filter 'swift_*.o' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $buildStartTime }).Count
        } else { 0 }
        if ($doneObjs -gt 0 -and $null -eq $state.FirstObjElapsed) {
          $state.FirstObjElapsed = $buildSw.Elapsed.TotalSeconds
        }

        $pct = switch ($state.StageIdx) {
          1 { 5.0 }
          2 { 8.0 + 82.0 * [math]::Min(1.0, $doneObjs / [double][math]::Max(1, $totalObjs)) }
          3 { 8.0 + 82.0 * [math]::Min(1.0, $doneObjs / [double][math]::Max(1, $totalObjs)) }
          4 { 92.0 }
          5 { 96.0 }
          default { 96.0 }
        }
        $bar = Format-BuildProgressBar -Percent $pct

        $etaText = ''
        if ($state.StageIdx -le 3 -and $doneObjs -ge 10 -and $doneObjs -lt $totalObjs -and $null -ne $state.FirstObjElapsed) {
          $compileElapsed = [math]::Max(1.0, $buildSw.Elapsed.TotalSeconds - [double]$state.FirstObjElapsed)
          $etaSec = ($totalObjs - $doneObjs) * $compileElapsed / [double]$doneObjs
          $etaSpan = [TimeSpan]::FromSeconds([math]::Round($etaSec))
          $etaFmt = if ($etaSpan.TotalHours -ge 1) { $etaSpan.ToString('hh\:mm\:ss') } else { $etaSpan.ToString('mm\:ss') }
          $etaText = " ETA ~$etaFmt"
        }

        $workers = @(Get-Process -Name 'swift-frontend', 'ld64.lld', 'clang', 'clang++' -ErrorAction SilentlyContinue)
        if ($workers.Count -gt 0) {
          $ramGb = (($workers | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1GB
          $breakdown = ($workers | Group-Object ProcessName | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join ', '
          $procInfo = "$breakdown, RAM $("{0:N2}" -f $ramGb) GB"
        } else {
          $procInfo = 'driver / packaging'
        }

        $elapsedStr = $buildSw.Elapsed.ToString('hh\:mm\:ss')
        Write-Host ("[HEARTBEAT {0}] {1} {2,5:N1}% ({3}/{4}){5} | {6} | {7}" -f $elapsedStr, $bar, $pct, $doneObjs, $totalObjs, $etaText, $procInfo, $state.Stage) -ForegroundColor Cyan
      }
    }

    $proc.WaitForExit()
    & $drainLog
    $buildSw.Stop()
    $exitCode = $proc.ExitCode
    $proc.Dispose()
    if ($exitCode -ne 0) {
      throw "xcross swift build failed (exit $exitCode). Inspect log: $LogPath"
    }
  } finally {
    # Clean temporary Swift directories spawned during this build so %TEMP% stays bounded.
    Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'TemporaryDirectory.*' -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTime -ge $buildStartTime.AddSeconds(-5) } |
      ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
  }
}

function Write-ModifiedSwiftFreshnessCheck {
  param(
    [string]$RepoRoot,
    [string]$ObjRoot
  )
  try {
    $statusLines = @(& git -C $RepoRoot -c core.quotepath=false status --porcelain -- mtsk mtskWidgets WidgetShared 2>$null)
    if ($LASTEXITCODE -ne 0) {
      Write-Host '  Freshness: [WARNING] git status failed, skipped modified Swift check.' -ForegroundColor Yellow
      return
    }
    $modifiedSwift = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $statusLines) {
      if ($line.Length -lt 4) { continue }
      $code = $line.Substring(0, 2)
      if ($code -match 'D') { continue }
      $rel = $line.Substring(3).Trim()
      if ($rel -match ' -> (.+)$') { $rel = $Matches[1].Trim() }
      $rel = $rel.Trim('"')
      if (-not $rel.EndsWith('.swift', [StringComparison]::OrdinalIgnoreCase)) { continue }
      $full = Join-Path $RepoRoot $rel
      if (Test-Path -LiteralPath $full -PathType Leaf) {
        $modifiedSwift.Add($rel)
      }
    }
    if ($modifiedSwift.Count -eq 0) {
      Write-Host '  Freshness: OK (no uncommitted Swift changes in app targets)' -ForegroundColor Green
      return
    }
    $latestObjByBase = @{}
    if (Test-Path -LiteralPath $ObjRoot) {
      Get-ChildItem -LiteralPath $ObjRoot -Recurse -Filter 'swift_*.o' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -match '^swift_\d+_(.+)\.o$') {
          $base = $Matches[1]
          $prev = $latestObjByBase[$base]
          if ($null -eq $prev -or $_.LastWriteTime -gt $prev.LastWriteTime) {
            $latestObjByBase[$base] = $_
          }
        }
      }
    }
    $stale = New-Object 'System.Collections.Generic.List[string]'
    foreach ($rel in $modifiedSwift) {
      $src = Get-Item -LiteralPath (Join-Path $RepoRoot $rel)
      $base = [System.IO.Path]::GetFileNameWithoutExtension($rel)
      $obj = $latestObjByBase[$base]
      if ($null -eq $obj) {
        $stale.Add(("    - {0} (src={1}, obj=MISSING)" -f $rel, $src.LastWriteTime.ToString('MM/dd HH:mm:ss')))
      } elseif ($obj.LastWriteTime -lt $src.LastWriteTime) {
        $stale.Add(("    - {0} (src={1}, obj={2} -> {3})" -f $rel, $src.LastWriteTime.ToString('MM/dd HH:mm:ss'), $obj.LastWriteTime.ToString('MM/dd HH:mm:ss'), $obj.Name))
      }
    }
    if ($stale.Count -eq 0) {
      Write-Host ("  Freshness: OK ({0} modified Swift file(s) compiled into this IPA)" -f $modifiedSwift.Count) -ForegroundColor Green
      return
    }
    Write-Host ''
    Write-Host ("  [WARNING] {0} modified Swift file(s) may NOT be included in this IPA:" -f $stale.Count) -ForegroundColor Yellow
    foreach ($entry in $stale) {
      Write-Host $entry -ForegroundColor Yellow
    }
    Write-Host '  Tip: Delete only the stale .o file(s) under build\xcross-ios\intermediates and re-run, or pass -Clean if needed.' -ForegroundColor Yellow
  } catch {
    Write-Host ("  Freshness: [WARNING] Could not verify modified Swift files: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
  }
}

Push-Location $repoRoot
try {
  $sw = [Diagnostics.Stopwatch]::StartNew()

  if ($Clean) {
    Write-Host '==> Cleaning xcross build output...'
    & xcross swift clean
    if ($LASTEXITCODE -ne 0) { throw "xcross swift clean failed ($LASTEXITCODE)" }
  }

  # Enforce SelfSigned channel build policy (xcross does not run Xcode Run Script phases).
  $env:CONFIGURATION = 'SelfSigned'
  $env:MTSK_BUILD_CHANNEL = 'self-signed'
  $env:MTSK_TESTFLIGHT_PRO = 'NO'
  $env:SWIFT_ACTIVE_COMPILATION_CONDITIONS = 'SELF_SIGNED_FULL_ACCESS'
  $env:OTHER_SWIFT_FLAGS = ''

  Write-Host '==> Running pre-build policy guard...'
  & python tools/premium_build_guard.py build
  if ($LASTEXITCODE -ne 0) { throw "premium_build_guard.py build failed ($LASTEXITCODE)" }

  $xcrossConfigName = if ($Fast) { 'debug' } else { 'release' }
  if (-not $SkipBuild) {
    # Always pass -v into log so stage parsing tracks real compiler transitions even without -VerboseBuild.
    $buildArgs = @(
      'swift', 'build',
      '--project', 'mtsk.xcodeproj',
      '--scheme', 'mtsk-SelfSigned',
      '--configuration', $xcrossConfigName,
      '--ipa',
      '-v'
    )

    $logPath = Join-Path $env:TEMP 'hqmy-xcross-build.log'
    Write-Host "==> Building unsigned mtsk-SelfSigned IPA ($xcrossConfigName, heartbeat=${HeartbeatSeconds}s)..."
    Invoke-XcrossWithHeartbeat -BuildArgs $buildArgs -LogPath $logPath -ObjRoot $intermediatesDir -RepoRoot $repoRoot -IntervalSeconds $HeartbeatSeconds -VerboseOutput ([bool]$VerboseBuild)
  }

  if (-not (Test-Path $appPath)) { throw "Expected app bundle not found: $appPath" }

  Write-Host '  --> [6/6] 裁剪符号 & 合规校验'
  if (-not $NoStrip) {
    Write-Host '==> Stripping local debug symbols with llvm-strip -x...'
    $stripTargets = @(
      (Join-Path $appPath 'mtsk'),
      (Join-Path $appPath 'Frameworks\XcrossXcodeDeps.framework\XcrossXcodeDeps'),
      (Join-Path $appPath 'PlugIns\mtskWidgets.appex\mtskWidgets')
    )
    foreach ($dylib in (Get-ChildItem (Join-Path $appPath 'Frameworks') -Filter '*.dylib' -File -ErrorAction SilentlyContinue)) {
      $stripTargets += $dylib.FullName
    }
    foreach ($binPath in $stripTargets) {
      if (-not (Test-Path -LiteralPath $binPath)) { continue }
      $before = (Get-Item -LiteralPath $binPath).Length
      & $llvmStripExe -x $binPath
      if ($LASTEXITCODE -ne 0) { throw "llvm-strip -x failed on $binPath ($LASTEXITCODE)" }
      $after = (Get-Item -LiteralPath $binPath).Length
      Write-Host ("  {0}: {1:N2} MB -> {2:N2} MB" -f (Split-Path $binPath -Leaf), ($before / 1MB), ($after / 1MB))
    }
  }

  Write-Host '==> Verifying built app bundle against self-signed policy...'
  & python tools/premium_build_guard.py archive $appPath --channel self-signed
  if ($LASTEXITCODE -ne 0) { throw "premium_build_guard.py archive failed ($LASTEXITCODE)" }

  $shortSha = (& git rev-parse --short=7 HEAD 2>$null | Out-String).Trim()
  if (-not $shortSha) { $shortSha = 'nogit' }

  $metaJson = & python -c "import json, plistlib; info=plistlib.load(open(r'$appPath\Info.plist','rb')); print(json.dumps({'ver':info['CFBundleShortVersionString'],'build':info['CFBundleVersion']}))"
  if ($LASTEXITCODE -ne 0) { throw 'Failed to read Info.plist metadata' }
  $meta = $metaJson | ConvertFrom-Json

  $tags = @()
  if ($Fast) { $tags += 'fast' }
  if ($NoStrip) { $tags += 'nostrip' }
  if ($StripPlugins) { $tags += 'no-widgets' }
  $suffix = if ($tags.Count -gt 0) { '-' + ($tags -join '-') } else { '' }
  $finalIpaName = "mtsk-SelfSigned-v$($meta.ver)($($meta.build))-$shortSha$suffix.ipa"
  $finalIpaPath = Join-Path $outDir $finalIpaName

  if ((-not $NoStrip) -or $StripPlugins) {
    $stripFlagPy = if ($StripPlugins) { 'True' } else { 'False' }
    Write-Host "==> Packaging final IPA ($(if ($StripPlugins) { 'without PlugIns' } else { 'with PlugIns' }))..."
    & python -c @"
import datetime, os, struct, zipfile
from pathlib import Path

app_root = Path(r'$appPath')
out_ipa = Path(r'$finalIpaPath')
tmp_ipa = out_ipa.with_suffix('.ipa.tmp')
strip_plugins = $stripFlagPy

def zip_mtime(p: Path):
    dt = datetime.datetime.fromtimestamp(p.stat().st_mtime)
    if dt.year < 1980:
        return (1980, 1, 1, 0, 0, 0)
    return (dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second)

def is_macho(p: Path) -> bool:
    try:
        with p.open('rb') as f:
            head = f.read(4)
        if len(head) < 4:
            return False
        magic = struct.unpack('<I', head)[0]
        return magic in (0xFEEDFACF, 0xFEEDFACE, 0xCAFEBABE, 0xBEBAFECA)
    except OSError:
        return False

def add_dir(zf: zipfile.ZipFile, arcdir: str, dt_tuple):
    if not arcdir.endswith('/'):
        arcdir += '/'
    zi = zipfile.ZipInfo(arcdir, date_time=dt_tuple)
    zi.create_system = 3
    zi.compress_type = zipfile.ZIP_STORED
    zi.external_attr = (0o040755 << 16) | 0x10
    zf.writestr(zi, b'')

app_dt = zip_mtime(app_root)
if tmp_ipa.exists():
    tmp_ipa.unlink()

with zipfile.ZipFile(tmp_ipa, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
    add_dir(zf, 'Payload/', app_dt)
    add_dir(zf, 'Payload/mtsk.app/', app_dt)
    for path in sorted(app_root.rglob('*')):
        rel = path.relative_to(app_root)
        if strip_plugins and rel.parts and rel.parts[0] == 'PlugIns':
            continue
        arcname = 'Payload/mtsk.app/' + rel.as_posix()
        dt = zip_mtime(path)
        if path.is_dir():
            add_dir(zf, arcname + '/', dt)
            continue
        zi = zipfile.ZipInfo(arcname, date_time=dt)
        zi.create_system = 3
        zi.compress_type = zipfile.ZIP_DEFLATED
        is_exec = path.suffix == '.dylib' or (path.suffix == '' and is_macho(path))
        mode = 0o755 if is_exec else 0o644
        zi.external_attr = (0o100000 | mode) << 16
        zf.writestr(zi, path.read_bytes())

with zipfile.ZipFile(tmp_ipa, 'r') as zf:
    bad = zf.testzip()
    if bad is not None:
        raise RuntimeError(f'Corrupt zip entry: {bad}')

os.replace(tmp_ipa, out_ipa)
"@
    if ($LASTEXITCODE -ne 0) { throw 'Failed to package final IPA' }
    if (-not $StripPlugins) {
      Copy-Item -LiteralPath $finalIpaPath -Destination $rawIpaPath -Force
    }
  } else {
    if (-not (Test-Path $rawIpaPath)) { throw "Expected IPA not found: $rawIpaPath" }
    Copy-Item -LiteralPath $rawIpaPath -Destination $finalIpaPath -Force
  }

  $sw.Stop()
  $item = Get-Item -LiteralPath $finalIpaPath
  $sha256 = (Get-FileHash -LiteralPath $finalIpaPath -Algorithm SHA256).Hash.ToLowerInvariant()
  Write-Host ''
  Write-Host '=== HQMY Windows SelfSigned IPA Summary ===' -ForegroundColor Green
  Write-Host "  IPA Path : $finalIpaPath"
  Write-Host "  Version  : $($meta.ver) ($($meta.build)) | SHA: $shortSha"
  Write-Host "  Config   : $xcrossConfigName | Strip: $(if ($NoStrip) { 'no' } else { 'llvm-strip -x' }) | Variant: $(if ($StripPlugins) { 'no-widgets' } else { 'with-widgets' })"
  Write-Host ("  Size     : {0:N2} MB ({1} bytes)" -f ($item.Length / 1MB), $item.Length)
  Write-Host "  SHA-256  : $sha256"
  Write-Host "  Elapsed  : $($sw.Elapsed.ToString('hh\:mm\:ss'))"
  Write-ModifiedSwiftFreshnessCheck -RepoRoot $repoRoot -ObjRoot $intermediatesDir
} finally {
  Pop-Location
}
