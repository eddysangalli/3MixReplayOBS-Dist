<#
.SYNOPSIS
  Migrates OBS 32-era "legacy" plugins to the OBS 33 plugin layout so they
  stop showing as "Legado" (and keep working in future OBS versions).
  Also REPAIRS folders already migrated by older versions of this script
  under a wrong name (OBS 33 requires <Folder>/<Folder>.dll).

.DESCRIPTION
  OBS 33 plugin locations (PluginModuleLoader_Windows.cpp + obs-module.c):
    NEW system : C:\ProgramData\obs-studio\plugins\<Name>\<Name>.dll (+ data\)
    NEW portable: <OBS>\plugins\<Name>\<Name>.dll (+ data\)
    LEGACY (deprecated): <OBS>\obs-plugins\64bit\*.dll, <OBS>\data\obs-plugins\<Name>,
                         <OBS>\obs-plugins\<Name>\bin\64bit\*.dll,
                         C:\ProgramData\obs-studio\plugins\<Name>\bin\64bit\*.dll

  IMPORTANT (OBS 33 directory loader): the destination folder name must be
  the MAIN DLL basename, NOT the legacy folder name. Example: legacy folder
  "multi-rtmp" containing "obs-multi-rtmp.dll" must become
  plugins\obs-multi-rtmp\obs-multi-rtmp.dll. If folder != dll basename,
  OBS silently does not load the plugin.

  For each legacy plugin the script copies the bin payload to the new
  location (main DLL at folder root, helper DLLs alongside), copies legacy
  data to <Name>\data, backs everything up under
  %LOCALAPPDATA%\3MixReplay-backup-legacy\<timestamp>\ and renames the
  legacy DLLs to .bak-legacy so OBS loads only the new copies.

  Safety (GH#70): every copied file is SHA256-verified against its source
  BEFORE any legacy DLL is renamed (mismatch = migration aborted for that
  plugin, legacy untouched, exit code 1); a destination file NEWER than the
  source is never overwritten (if the main DLL destination is newer, the
  whole plugin is skipped as already migrated). -BackupRootOverride exists
  for fake-tree tests.

  REPAIR phase: scans C:\ProgramData\obs-studio\plugins\ for folders whose
  root DLL basename differs from the folder name and renames/merges them
  to the correct name. This fixes machines where an older version of this
  script already migrated plugins to misnamed folders. Originals renamed
  by the old run (.bak-legacy) are NOT touched.

  Special case: obs-shaderfilter upstream is unmaintained (last build 2023,
  no OBS 33 build). It is renamed to .disabled (backup kept) so the
  "Erros do plugin" dialog disappears.

  Run with OBS CLOSED. Requires Administrator for ProgramData writes
  (the script self-elevates when -Apply is used against the real paths).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\fix-legacy-plugins.ps1          # dry-run list
  powershell -ExecutionPolicy Bypass -File .\fix-legacy-plugins.ps1 -Apply # migrate + repair
#>
param(
    [switch]$Apply,
    [string]$ObsDirOverride = "",
    [string]$NewRootOverride = "",
    [string]$BackupRootOverride = "",
    [string]$AppDataPluginsOverride = ""
)

$ErrorActionPreference = "Continue"
$ObsDefault = "C:\Program Files\obs-studio"
if (-not (Test-Path "$ObsDefault\bin\64bit\obs64.exe")) { $ObsDefault = "C:\Program Files (x86)\obs-studio" }
if ($ObsDirOverride) { $ObsDefault = $ObsDirOverride }
$NewRoot = "C:\ProgramData\obs-studio\plugins"
if ($NewRootOverride) { $NewRoot = $NewRootOverride }
$BackupRoot = Join-Path $env:LOCALAPPDATA "3MixReplay-backup-legacy\$(Get-Date -Format yyyyMMdd-HHmmss)"
if ($BackupRootOverride) { $BackupRoot = $BackupRootOverride }

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = [Security.Principal.WindowsPrincipal]$id
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
# Self-elevate only for real ProgramData writes (never for override test runs).
if ($Apply -and -not $NewRootOverride -and -not (Test-IsAdmin)) {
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

function Get-MainDll($Dlls, [string]$FolderHint) {
    $m = @($Dlls | Where-Object { $_.BaseName -like "*$FolderHint*" } | Sort-Object Length -Descending)
    if ($m.Count -gt 0) { return $m[0] }
    $m = @($Dlls | Sort-Object Length -Descending)
    if ($m.Count -gt 0) { return $m[0] }
    return $null
}

# GH#70: plan counters (dry-run completeness) + hash-failure count (exit code).
$script:planRepair = 0
$script:planMigrate = 0
$script:planDisable = 0
$script:hashFailures = 0

# Copy payload files to $DestDir (backing up each source first), skipping any
# file whose destination already exists NEWER than the source (never
# overwrite a newer destination), then SHA256-verify every copied file
# against its source. Returns $true only when every copied file verifies.
# Callers must NOT rename/remove any legacy original when this returns $false.
function Copy-Checked($Files, [string]$DestDir, [string]$BackupPrefix) {
    $ok = $true
    foreach ($f in $Files) {
        Copy-Item $f.FullName (Join-Path $BackupRoot ($BackupPrefix + $f.Name)) -Force -ErrorAction SilentlyContinue
        $dst = Join-Path $DestDir $f.Name
        if ((Test-Path $dst -PathType Leaf) -and ((Get-Item $dst).LastWriteTime -gt $f.LastWriteTime)) {
            Write-Host "    [destino mais novo, mantido] $($f.Name)" -ForegroundColor Yellow
            continue
        }
        Copy-Item $f.FullName $dst -Force -ErrorAction SilentlyContinue
        $hSrc = $null; $hDst = $null
        try { $hSrc = (Get-FileHash $f.FullName -Algorithm SHA256).Hash } catch {}
        try { if (Test-Path $dst -PathType Leaf) { $hDst = (Get-FileHash $dst -Algorithm SHA256).Hash } } catch {}
        if (-not $hSrc -or -not $hDst -or ($hSrc -ne $hDst)) {
            Write-Host "    [ERRO hash] $($f.Name): copia nao confere com a origem (SHA256); legado NAO sera renomeado." -ForegroundColor Red
            $ok = $false
        }
    }
    return $ok
}

# ---------------------------------------------------------------- repair ---
# Folders already in the NEW root but named after the legacy folder instead
# of the main DLL basename (older script versions). OBS 33 ignores them.
if (Test-Path $NewRoot) {
    foreach ($dir in @(Get-ChildItem -Directory $NewRoot -ErrorAction SilentlyContinue)) {
        $rootDlls = @(Get-ChildItem -Filter *.dll -Path $dir.FullName -File -ErrorAction SilentlyContinue)
        if ($rootDlls.Count -eq 0) { continue }
        $main = Get-MainDll $rootDlls $dir.Name
        if (-not $main) { continue }
        if ($main.BaseName -ieq $dir.Name) { continue }  # already correct
        $destDir = Join-Path $NewRoot $main.BaseName
        $script:planRepair++
        Write-Host "  [REPARO] $($dir.Name) -> $($main.BaseName)  (principal=$($main.Name))" -ForegroundColor Magenta
        if ($Apply) {
            New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
            if (Test-Path $destDir) {
                # Correct folder already exists: merge payload into it (hash-checked,
                # newer destinations kept), keep old folder aside only on success.
                $merged = Copy-Checked @(Get-ChildItem -Path $dir.FullName -File) $destDir "$($dir.Name)-"
                if (-not $merged) {
                    $script:hashFailures++
                    Write-Host "    [REPARO ABORTADO] hash nao confereu; pasta antiga mantida em $dir" -ForegroundColor Red
                    continue
                }
                $srcData = Join-Path $dir.FullName "data"
                $dstData = Join-Path $destDir "data"
                if ((Test-Path $srcData) -and -not (Test-Path $dstData)) {
                    Copy-Item -Recurse -Force $srcData $dstData
                }
                Rename-Item $dir.FullName ($dir.Name + ".misnamed-bak") -Force
                Write-Host "    mesclado em $destDir (pasta antiga virou $($dir.Name).misnamed-bak)" -ForegroundColor Green
            } else {
                Rename-Item $dir.FullName $main.BaseName -Force
                Write-Host "    renomeado para $destDir" -ForegroundColor Green
            }
        }
    }
}

# ------------------------------------------------------------- migration ---
# Collect legacy plugin folders: each entry = @{ BinDir; FolderName; Dlls[]; DataDir; OnlyDll }
$script:plugins = @()
function Add-PluginFolder([string]$BinDir, [string]$FolderName, [string]$DataDir, [string]$OnlyDll = "") {
    if (-not (Test-Path $BinDir)) { return }
    $dlls = @(Get-ChildItem -Filter *.dll -Path $BinDir -File -ErrorAction SilentlyContinue)
    if ($OnlyDll) { $dlls = @($dlls | Where-Object { $_.Name -ieq $OnlyDll }) }
    if ($dlls.Count -eq 0) { return }
    $script:plugins += [PSCustomObject]@{ BinDir = $BinDir; FolderName = $FolderName; Dlls = $dlls; DataDir = $DataDir; OnlyDll = $OnlyDll }
}

# Layout A: <NewRoot>\<Folder>\bin\64bit (legacy system; NewRoot may contain
# correctly-migrated folders too, those have no bin\64bit with live .dll).
if (Test-Path $NewRoot) {
    foreach ($dir in @(Get-ChildItem -Directory $NewRoot -ErrorAction SilentlyContinue)) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) { Add-PluginFolder $bin $dir.Name (Join-Path $dir.FullName "data") }
    }
}
# Layout B: <OBS>\obs-plugins\<Folder>\bin\64bit (classic installer layout)
$op = Join-Path $ObsDefault "obs-plugins"
if (Test-Path $op) {
    foreach ($dir in @(Get-ChildItem -Directory $op -ErrorAction SilentlyContinue)) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) {
            Add-PluginFolder $bin $dir.Name (Join-Path $ObsDefault "data\obs-plugins\$($dir.Name)")
        }
    }
    # Layout C: <OBS>\obs-plugins\64bit\*.dll (legacy portable, flat: one plugin per DLL)
    $flat = Join-Path $op "64bit"
    if (Test-Path $flat) {
        foreach ($dll in @(Get-ChildItem -Filter *.dll -Path $flat -File)) {
            $nm = [IO.Path]::GetFileNameWithoutExtension($dll.Name)
            Add-PluginFolder $flat $nm (Join-Path $ObsDefault "data\obs-plugins\$nm") $dll.Name
        }
    }
}
# Layout D: %APPDATA%\obs-studio\plugins\<Folder>\bin\64bit (legacy user)
$appPlugins = if ($AppDataPluginsOverride) { $AppDataPluginsOverride } else { Join-Path $env:APPDATA "obs-studio\plugins" }
if (Test-Path $appPlugins) {
    foreach ($dir in @(Get-ChildItem -Directory $appPlugins -ErrorAction SilentlyContinue)) {
        $bin = Join-Path $dir.FullName "bin\64bit"
        if (Test-Path $bin) { Add-PluginFolder $bin $dir.Name (Join-Path $dir.FullName "data") }
    }
}

# dedupe by BinDir+FolderName (first wins)
$seen = @{}
$uniq = @()
foreach ($p in $script:plugins) {
    $key = ($p.BinDir + "|" + $p.FolderName).ToLower()
    if (-not $seen.ContainsKey($key)) { $seen[$key] = $true; $uniq += $p }
}
$script:plugins = $uniq

if ($script:plugins.Count -eq 0) {
    Write-Host "Nenhum plugin legado (ainda nao migrado) encontrado." -ForegroundColor Green
} else {
    Write-Host "`nPlugins legados encontrados:" -ForegroundColor Yellow
    foreach ($p in $script:plugins) {
        Write-Host "  $($p.FolderName)  ($($p.BinDir))"
    }
}

foreach ($p in $script:plugins) {
    $main = Get-MainDll $p.Dlls $p.FolderName
    if (-not $main) { continue }
    if ($main.BaseName -ieq "3mix-replay-obs") {
        Write-Host "  [3mix-replay-obs] ja no layout novo, pulando."
        continue
    }
    # OBS 33 loader (directory mode) expects <Folder>/<Folder>.dll (+ <Folder>/data):
    # the destination folder MUST be named after the main DLL basename.
    $destDir = Join-Path $NewRoot $main.BaseName

    if ($p.FolderName -match 'shaderfilter' -or $main.Name -match 'shaderfilter') {
        $script:planDisable++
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

    $script:planMigrate++
    Write-Host "  [$($p.FolderName)] principal=$($main.Name) -> $destDir"
    if ($p.DataDir -and (Test-Path $p.DataDir)) { Write-Host "    dados: $($p.DataDir) -> data\" }
    # GH#70: never overwrite a NEWER destination — if the installed main DLL
    # is newer than the legacy source, this plugin is already migrated with a
    # newer build; skip it entirely (legacy files stay exactly as they are).
    $destMain = Join-Path $destDir $main.Name
    if ((Test-Path $destMain -PathType Leaf) -and ((Get-Item $destMain).LastWriteTime -gt $main.LastWriteTime)) {
        Write-Host "    [destino mais novo que a origem: ja migrado/atualizado, pulando sem sobrescrever]" -ForegroundColor Yellow
        continue
    }
    if ($Apply) {
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
        # copy payload: ALL bin files go to the new plugin root (helpers alongside main DLL).
        # Flat layout (OnlyDll): copy only that one DLL.
        $payload = if ($p.OnlyDll) { @($p.Dlls) } else { @(Get-ChildItem -Path $p.BinDir -File) }
        $copied = Copy-Checked $payload $destDir "$($p.FolderName)-"
        if (-not $copied) {
            $script:hashFailures++
            Write-Host "    [MIGRACAO ABORTADA] hash nao confereu; legado mantido intocado em $($p.BinDir)" -ForegroundColor Red
            continue
        }
        if ($p.DataDir -and (Test-Path $p.DataDir)) {
            $destData = Join-Path $destDir "data"
            $srcFull = [IO.Path]::GetFullPath($p.DataDir).TrimEnd('\')
            $dstFull = [IO.Path]::GetFullPath($destData).TrimEnd('\')
            if ($srcFull -ne $dstFull) {
                New-Item -ItemType Directory -Force -Path $destData | Out-Null
                Copy-Item -Recurse -Force "$($p.DataDir)\*" $destData
            }
        }
        foreach ($d in $p.Dlls) { Rename-Item $d.FullName ($d.Name + ".bak-legacy") -Force }
        if (Test-Path (Join-Path $destDir $main.Name)) {
            Write-Host "    migrado OK (originais .bak-legacy; backup em $BackupRoot)" -ForegroundColor Green
        } else {
            Write-Host "    ATENCAO: DLL principal nao encontrada no destino!" -ForegroundColor Red
        }
    }
}
if (-not $Apply) {
    Write-Host "`nPLANO: $($script:planRepair) reparo(s), $($script:planMigrate) migracao(oes), $($script:planDisable) desativacao(oes)." -ForegroundColor Cyan
    Write-Host "DRY-RUN: nada foi movido. Rode com -Apply (OBS fechado) para migrar/reparar." -ForegroundColor Cyan
} else {
    Write-Host "`nPronto. Abra o OBS e confira em Ferramentas > Gerenciador de Plugins: sem selo 'Legado'." -ForegroundColor Green
    Write-Host "Backup desta execucao: $BackupRoot"
    Write-Host "Para desfazer uma migracao: apague a pasta nova em $NewRoot, restaure do backup e renomeie .bak-legacy para .dll."
    if ($script:hashFailures -gt 0) {
        Write-Host "ATENCAO: $($script:hashFailures) plugin(s) com falha de verificacao por hash - legado mantido intocado (ver acima)." -ForegroundColor Red
        exit 1
    }
}
