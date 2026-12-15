<#
.SYNOPSIS
  Builds an OBS 33 scene collection that uses local videos as looped
  multicam sources (e.g. D:\VMIX\marcados\CAM1.mp4 ... CAM4.mp4), ready to
  test the 3Mix Replay plugin: cameras pre-armed in the plugin state.

.DESCRIPTION
  - Finds CAM*.mp4 (fallback: *.mp4) in -VideoDir, sorted by name (max 8).
  - Writes %APPDATA%\obs-studio\basic\scenes\<CollectionName>.json with:
      * one ffmpeg_source per video, looping = true, restart_on_activate
      * 3Mix Replay A / B / Program sources (3mix_replay_a/b/program)
      * scene "Program": CAMs stacked + Replay A on top (live shows through
        when the player is empty, replay covers while playing). The stack is
        REQUIRED for capture: every source must stay active/rendering.
      * scenes "Ver CAMn": each camera alone for visual preview (Studio Mode
        preview). Do not stay on them in Program -- other cameras would stop
        being captured while they are not on screen.
    Based on the proven QA collection template (OBS 33 format).
  - Appends channel presets to %APPDATA%\3MixReplayOBS\state.txt:
      channel|<idx>|<CAMname>|<CAMname>|1|0     (armed)
    The plugin attaches its capture filter automatically on load.
    A timestamped backup of state.txt is written first.
  - OBS must be CLOSED. Nothing is deleted; re-running just rewrites the
    collection and appends the preset again (later lines win in the plugin).

  Note: the loops are NOT synchronized with each other. If the files have
  the same duration and start together they stay roughly aligned.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\make-replay-test-collection.ps1
  powershell -ExecutionPolicy Bypass -File .\make-replay-test-collection.ps1 -DryRun
  powershell -ExecutionPolicy Bypass -File .\make-replay-test-collection.ps1 -VideoDir "D:\VMIX\marcados"
#>
param(
    [string]$VideoDir = "D:\VMIX\marcados",
    [string]$CollectionName = "3MixReplayTest4Cam",
    [switch]$DryRun,
    [string]$ObsScenesDirOverride = "",
    [string]$StateDirOverride = ""
)

$ErrorActionPreference = "Stop"

if (Get-Process obs64 -ErrorAction SilentlyContinue) {
    Write-Host "OBS esta aberto. Feche o OBS e rode de novo." -ForegroundColor Red
    return
}

$videos = @(Get-ChildItem -Path $VideoDir -Filter "CAM*.mp4" -File -ErrorAction SilentlyContinue | Sort-Object Name)
if ($videos.Count -eq 0) {
    $videos = @(Get-ChildItem -Path $VideoDir -Filter "*.mp4" -File -ErrorAction SilentlyContinue | Sort-Object Name)
}
if ($videos.Count -eq 0) {
    Write-Host "Nenhum .mp4 encontrado em $VideoDir" -ForegroundColor Red
    return
}
if ($videos.Count -gt 8) { $videos = $videos[0..7] }

$camNames = @()
foreach ($v in $videos) {
    $camNames += ([IO.Path]::GetFileNameWithoutExtension($v.Name) -replace '[^A-Za-z0-9 _-]', '_')
}
Write-Host "Videos ($($videos.Count)):" -ForegroundColor Cyan
for ($i = 0; $i -lt $videos.Count; $i++) { Write-Host "  CAM$($i+1) [$($camNames[$i])] <- $($videos[$i].FullName)" }

$scenesDir = if ($ObsScenesDirOverride) { $ObsScenesDirOverride } else { Join-Path $env:APPDATA "obs-studio\basic\scenes" }
$collectionPath = Join-Path $scenesDir "$CollectionName.json"
$stateDir = if ($StateDirOverride) { $StateDirOverride } else { Join-Path $env:APPDATA "3MixReplayOBS" }
$statePath = Join-Path $stateDir "state.txt"

Write-Host "Colecao: $collectionPath" -ForegroundColor Cyan
Write-Host "Estado do plugin: $statePath" -ForegroundColor Cyan
if ($DryRun) {
    Write-Host "DRY-RUN: nada sera escrito." -ForegroundColor Yellow
    return
}

# ---- template (proven OBS 33 QA collection) ----
$templateJson = @'
{
    "name": "3MixReplayQA",
    "DesktopAudioDevice1": {
        "prev_ver": 553648128,
        "name": "Áudio do desktop",
        "uuid": "038b2aac-29f0-4159-aa4c-0a616f11437a",
        "id": "wasapi_output_capture",
        "versioned_id": "wasapi_output_capture",
        "settings": {
            "device_id": "default"
        },
        "mixers": 255,
        "sync": 0,
        "flags": 0,
        "volume": 1.0,
        "balance": 0.5,
        "enabled": true,
        "muted": false,
        "push-to-mute": false,
        "push-to-mute-delay": 0,
        "push-to-talk": false,
        "push-to-talk-delay": 0,
        "hotkeys": {
            "libobs.mute": [],
            "libobs.unmute": [],
            "libobs.monitor-on": [],
            "libobs.monitor-off": [],
            "libobs.push-to-mute": [],
            "libobs.push-to-talk": []
        },
        "deinterlace_mode": 0,
        "deinterlace_field_order": 0,
        "monitoring_type": 0,
        "monitoring_enabled": false,
        "private_settings": {}
    },
    "AuxAudioDevice1": {
        "prev_ver": 553648128,
        "name": "Mic/Aux",
        "uuid": "cf967c26-6af2-4e1d-998a-f5e6908f8e38",
        "id": "wasapi_input_capture",
        "versioned_id": "wasapi_input_capture",
        "settings": {
            "device_id": "default"
        },
        "mixers": 255,
        "sync": 0,
        "flags": 0,
        "volume": 1.0,
        "balance": 0.5,
        "enabled": true,
        "muted": false,
        "push-to-mute": false,
        "push-to-mute-delay": 0,
        "push-to-talk": false,
        "push-to-talk-delay": 0,
        "hotkeys": {
            "libobs.mute": [],
            "libobs.unmute": [],
            "libobs.monitor-on": [],
            "libobs.monitor-off": [],
            "libobs.push-to-mute": [],
            "libobs.push-to-talk": []
        },
        "deinterlace_mode": 0,
        "deinterlace_field_order": 0,
        "monitoring_type": 0,
        "monitoring_enabled": false,
        "private_settings": {}
    },
    "sources": [
        {
            "prev_ver": 553648128,
            "name": "TEST-CAM1",
            "uuid": "7f3a9c21-4e8b-4d2a-9b1c-5a6d7e8f9012",
            "id": "ffmpeg_source",
            "versioned_id": "ffmpeg_source",
            "settings": {
                "is_local_file": true,
                "local_file": "D:\\DRIVE\\IA\\antigravity\\3MixReplayOBS\\tools\\qa\\test-video.mp4",
                "looping": true,
                "restart_on_activate": true,
                "clear_on_media_end": false,
                "close_when_inactive": false,
                "hw_decode": false,
                "speed_percent": 100,
                "buffering_mb": 2,
                "color_range": 0,
                "linear_alpha": false,
                "seekable": true,
                "input": "",
                "input_format": "",
                "ffmpeg_options": "",
                "log_changes": true
            },
            "mixers": 255,
            "sync": 0,
            "flags": 0,
            "volume": 1.0,
            "balance": 0.5,
            "enabled": true,
            "muted": false,
            "push-to-mute": false,
            "push-to-mute-delay": 0,
            "push-to-talk": false,
            "push-to-talk-delay": 0,
            "hotkeys": {
                "libobs.mute": [],
                "libobs.unmute": [],
                "libobs.monitor-on": [],
                "libobs.monitor-off": [],
                "libobs.push-to-mute": [],
                "libobs.push-to-talk": [],
                "MediaSource.Restart": [],
                "MediaSource.Play": [],
                "MediaSource.Pause": [],
                "MediaSource.Stop": []
            },
            "deinterlace_mode": 0,
            "deinterlace_field_order": 0,
            "monitoring_type": 0,
            "monitoring_enabled": false,
            "private_settings": {}
        },
        {
            "prev_ver": 553648128,
            "name": "TEST-CAM2",
            "uuid": "8e4b0d32-5f9c-4e3b-ab2d-6b7e8f901234",
            "id": "ffmpeg_source",
            "versioned_id": "ffmpeg_source",
            "settings": {
                "is_local_file": true,
                "local_file": "D:\\DRIVE\\IA\\antigravity\\3MixReplayOBS\\tools\\qa\\test-video.mp4",
                "looping": true,
                "restart_on_activate": true,
                "clear_on_media_end": false,
                "close_when_inactive": false,
                "hw_decode": false,
                "speed_percent": 100,
                "buffering_mb": 2,
                "color_range": 0,
                "linear_alpha": false,
                "seekable": true,
                "input": "",
                "input_format": "",
                "ffmpeg_options": "",
                "log_changes": true
            },
            "mixers": 255,
            "sync": 0,
            "flags": 0,
            "volume": 1.0,
            "balance": 0.5,
            "enabled": true,
            "muted": false,
            "push-to-mute": false,
            "push-to-mute-delay": 0,
            "push-to-talk": false,
            "push-to-talk-delay": 0,
            "hotkeys": {
                "libobs.mute": [],
                "libobs.unmute": [],
                "libobs.monitor-on": [],
                "libobs.monitor-off": [],
                "libobs.push-to-mute": [],
                "libobs.push-to-talk": [],
                "MediaSource.Restart": [],
                "MediaSource.Play": [],
                "MediaSource.Pause": [],
                "MediaSource.Stop": []
            },
            "deinterlace_mode": 0,
            "deinterlace_field_order": 0,
            "monitoring_type": 0,
            "monitoring_enabled": false,
            "private_settings": {}
        },
        {
            "prev_ver": 553648128,
            "name": "3Mix Replay A",
            "uuid": "9c5d1e43-6a0d-4f4c-bc3e-7c8f90123456",
            "id": "3mix_replay_a",
            "versioned_id": "3mix_replay_a",
            "settings": {},
            "mixers": 0,
            "sync": 0,
            "flags": 0,
            "volume": 1.0,
            "balance": 0.5,
            "enabled": true,
            "muted": false,
            "push-to-mute": false,
            "push-to-mute-delay": 0,
            "push-to-talk": false,
            "push-to-talk-delay": 0,
            "hotkeys": {
                "libobs.mute": [],
                "libobs.unmute": [],
                "libobs.monitor-on": [],
                "libobs.monitor-off": [],
                "libobs.push-to-mute": [],
                "libobs.push-to-talk": []
            },
            "deinterlace_mode": 0,
            "deinterlace_field_order": 0,
            "monitoring_type": 0,
            "monitoring_enabled": false,
            "private_settings": {}
        },
        {
            "prev_ver": 553648128,
            "name": "Program",
            "uuid": "ad6e2f54-7b1e-405d-cd4f-8d9012345678",
            "id": "scene",
            "versioned_id": "scene",
            "settings": {
                "id_counter": 3,
                "custom_size": false,
                "items": [
                    {
                        "name": "TEST-CAM1",
                        "source_uuid": "7f3a9c21-4e8b-4d2a-9b1c-5a6d7e8f9012",
                        "visible": true,
                        "locked": false,
                        "rot": 0.0,
                        "scale_ref": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "align": 5,
                        "bounds_type": 0,
                        "bounds_align": 0,
                        "bounds_crop": false,
                        "crop_left": 0,
                        "crop_top": 0,
                        "crop_right": 0,
                        "crop_bottom": 0,
                        "id": 1,
                        "group_item_backup": false,
                        "pos": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "pos_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "scale_rel": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "bounds": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "bounds_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale_filter": "disable",
                        "blend_method": "default",
                        "blend_type": "normal",
                        "show_transition": {
                            "duration": 0
                        },
                        "hide_transition": {
                            "duration": 0
                        },
                        "private_settings": {}
                    },
                    {
                        "name": "TEST-CAM2",
                        "source_uuid": "8e4b0d32-5f9c-4e3b-ab2d-6b7e8f901234",
                        "visible": true,
                        "locked": false,
                        "rot": 0.0,
                        "scale_ref": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "align": 5,
                        "bounds_type": 0,
                        "bounds_align": 0,
                        "bounds_crop": false,
                        "crop_left": 0,
                        "crop_top": 0,
                        "crop_right": 0,
                        "crop_bottom": 0,
                        "id": 2,
                        "group_item_backup": false,
                        "pos": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "pos_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "scale_rel": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "bounds": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "bounds_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale_filter": "disable",
                        "blend_method": "default",
                        "blend_type": "normal",
                        "show_transition": {
                            "duration": 0
                        },
                        "hide_transition": {
                            "duration": 0
                        },
                        "private_settings": {}
                    },
                    {
                        "name": "3Mix Replay A",
                        "source_uuid": "9c5d1e43-6a0d-4f4c-bc3e-7c8f90123456",
                        "visible": true,
                        "locked": false,
                        "rot": 0.0,
                        "scale_ref": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "align": 5,
                        "bounds_type": 0,
                        "bounds_align": 0,
                        "bounds_crop": false,
                        "crop_left": 0,
                        "crop_top": 0,
                        "crop_right": 0,
                        "crop_bottom": 0,
                        "id": 3,
                        "group_item_backup": false,
                        "pos": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "pos_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "scale_rel": {
                            "x": 1.0,
                            "y": 1.0
                        },
                        "bounds": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "bounds_rel": {
                            "x": 0.0,
                            "y": 0.0
                        },
                        "scale_filter": "disable",
                        "blend_method": "default",
                        "blend_type": "normal",
                        "show_transition": {
                            "duration": 0
                        },
                        "hide_transition": {
                            "duration": 0
                        },
                        "private_settings": {}
                    }
                ]
            },
            "mixers": 0,
            "sync": 0,
            "flags": 0,
            "volume": 1.0,
            "balance": 0.5,
            "enabled": true,
            "muted": false,
            "push-to-mute": false,
            "push-to-mute-delay": 0,
            "push-to-talk": false,
            "push-to-talk-delay": 0,
            "hotkeys": {
                "OBSBasic.SelectScene": []
            },
            "deinterlace_mode": 0,
            "deinterlace_field_order": 0,
            "monitoring_type": 0,
            "monitoring_enabled": false,
            "canvas_uuid": "6c69626f-6273-4c00-9d88-c5136d61696e",
            "private_settings": {}
        }
    ],
    "groups": [],
    "scene_order": [
        {
            "name": "Program"
        }
    ],
    "current_scene": "Program",
    "current_program_scene": "Program",
    "canvases": [],
    "current_transition": "Esmaecer",
    "transition_duration": 300,
    "transitions": [],
    "quick_transitions": [
        {
            "name": "Cortar",
            "duration": 300,
            "hotkeys": [],
            "id": 1,
            "fade_to_black": false
        },
        {
            "name": "Esmaecer",
            "duration": 300,
            "hotkeys": [],
            "id": 2,
            "fade_to_black": false
        },
        {
            "name": "Esmaecer",
            "duration": 300,
            "hotkeys": [],
            "id": 3,
            "fade_to_black": true
        }
    ],
    "saved_projectors": [],
    "preview_locked": false,
    "scaling_enabled": false,
    "scaling_level": -10,
    "scaling_off_x": 0.0,
    "scaling_off_y": 0.0,
    "virtual-camera": {
        "type2": 3
    },
    "modules": {
        "scripts-tool": [],
        "output-timer": {
            "streamTimerHours": 0,
            "streamTimerMinutes": 0,
            "streamTimerSeconds": 30,
            "recordTimerHours": 0,
            "recordTimerMinutes": 0,
            "recordTimerSeconds": 30,
            "autoStartStreamTimer": false,
            "autoStartRecordTimer": false,
            "pauseRecordTimer": true
        },
        "auto-scene-switcher": {
            "interval": 300,
            "non_matching_scene": "",
            "switch_if_not_matching": false,
            "active": false,
            "switches": []
        },
        "captions": {
            "source": "",
            "enabled": false,
            "lang_id": 1046,
            "provider": "mssapi"
        }
    },
    "version": 2
}
'@
$tpl = $templateJson | ConvertFrom-Json

function CloneObj($o) { return ($o | ConvertTo-Json -Depth 30 -Compress | ConvertFrom-Json) }
function NewUuid { return [guid]::NewGuid().ToString() }

$mediaTpl  = @($tpl.sources | Where-Object { $_.id -eq 'ffmpeg_source' })[0]
$replayTpl = @($tpl.sources | Where-Object { $_.id -eq '3mix_replay_a' })[0]
$sceneTpl  = @($tpl.sources | Where-Object { $_.id -eq 'scene' })[0]
$itemTpl   = @($sceneTpl.settings.items)[0]
$replayItemTpl = @($sceneTpl.settings.items | Where-Object { $_.name -eq '3Mix Replay A' })[0]
if (-not $replayItemTpl) { $replayItemTpl = $itemTpl }

$newSources = @()
$items = @()

$camUuids = @{}
for ($i = 0; $i -lt $videos.Count; $i++) {
    $s = CloneObj $mediaTpl
    $s.name = $camNames[$i]
    $s.uuid = NewUuid
    $camUuids[$camNames[$i]] = $s.uuid
    $s.settings.local_file = $videos[$i].FullName
    $s.settings.looping = $true
    $s.settings.restart_on_activate = $true
    $s.enabled = $true
    $newSources += $s
    $it = CloneObj $itemTpl
    $it.name = $camNames[$i]
    $it.source_uuid = $s.uuid
    $it.visible = $true
    $items += $it
}

$replayDefs = @(
    @{ Id = '3mix_replay_a';       Name = '3Mix Replay A' },
    @{ Id = '3mix_replay_b';       Name = '3Mix Replay B' },
    @{ Id = '3mix_replay_program'; Name = '3Mix Replay Program' }
)
$replayUuids = @{}
foreach ($rd in $replayDefs) {
    $s = CloneObj $replayTpl
    $s.id = $rd.Id
    $s.versioned_id = $rd.Id
    $s.name = $rd.Name
    $s.uuid = NewUuid
    $replayUuids[$rd.Name] = $s.uuid
    $newSources += $s
}

# Replay A on top of the stack in Program (idle = live shows through;
# playing = replay covers program, same behavior as the QA collection).
$rit = CloneObj $replayItemTpl
$rit.name = '3Mix Replay A'
$rit.source_uuid = $replayUuids['3Mix Replay A']
$rit.visible = $true
$items += $rit

$scene = CloneObj $sceneTpl
$scene.settings.items = @($items)
$scene.settings.id_counter = $items.Count + 5
$newSources += $scene

# Per-camera PREVIEW scenes ("Ver CAMn"): same source instance shown alone,
# for visual checking in Studio Mode preview. They do NOT replace Program:
# capture needs every source active, which only the Program stack guarantees
# (a source in a non-active scene renders no frames). Use them via Studio
# Mode preview, or switch back to Program right after checking.
$sceneOrder = @([PSCustomObject]@{ name = 'Program' })
foreach ($camName in $camNames) {
    $vs = CloneObj $sceneTpl
    $vs.name = "Ver $camName"
    $vs.uuid = NewUuid
    $vit = CloneObj $itemTpl
    $vit.name = $camName
    $vit.source_uuid = $camUuids[$camName]
    $vit.visible = $true
    $vs.settings.items = @($vit)
    $vs.settings.id_counter = 5
    $newSources += $vs
    $sceneOrder += [PSCustomObject]@{ name = "Ver $camName" }
}

$tpl.sources = @($newSources)
$tpl.name = $CollectionName
$tpl.current_scene = 'Program'
if ($tpl.PSObject.Properties.Name -contains 'current_program_scene') { $tpl.current_program_scene = 'Program' }
$tpl.scene_order = @($sceneOrder)

# ---- write collection ----
New-Item -ItemType Directory -Force -Path $scenesDir | Out-Null
if (Test-Path $collectionPath) {
    Copy-Item $collectionPath ($collectionPath + ".bak-" + (Get-Date -Format yyyyMMdd-HHmmss)) -Force
}
$jsonText = $tpl | ConvertTo-Json -Depth 30
[IO.File]::WriteAllText($collectionPath, $jsonText, (New-Object Text.UTF8Encoding($false)))
Write-Host "Colecao escrita: $collectionPath" -ForegroundColor Green

# ---- plugin state preset (arm cameras) ----
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
if (Test-Path $statePath) {
    Copy-Item $statePath ($statePath + ".bak-" + (Get-Date -Format yyyyMMdd-HHmmss)) -Force
}
$lines = @()
$lines += "# preset make-replay-test-collection $(Get-Date -Format yyyyMMdd-HHmmss) src=$VideoDir"
for ($i = 0; $i -lt $camNames.Count; $i++) {
    $lines += "channel|$i|$($camNames[$i])|$($camNames[$i])|1|0"
}
$lines += "liveScene|Program"
[IO.File]::AppendAllText($statePath, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
Write-Host "Preset aplicado em $statePath (cameras armadas)" -ForegroundColor Green

Write-Host "`nPronto. Abra o OBS, escolha a colecao '$CollectionName' no menu Colecao de cenas (topo),`ndepois abra Paineis > 3Mix Replay: as cameras CAM ja vem armadas com tally verde.`nTeste: espere o buffer encher alguns segundos, marque um lance e aperte play." -ForegroundColor Green
