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

  This script scans those legacy locations, copies each plugin to the NEW
  system location (C:\ProgramData\obs-studio\plugins\<Name>\) and keeps a
  backup of the originals under %LOCALAPPDATA%\3MixReplay-backup-legacy\.
  Originals are NOT deleted (rename to .bak-legacy so OBS stops loading the
  old copy and double-loading is avoided).

  Special case: obs-shaderfilter upstream is unmaintained (last release 2023,
  no OBS 33 build). The script renames its DLL to .disabled (backup kept) so
  the "Erros do plugin" dialog disappears. Re-enable by renaming back.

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

# legacy DLL candidates: many old layouts
$candidates = @()
$roots = @(
    (Join-Path $ObsDefault "obs-plugins"),
    (Join-Path $ObsDefault "obs-plugins\64bit"),
    "C:\ProgramData\obs-studio\plugins",
    (Join-Path $env:APPDATA "obs-studio\plugins")
)
foreach ($r in $roots) {
    if (Test-Path $r) {
        Get-ChildItem -Recurse -Filter *.dll -Path $r -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\plugins\\[^\\]+\\[^\\]+\.dll$' -or $_.FullName -match 'bin\\64bit' } |
            ForEach-Object { $candidates += $_ }
    }
}
# dedupe by full path
$candidates = $candidates | Sort-Object FullName -Unique
if ($candidates.Count -eq 0) {
    Write-Host "Nenhum plugin legado encontrado nesses locais." -ForegroundColor Green
    return
}
Write-Host "`nPlugins legados encontrados:" -ForegroundColor Yellow
foreach ($d in $candidates) { Write-Host "  $($d.FullName)" }

function Find-LegacyData([string]$DllPath) {
    $folder = Split-Path $DllPath -Parent
    $pluginFolder = Split-Path $folder -Parent
    $name = [IO.Path]::GetFileNameWithoutExtension($DllPath)
    $tries = @(
        (Join-Path $ObsDefault "data\obs-plugins\$name"),
        (Join-Path $pluginFolder "data"),
        (Join-Path (Split-Path $pluginFolder -Parent) "data\obs-plugins\$name")
    )
    foreach ($t in $tries) { if (Test-Path $t) { return $t } }
    return $null
}

foreach ($dll in $candidates) {
    $name = [IO.Path]::GetFileNameWithoutExtension($dll.Name)
    if ($name -ieq "3mix-replay-obs") { Write-Host "  [$name] ja no layout novo, pulando."; continue }
    $destDir = Join-Path $NewRoot $name
    $destDll = Join-Path $destDir $dll.Name
    $dataSrc = Find-LegacyData $dll.FullName

    if ($name -match 'shaderfilter') {
        Write-Host "  [$name] INCOMPATIVEL com OBS 33 (upstream parado em 2023): sera desativado (.disabled)." -ForegroundColor Yellow
        if ($Apply) {
            New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
            Copy-Item $dll.FullName (Join-Path $BackupRoot $dll.Name) -Force
            Rename-Item $dll.FullName ($dll.Name + ".disabled") -Force
            Write-Host "    desativado (backup em $BackupRoot)"
        }
        continue
    }

    Write-Host "  [$name] -> $destDll"
    if ($dataSrc) { Write-Host "    dados: $dataSrc -> $(Join-Path $destDir 'data')" }
    if ($Apply) {
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
        # backup original dll + rename with .bak-legacy so OBS uses only the new copy
        Copy-Item $dll.FullName (Join-Path $BackupRoot $dll.Name) -Force
        Copy-Item $dll.FullName $destDll -Force
        if ($dataSrc) {
            $destData = Join-Path $destDir "data"
            New-Item -ItemType Directory -Force -Path $destData | Out-Null
            Copy-Item -Recurse -Force "$dataSrc\*" $destData
        }
        # also copy sibling files of the legacy bin folder (configs etc.) best-effort
        Get-ChildItem -Path $dll.DirectoryName -File | Where-Object { $_.Name -ne $dll.Name } |
            ForEach-Object { Copy-Item $_.FullName $destDir -Force -ErrorAction SilentlyContinue }
        Rename-Item $dll.FullName ($dll.Name + ".bak-legacy") -Force
        Write-Host "    migrado (original virou .bak-legacy; backup em $BackupRoot)" -ForegroundColor Green
    }
}
if (-not $Apply) {
    Write-Host "`nDRY-RUN: nada foi movido. Rode com -Apply (como Administrador, OBS fechado) para migrar." -ForegroundColor Cyan
} else {
    Write-Host "`nPronto. Abra o OBS: os plugins devem aparecer sem o selo 'Legado'." -ForegroundColor Green
    Write-Host "Se algo falhar, restaure as copias de $BackupRoot e renomeie .bak-legacy de volta para .dll."
}
