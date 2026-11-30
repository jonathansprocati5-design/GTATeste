# Tuned GTA VI launcher for RTX 5060 8 GB + 32 GB RAM + Intel Xeon E5-2680 v4 (14c/28t, Broadwell, PCIe 3.0 x8).
# PLAY_RTX5060_XEON.cmd runs this.
#
# Key optimizations applied for this hardware:
#   - 8 GB VRAM + 32 GB RAM:
#       VICTORY_RESIDENCY_PRIORITY=1  keeps RTs/DS/UAVs resident in VRAM ahead of streamed textures
#       VICTORY_SPARE_SCALE=1         prevents hoarding up to 4 GiB of idle 64 MiB texture blocks
#       VICTORY_WINDOW_KB=1024 + VICTORY_WINDOW_TAILS=1  cuts window footprint (~3.4 -> ~2.6 GB) and PCIe traffic
#       VICTORY_TEXTURE_SOFT_MB / VICTORY_TEXTURE_ROOM_PERCENT  sized for 8 GB VRAM with DLSS + FG
#       VICTORY_CARD_BUFFERS_MB=1024 + VICTORY_CARD_WINDOWS_MB=512  keeps hot draws in VRAM off PCIe 3.0 x8
#       VICTORY_PORT_CONSTANTS=0      avoids GPU shader reads over PCIe 3.0 x8 (set -PortConstants to A/B test)
#   - Xeon E5-2680 v4 (14c/28t, 2.4-3.3 GHz Broadwell):
#       VICTORY_SUBMIT_CORE_ALONE=1   dedicates one physical core (both SMT siblings) to victory-submit
#       VICTORY_WAIT_SPIN=300         eliminates ~2-4 ms/frame of Condvar wakeup latency on submit joins
#       VICTORY_THIN_THREADS=12 / WIDE=10 / UNDER=8 / LAND=8 / DSTORAGE=8  balanced for 14c/28t without lock thrashing
#       VICTORY_PIPELINE_LOWEST=1 / WORKERS=6  keeps background shader compiles off the title's streaming threads
#       VICTORY_LAND_SKIP=1 + VICTORY_PLACED_ORDER=1  skips duplicate PCIe readbacks and orders placed uploads
#       Process priority raised to High once victory.exe starts
param(
    [ValidateSet('1', '2', '3', '4')][string]$Mode = '1',
    [string]$GameDir = '',
    [switch]$Check,
    [switch]$PortConstants,
    [switch]$HeapHooks,
    [switch]$NoMenu
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

function Test-GameDir([string]$d) {
    if (-not $d -or -not (Test-Path -LiteralPath (Join-Path $d 'game_scarlett_master.exe'))) { return $false }
    return (Test-Path -LiteralPath (Join-Path $d 'shaders.rpf')) -or (Test-Path -LiteralPath (Join-Path $d 'MicrosoftGame.config'))
}
function Find-GameDir {
    $txt = Join-Path $repo 'game_dir.txt'
    if (Test-Path -LiteralPath $txt) {
        $d = (Get-Content -LiteralPath $txt -Encoding UTF8 -TotalCount 1).Trim().Trim('"')
        if (Test-GameDir $d) { return $d }
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem | Where-Object { $null -ne $_.Free })) {
        $cands = @(Get-ChildItem -LiteralPath $drive.Root -Directory -ErrorAction SilentlyContinue)
        $cands += @($cands | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue })
        foreach ($c in $cands) { if (Test-GameDir $c.FullName) { return $c.FullName } }
    }
    return $null
}

if (-not $GameDir) { $GameDir = Find-GameDir }
if (-not (Test-GameDir $GameDir)) {
    Write-Host 'Game folder not found. Put its full path on the first line of game_dir.txt in this folder.'
    exit 1
}
$gameExe = Join-Path $GameDir 'game_scarlett_master.exe'

switch ($Mode) {
    '1' {
        $opts = @{ Dlss = 'performance'; FrameGen = $true; FrameGenX = 2; Fps = 1000 }
        $texRoom = '72'; $texSoft = '2200'; $cardWin = '384'
        $what = 'Series X 1440p + DLSS Performance + DLSS Frame Gen 2x (RTX 5060 8 GB + Xeon E5-2680 v4)'
    }
    '2' {
        $opts = @{ SeriesS = $true; Dlss = 'quality'; FrameGen = $true; FrameGenX = 2; Fps = 1000 }
        $texRoom = '76'; $texSoft = '2600'; $cardWin = '512'
        $what = 'Series S 1080p + DLSS Quality + DLSS Frame Gen 2x (max FPS / lowest VRAM)'
    }
    '3' {
        $opts = @{ SeriesS = $true; Dlss = 'quality'; FrameGen = $true; FrameGenX = 3; Fps = 1000 }
        $texRoom = '70'; $texSoft = '2200'; $cardWin = '384'
        $what = 'Series S 1080p + DLSS Quality + DLSS MFG 3x (smoothness on 8 GB VRAM)'
    }
    '4' {
        $opts = @{ Dlss = 'performance'; Fps = 1000 }
        $texRoom = '86'; $texSoft = '3000'; $cardWin = '640'
        $what = 'Series X 1440p + DLSS Performance, no Frame Gen (lowest latency / max texture room)'
    }
}
if ($NoMenu) { $opts.NoMenu = $true }
if ($env:GTA6_FRAMEGEN_X -match '^[2-6]$' -and $opts.FrameGen) {
    $opts.FrameGenX = [int]$env:GTA6_FRAMEGEN_X
}

$more = [ordered]@{
    # Xeon E5-2680 v4 (14c/28t Broadwell) scheduling, spin-join, and worker pool sizing
    VICTORY_SUBMIT_CORE_ALONE    = '1'
    VICTORY_WAIT_SPIN            = '300'
    VICTORY_THIN_THREADS         = '12'
    VICTORY_WIDE_THREADS         = '10'
    VICTORY_UNDER_THREADS        = '8'
    VICTORY_LAND_THREADS         = '8'
    VICTORY_DSTORAGE_WORKERS     = '8'
    VICTORY_PIPELINE_LOWEST      = '1'
    VICTORY_PIPELINE_WORKERS     = '6'
    VICTORY_LAND_SKIP            = '1'
    VICTORY_PLACED_ORDER         = '1'
    # RTX 5060 8 GB VRAM + 32 GB RAM + PCIe 3.0 x8 memory tuning
    VICTORY_RESIDENCY_PRIORITY   = '1'
    VICTORY_SPARE_SCALE          = '1'
    VICTORY_WINDOW_KB            = '1024'
    VICTORY_WINDOW_TAILS         = '1'
    VICTORY_TEXTURE_ROOM_PERCENT = $texRoom
    VICTORY_TEXTURE_SOFT_MB      = $texSoft
    VICTORY_CARD_BUFFERS_MB      = '1024'
    VICTORY_CARD_WINDOWS_MB      = $cardWin
    VICTORY_PORT_CONSTANTS       = if ($PortConstants -or $env:XEON_PORT_CONSTANTS -eq '1') { '1' } else { '0' }
}
if ($HeapHooks -or $env:XEON_HEAP_HOOKS -eq '1') {
    $more.VICTORY_HEAP_HOOKS = '1'
}

$sl = Join-Path $repo 'nvidia-sdk\Streamline\bin\x64'
$victory = Join-Path $repo 'target\release\victory.exe'

if ($Check) {
    Write-Host "repo:    $repo"
    Write-Host "game:    $gameExe"
    Write-Host "mode:    $Mode ($what)"
    Write-Host "CPUs:    $([Environment]::ProcessorCount) logical processors"
    Write-Host "DLSS:    $(if (Test-Path (Join-Path $sl 'sl.interposer.dll')) { 'present' } else { 'not yet (downloaded at first start)' })"
    Write-Host "built:   $(if (Test-Path $victory) { 'yes' } else { 'no (built at first start)' })"
    Write-Host ("tuning:  " + (($more.GetEnumerator() | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))
    exit 0
}

if (Get-Process victory -ErrorAction SilentlyContinue) {
    Write-Host 'The game is already running. Close it first.'
    exit 1
}

if (-not (Test-Path (Join-Path $sl 'sl.interposer.dll'))) {
    Write-Host 'Getting NVIDIA DLSS files (about 70 MB, once) ...'
    try { & (Join-Path $PSScriptRoot 'get-nvidia-sdks.ps1') }
    catch { Write-Host "Could not get them ($($_.Exception.Message)): running without DLSS and frame generation." }
}

Write-Host "Starting GTA VI: $what"
Write-Host 'In the game: F1 settings menu, F3 stats panel. Keep this window open while playing.'
$env:VICTORY_GAME_DIR = $GameDir
$ErrorActionPreference = 'Continue'

# Raise victory.exe to High priority once it starts (keeps victory-submit ahead of background tasks).
$null = Start-Job -ArgumentList $repo -ScriptBlock {
    param($r)
    $end = (Get-Date).AddMinutes(15)
    while ((Get-Date) -lt $end) {
        $p = Get-Process victory -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$r*" }
        if ($p) { $p | ForEach-Object { $_.PriorityClass = 'High' }; break }
        Start-Sleep -Seconds 2
    }
}

$opts.More = $more
& (Join-Path $PSScriptRoot 'play-nvidia.ps1') -Exe $gameExe -Build release @opts
