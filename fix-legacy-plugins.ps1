<#
.SYNOPSIS
  Migrates OBS 32-era "legacy" plugins to the OBS 33 plugin layout so they
  stop showing as "Legado" (and keep working in future OBS versions).

.DESCRIPTION
  OBS 33 plugin locations (PluginModuleLoader_Windows.cpp):
    NEW system : C:\ProgramData\obs-studio\plugins\<Plugin>\<Plugin>.dll (+ data\)
    NEW portable: <OBS>\plugins\<Plugin>\<Plugin>.dll (+ data\)
    LEGACY (deprecated): <OBS>\obs-plugins\64bit\*.dll, <OBS>\data\obs-plugins\<Plugin>,
                         <OBS>\obs-plugins\<Plugin>\bin\64bit\*.dll,
                         C:\ProgramData\obs-studio\plugins\<Plugin>\bin\64bit\*.dll

  For each legacy plugin FOLDER the script copies the whole bin payload to
  the new location (main DLL at the folder root, helper DLLs alongside),
  copies legacy data to <Plugin>\data, backs everything up under
  %LOCALAPPDATA%\3MixReplay-backup-legacy\<timestamp>\ and renames the
  legacy DLLs to .bak-legacy so OBS loads only the new copies.

  Special case: obs-shaderfilter upstream is unmaintained (last build 2023,
  no OBS 33 build). It is renamed to .disabled (backup kept) so the
  "Erros do plugin" dialog disappears.

  Run with OBS CLOSED. Requires Administrator for ProgramData writes
  (the script self-elevates when -Apply is used).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\fix-legacy-plugins.ps1          # dry-run list
  powershell -ExecutionPolicy Bypass -File .\fix-legacy-plugins.ps1 -Apply # migrate
#>
param([switch]$Apply)

$ErrorActionPreference = "Continue"
$ObsDefault = "C:\Program Files\obs-studio"
if (-not (Test-Path "$ObsDefault\bin\64bit\obs64.exe")) { $ObsDefault = "C:\Program Files (x86)\obs-studio" }
$NewRoot = "C:\ProgramData\obs-studio\plugins"
$BackupRoot = Join-Path $env:LOCALAPPDATA "3MixReplay-backup-legacy\$(Get-Date -Format yyyyMMdd-HHmmss)"

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = [Security.Principal.WindowsPrincipal]$id
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
if ($Apply -and -not (Test-IsAdmin)) {
    Write-Host "Elevando para Administrador..." -ForegroundColor Yellow
    $arg = "-ExecutionPolicy Bypass -File `"$PSCommandPath`" -Apply"
    Start-Process powershell.exe -ArgumentList $arg -Verb RunAs -Wait
    return
}
if (Get-Process obs64 -ErrorAction SilentlyContinue) {
    Write-Host "OBS esta aberto. Feche o OBS e rode de novo." -ForegroundColor Red
    return
}
Write-Host "OBS alvo: $ObsDefault" -ForegroundColor Cyan
Write-Host "Destino novo: $NewRoot" -ForegroundColor Cyan

# Collect legacy plugin folders: each entry = @{ BinDir; FolderName; Dlls[]; DataDir }
$script:plugins = @()
function Add-PluginFolder([string]$BinDir, [string]$FolderName, [string]$DataDir) {
    if (-not (Test-Path $BinDir)) { return }
    $dlls = @(Get-ChildItem -Filter *.dll -Path $BinDir -File -ErrorAction SilentlyContinue)
    if ($dlls.Count -eq 0) { return }
    $script:plugins += [PSCustomObject]@{ BinDir = $BinDir; FolderName = $FolderName; Dlls = $dlls; DataDir = $DataDir }
}

# Layout A: C:\ProgramData\obs-studio\plugins\<Folder>\bin\64bit (legacy system)
$pdPlugins = "C:\ProgramData\obs-studio\plugins"
if (Test-Path $pdPlugins) {
    foreach ($dir in Get-ChildItem -Directory $pdPlugins) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) { Add-PluginFolder $bin $dir.Name (Join-Path $dir.FullName "data") }
    }
}
# Layout B: <OBS>\obs-plugins\<Folder>\bin\64bit (classic installer layout)
$op = Join-Path $ObsDefault "obs-plugins"
if (Test-Path $op) {
    foreach ($dir in Get-ChildItem -Directory $op -ErrorAction SilentlyContinue) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) {
            Add-PluginFolder $bin $dir.Name (Join-Path $ObsDefault "data\obs-plugins\$($dir.Name)")
        }
    }
    # Layout C: <OBS>\obs-plugins\64bit\*.dll (legacy portable, flat)
    $flat = Join-Path $op "64bit"
    if (Test-Path $flat) {
        foreach ($dll in Get-ChildItem -Filter *.dll -Path $flat -File) {
            $nm = [IO.Path]::GetFileNameWithoutExtension($dll.Name)
            Add-PluginFolder $flat $nm (Join-Path $ObsDefault "data\obs-plugins\$nm")
        }
    }
}
# Layout D: %APPDATA%\obs-studio\plugins\<Folder>\bin\64bit (legacy user)
$appPlugins = Join-Path $env:APPDATA "obs-studio\plugins"
if (Test-Path $appPlugins) {
    foreach ($dir in Get-ChildItem -Directory $appPlugins -ErrorAction SilentlyContinue) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) { Add-PluginFolder $bin $dir.Name (Join-Path $dir.FullName "data") }
    }
}

# dedupe by FolderName (first wins)
$seen = @{}
$uniq = @()
foreach ($p in $plugins) {
    if (-not $seen.ContainsKey($p.FolderName.ToLower())) { $seen[$p.FolderName.ToLower()] = $true; $uniq += $p }
}
$plugins = $uniq

if ($plugins.Count -eq 0) {
    Write-Host "Nenhum plugin legado encontrado." -ForegroundColor Green
    return
}
Write-Host "`nPlugins legados encontrados:" -ForegroundColor Yellow
foreach ($p in $plugins) {
    Write-Host "  $($p.FolderName)  ($($p.BinDir))"
}

foreach ($p in $plugins) {
    if ($p.FolderName -ieq "3mix-replay-obs") {
        Write-Host "  [3mix-replay-obs] ja no layout novo, pulando."
        continue
    }
    # main DLL: name contains folder name, else largest
    $main = $p.Dlls | Where-Object { $_.BaseName -like "*$($p.FolderName)*" } | Sort-Object Length -Descending | Select-Object -First 1
    if (-not $main) { $main = $p.Dlls | Sort-Object Length -Descending | Select-Object -First 1 }
    $destDir = Join-Path $NewRoot $p.FolderName

    if ($p.FolderName -match 'shaderfilter' -or $main.Name -match 'shaderfilter') {
        Write-Host "  [$($p.FolderName)] INCOMPATIVEL com OBS 33 (upstream parado em 2023): sera desativado (.disabled)." -ForegroundColor Yellow
        if ($Apply) {
            New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
            foreach ($d in $p.Dlls) {
                Copy-Item $d.FullName (Join-Path $BackupRoot $d.Name) -Force
                Rename-Item $d.FullName ($d.Name + ".disabled") -Force
            }
            Write-Host "    desativado (backup em $BackupRoot)"
        }
        continue
    }

    Write-Host "  [$($p.FolderName)] principal=$($main.Name) -> $destDir"
    if ($p.DataDir -and (Test-Path $p.DataDir)) { Write-Host "    dados: $($p.DataDir) -> data\" }
    if ($Apply) {
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
        # copy payload, PRUNING nothing: all bin files go to the new plugin root
        Get-ChildItem -Path $p.BinDir -File | ForEach-Object {
            Copy-Item $_.FullName (Join-Path $BackupRoot ("$($p.FolderName)-" + $_.Name)) -Force
            Copy-Item $_.FullName (Join-Path $destDir $_.Name) -Force
        }
        if ($p.DataDir -and (Test-Path $p.DataDir)) {
            $destData = Join-Path $destDir "data"
            New-Item -ItemType Directory -Force -Path $destData | Out-Null
            Copy-Item -Recurse -Force "$($p.DataDir)\*" $destData
        }
        foreach ($d in $p.Dlls) { Rename-Item $d.FullName ($d.Name + ".bak-legacy") -Force }
        Write-Host "    migrado (originais .bak-legacy; backup em $BackupRoot)" -ForegroundColor Green
    }
}
if (-not $Apply) {
    Write-Host "`nDRY-RUN: nada foi movido. Rode com -Apply (como Administrador, OBS fechado) para migrar." -ForegroundColor Cyan
} else {
    Write-Host "`nPronto. Abra o OBS: os plugins devem aparecer sem o selo 'Legado'." -ForegroundColor Green
    Write-Host "Para desfazer: apague as pastas novas em $NewRoot, restaure de $BackupRoot e renomeie .bak-legacy para .dll."
}
