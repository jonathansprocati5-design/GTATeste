# Tuned launcher for Intel Xeon E5-2680 v4 (14C/28T Broadwell-EP) + 32 GB RAM + NVIDIA RTX 5060 8 GB.
#
# Why these settings:
# - Series S profile (1080p class) keeps VRAM inside 8 GB so textures/RTs do not spill over PCIe 3.0 x8.
# - 4 whole physical cores reserved with empty SMT siblings for the layer's frame-critical threads (`VICTORY_OWN_CORES=4`),
#   leaving 10 full cores / 20 threads for the title and helpers.
# - 32 MiB packed texture blocks (`VICTORY_TEXTURE_BLOCK_MB=32`, `VICTORY_POOL_PACK=1`) + 640 MiB VRAM heap windows
#   (`VICTORY_CARD_WINDOWS_MB=640`) cut VRAM fragmentation and move shader allocator reads off PCIe 3.0 x8.
# - Capped DirectStorage workers (`VICTORY_DSTORAGE_WORKERS=10`) keep streaming from thrashing L3 cache / DDR4.
# - Tighter per-frame texture upload cap (`VICTORY_TEXSPK_PASS_MS=6`) smooths frame pacing on Broadwell cores.
#
# Examples:
#   .\scripts\play-xeon-rtx5060.ps1 -Exe 'D:\MyDump\game_scarlett_master.exe'
#   .\scripts\play-xeon-rtx5060.ps1 -Exe 'D:\MyDump' -Dlss balanced
#   .\scripts\play-xeon-rtx5060.ps1 -Exe 'D:\MyDump' -Dlss performance -FrameGen -MultiFrameGen 2
#   .\scripts\play-xeon-rtx5060.ps1 -Exe 'D:\MyDump' -WaterFast
#   .\scripts\play-xeon-rtx5060.ps1 -Exe 'D:\MyDump' -PrepareOnly
param(
    [Parameter(Mandatory)][string]$Exe,
    [ValidateSet('dist', 'release', 'diag')][string]$Build = 'release',
    [ValidateSet('off', 'dlaa', 'quality', 'balanced', 'performance')][string]$Dlss = 'performance',
    [switch]$FrameGen,
    [ValidateSet(2, 3, 4)][int]$MultiFrameGen = 2,
    [ValidateRange(0, 1000)][int]$Fps = 0,
    [switch]$WaterFast,
    [switch]$PrepareOnly,
    [switch]$NoPrepare,
    [hashtable]$More = @{}
)
$ErrorActionPreference = 'Stop'
$repo = if ((Split-Path -Leaf $PSScriptRoot) -ieq 'scripts') { Split-Path $PSScriptRoot -Parent } else { $PSScriptRoot }

$leaveOut = '02384a60fda6f2d0,731a39171b568298'
if ($WaterFast) { $leaveOut += ',5dc3b25986622949,6f225b641c5b0708' }

$settings = @{
    # Submission, relay, and copy machinery
    VICTORY_THIN = '1'; VICTORY_JOIN_PARTS = '8'; VICTORY_RELAY = '2'; VICTORY_RELAY_COPY = '1'; VICTORY_WIDE_BACK = '1'
    VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_JOIN_COPIES = '1'; VICTORY_CARD_STEPS = '2'; VICTORY_CARD_AWAKE = '1'
    VICTORY_CARD_BUFFERS_MIN_KB = '64'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_INDIRECT_BATCH = '2'
    VICTORY_UPLOAD_AHEAD = '1'; VICTORY_SHOW_AFTER = '1'; VICTORY_MAP_THREADS = '1'
    VICTORY_WC_NO_BACK = '1'; VICTORY_WC_NO_BACK_MIN_KB = '1024'
    VICTORY_SOFT_VIEWS = 'copies'
    # 8 GB VRAM texture pool & heap windows tuned for RTX 5060 8 GB on PCIe 3.0 x8
    VICTORY_TEXTURE_POOL = '1'; VICTORY_TEXTURE_BLOCK_MB = '32'; VICTORY_POOL_PACK = '1'
    VICTORY_RIPE_BLOCKS = '0'; VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_TEXTURE_CATCHUP = '0'
    VICTORY_TEXTURE_STAGE_MS = '12'; VICTORY_LEVELS_ON_DEMAND = '0'
    VICTORY_PRELUDE_UPLOADS = '1'; VICTORY_SHOW_NEW_LATER = '1'; VICTORY_POOL_SMALL = '0'; VICTORY_TABLED_REREAD = '1'
    VICTORY_QUEUE_HOST_TEXTURES = '0'; VICTORY_CARD_WINDOWS_MB = '640'
    # Tighter per-frame texture upload cap for Broadwell + awake helpers during submission
    VICTORY_TEXSPK_PASS_MS = '6'; VICTORY_PASSES_HOT = '1'
    # Xeon E5-2680 v4 (14C/28T): 4 dedicated physical cores with idle SMT siblings for frame threads,
    # balanced copy/land workers for quad-channel DDR4, capped DStorage to protect 35 MB L3 cache.
    VICTORY_OWN_CORES = '4'; VICTORY_WIDE_THREADS = '8'; VICTORY_LAND_THREADS = '6'; VICTORY_UNDER_THREADS = '8'
    VICTORY_DSTORAGE_WORKERS = '10'; VICTORY_DSTORAGE_PRIORITY = '-1'
    # Split submission, unlocked write faults, hot-guard rest, fine descriptor sync
    VICTORY_SUBMIT_SPLIT = '1'; VICTORY_ASK_FIRST = '1'; VICTORY_OFF_LINE = '1'
    VICTORY_FAULT_UNLOCKED = '1'; VICTORY_STORE_BESIDE = '1'; VICTORY_GUARD_HOT = '50'
    VICTORY_HEAP_SYNC_FIRST = '1'; VICTORY_SYNC_IN_PLACE = '1'; VICTORY_SPANS_QUICK = '1'; VICTORY_SYNC_FINE = '1'
    VICTORY_HEAP_SYNC_AT_SUBMIT = '1'; VICTORY_HELPER_PRIORITY = '1'
    # Ambient & shader switches
    VICTORY_AMBIENT = '0.8'; VICTORY_AMBIENT_AIR = '1.5'; VICTORY_AMBIENT_SPECULAR = '1'
    VICTORY_EARLY_DEPTH = '1'; VICTORY_LEAVE_OUT = $leaveOut; VICTORY_PIPELINE_BOOK = '1'
}

if ($Dlss -ne 'off') {
    $candidates = @(
        $env:VICTORY_STREAMLINE_DIR,
        (Join-Path $repo 'streamline'),
        (Join-Path $repo 'streamline\bin\x64'),
        'C:\dev\sdk\streamline-sdk-v2.14.16\bin\x64'
    ) | Where-Object { $_ -and (Test-Path (Join-Path $_ 'sl.interposer.dll')) }
    if ($candidates.Count -gt 0) {
        $settings.VICTORY_DLSS = '1'
        $settings.VICTORY_DLSS_MODE = $Dlss
        $settings.VICTORY_STREAMLINE_DIR = $candidates[0]
        if ($FrameGen) {
            $settings.VICTORY_FRAMEGEN = '1'
            if ($MultiFrameGen -gt 2) { $settings.VICTORY_FRAMEGEN_FRAMES = [string]$MultiFrameGen }
        }
    } else {
        Write-Host 'NVIDIA Streamline SDK not found (set VICTORY_STREAMLINE_DIR or place streamline\ beside Foxhound): running without DLSS.'
    }
}
if ($Fps -gt 0) { $settings.VICTORY_FRAME_INTERVAL_US = [string][int][math]::Round(1000000 / $Fps) }
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

# Locate victory.exe (packaged folder, dist build, or release/diag build).
$exeCandidates = @(
    (Join-Path $repo 'victory.exe'),
    (Join-Path $repo 'target\foxhound-windows-x64\victory.exe'),
    (Join-Path $repo 'target\dist\dist\victory.exe'),
    (Join-Path $repo "target\$Build\victory.exe"),
    (Join-Path $repo 'target\release\victory.exe')
)
if ($Build -eq 'diag') {
    $exeCandidates = @((Join-Path $repo 'victory-diag.exe'), (Join-Path $repo 'target\diag\victory.exe')) + $exeCandidates
}
$victory = $exeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $victory) { throw "No victory.exe found. Run .\scripts\build-launcher.ps1 -Package or cargo build --release --locked -p victory." }

if (-not (Test-Path -LiteralPath $Exe)) { throw "No $Exe." }
if (Test-Path -LiteralPath $Exe -PathType Container) {
    $found = @(Get-ChildItem -LiteralPath $Exe -Filter *.exe -File)
    if ($found.Count -gt 1) { $found = @($found | Where-Object Name -like 'game*') }
    if ($found.Count -ne 1) { throw "$Exe is a folder without one clear executable: give the title's .exe." }
    $Exe = $found[0].FullName
}

$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR', 'VICTORY_STREAMLINE_DIR'
Get-ChildItem Env:VICTORY_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$logs = Join-Path $env:LOCALAPPDATA 'victory\logs'
New-Item -ItemType Directory -Force $logs | Out-Null

if (-not $NoPrepare) {
    $env:VICTORY_HOST_WAVE = '32'
    Push-Location $repo
    try {
        $exeInfo = Get-Item $victory
        $stamp = "$($exeInfo.Length) $($exeInfo.LastWriteTimeUtc.Ticks) 32 " + (
            ($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '
        )
        $stampFile = Join-Path $env:LOCALAPPDATA "victory\prepared-xeon-rtx5060-$Build.txt"
        if ((Get-Content $stampFile -Raw -ErrorAction SilentlyContinue) -ne $stamp) {
            Write-Host 'Translating shaders for RTX 5060 (wave32) on Xeon E5-2680 v4 (once per build)...'
            & $victory shaders (Split-Path -Parent $Exe) 2>&1 | ForEach-Object {
                $l = "$_"
                if ($l -match '^\d+ shaders in the cache') { Write-Host "  $l" }
                elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l }
            } | Select-Object -Last 3
            if ($LASTEXITCODE -eq 0) { [IO.File]::WriteAllText($stampFile, $stamp) }
        }
        Write-Host 'Warming compiled pipelines...'
        & $victory warm 2>&1 | ForEach-Object {
            $l = "$_"
            if ($l -match '^\d+ of \d+') { Write-Host "  $l" }
            elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l }
        } | Select-Object -Last 2
    } finally {
        Pop-Location
        Remove-Item Env:VICTORY_HOST_WAVE -ErrorAction SilentlyContinue
    }
}
if ($PrepareOnly) { return }

$log = Join-Path $logs ('foxhound-xeon-rtx5060-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false))
$writer.AutoFlush = $true
$writer.WriteLine("# console=series-s profile=xeon-e5-2680v4-rtx5060-8gb exe=$victory switches: " + (
    ($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '
))
Write-Host "Using: $victory"
Write-Host "Log:   $log"
Push-Location $repo
try {
    & $victory run $Exe --console series-s --execute 2>&1 | ForEach-Object {
        $line = "$_"
        $writer.WriteLine($line)
        $line
    }
} finally {
    Pop-Location
    $writer.Dispose()
}
