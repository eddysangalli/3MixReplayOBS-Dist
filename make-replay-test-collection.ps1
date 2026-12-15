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
      * scene "LIVE": CAMs stacked (every source stays active/rendering --
        REQUIRED for capture). This is the program scene between replays.
      * scene "REPLAY": only the "3Mix Replay Program" source. The plugin
        auto-switches OBS LIVE -> REPLAY when a replay goes on air (TAKE /
        playlist) and back to LIVE when it ends (autoReturnToLive), using
        the configured stinger transition when one is set.
      * scenes "Camera 1..N" (one camera each; ASCII names on purpose so
        remote/automation scene switching always matches): for cutting in
        OBS like a normal football broadcast. The plugin's texrender polling
        keeps capturing every armed camera even when it is not on screen, so
        cutting scenes does not starve the replay buffer (audio follows the
        capture filter and only arrives while the source is rendered).
      * optional -StingerPath <video>: embeds a "3Mix Stinger" stinger
        transition (obs_stinger_transition) in the collection, selects it as
        current transition and tells the plugin to use it for LIVE<->REPLAY
        switching. Create everything from scratch with one command:
          -VideoDir D:\VMIX\marcados -StingerPath D:\stingers\meu-stinger.mp4
    Based on the proven QA collection template (OBS 33 format).
  - Writes channel presets to %APPDATA%\3MixReplayOBS\state.txt:
      channel|<idx>|<CAMname>|<CAMname>|1|0     (armed)
    The plugin attaches its capture filter automatically on load.
    A timestamped backup of state.txt is written first. The preset is
    IDEMPOTENT (GH#70): it lives in a marker-delimited block that is
    REPLACED on re-run (legacy appended blocks are stripped once; user
    settings lines are preserved), so stale channels never pile up.
  - OBS must be CLOSED. Re-running rewrites the collection (previous file
    backed up) and replaces the preset block. Name collisions after
    sanitizing the video file names fail early with exit code 1.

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
    [string]$StingerPath = "",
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

# GH#70: fail on name collisions BEFORE writing anything. Two files that
# sanitize to the same camera name (e.g. "CAM 1.mp4" and "CAM#1.mp4" both
# become "CAM_1"), an empty name, or a name reserved by the generated
# collection (LIVE/REPLAY scenes, replay sources, "Camera N" scenes)
# would silently corrupt the collection/state.
$reservedNames = @('LIVE', 'REPLAY', '3Mix Replay A', '3Mix Replay B', '3Mix Replay Program')
$collision = $false
if ($camNames | Where-Object { [string]::IsNullOrWhiteSpace($_) }) {
    Write-Host "Colisao: nome de camera vazio apos sanitizar um dos arquivos." -ForegroundColor Red
    $collision = $true
}
$dupGroups = @($camNames | Group-Object { $_.ToLowerInvariant() } | Where-Object { $_.Count -gt 1 })
foreach ($g in $dupGroups) {
    Write-Host "Colisao de nomes: '$($g.Name)' vem de mais de um arquivo ($($g.Group -join ', ')). Renomeie os videos e rode de novo." -ForegroundColor Red
    $collision = $true
}
foreach ($n in $camNames) {
    if ($reservedNames -contains $n -or $n -match '^Camera [1-8]$') {
        Write-Host "Colisao de nomes: '$n' e reservado pela colecao gerada (cena/fonte). Renomeie o arquivo e rode de novo." -ForegroundColor Red
        $collision = $true
    }
}
if ($collision) { exit 1 }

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
    $s.settings.hw_decode = $true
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

# LIVE scene: camera stack only (all sources rendering = capture works).
# The plugin auto-switches LIVE <-> REPLAY while a replay is on air.
$scene = CloneObj $sceneTpl
$scene.name = 'LIVE'
$scene.settings.items = @($items)
$scene.settings.id_counter = $items.Count + 5
$newSources += $scene

# REPLAY scene: only the replay Program source (mirrors Player A), fullscreen.
$replayScene = CloneObj $sceneTpl
$replayScene.name = 'REPLAY'
$replayScene.uuid = NewUuid # GH#70: scene clone must not duplicate LIVE's uuid
$pit = CloneObj $replayItemTpl
$pit.name = '3Mix Replay Program'
$pit.source_uuid = $replayUuids['3Mix Replay Program']
$pit.visible = $true
$replayScene.settings.items = @($pit)
$replayScene.settings.id_counter = 5
$newSources += $replayScene

# Per-camera scenes ("Câmera N"): same source instance alone, for cutting
# between cameras in OBS like a normal broadcast. Capture of off-screen
# cameras is handled by the plugin's texrender polling (filter path covers
# whichever source is on screen); LIVE remains the all-active stack scene.
$sceneOrder = @([PSCustomObject]@{ name = 'LIVE' }, [PSCustomObject]@{ name = 'REPLAY' })
for ($ci = 0; $ci -lt $camNames.Count; $ci++) {
    $camName = $camNames[$ci]
    $sceneName = "Camera $($ci + 1)" # ASCII on purpose: accented names break byte matching via remote/HTTP
    $vs = CloneObj $sceneTpl
    $vs.name = $sceneName
    $vs.uuid = NewUuid
    $vit = CloneObj $itemTpl
    $vit.name = $camName
    $vit.source_uuid = $camUuids[$camName]
    $vit.visible = $true
    $vs.settings.items = @($vit)
    $vs.settings.id_counter = 5
    $newSources += $vs
    $sceneOrder += [PSCustomObject]@{ name = $sceneName }
}

if ($StingerPath -and -not (Test-Path $StingerPath)) {
    Write-Host "Stinger nao encontrado: $StingerPath (seguindo sem stinger)" -ForegroundColor Yellow
    $StingerPath = ""
}
if ($StingerPath) {
    $tpl.transitions = @(
        [PSCustomObject]@{
            name = "3Mix Stinger"
            id   = "obs_stinger_transition"
            settings = [PSCustomObject]@{
                path = $StingerPath
                transition_point = 250
                tp_type = 0
                hw_decode = $false
            }
        }
    )
    $tpl.current_transition = "3Mix Stinger"
    Write-Host "Stinger embutido na colecao: $StingerPath" -ForegroundColor Green
}

$tpl.sources = @($newSources)
$tpl.name = $CollectionName
$tpl.current_scene = 'LIVE'
if ($tpl.PSObject.Properties.Name -contains 'current_program_scene') { $tpl.current_program_scene = 'LIVE' }
$tpl.scene_order = @($sceneOrder)

# ---- write collection ----
New-Item -ItemType Directory -Force -Path $scenesDir | Out-Null
if (Test-Path $collectionPath) {
    Copy-Item $collectionPath ($collectionPath + ".bak-" + (Get-Date -Format yyyyMMdd-HHmmss)) -Force
}
$jsonText = $tpl | ConvertTo-Json -Depth 30
[IO.File]::WriteAllText($collectionPath, $jsonText, (New-Object Text.UTF8Encoding($false)))
Write-Host "Colecao escrita: $collectionPath" -ForegroundColor Green

# ---- plugin state preset (arm cameras; idempotent, GH#70) ----
# The preset lives in a marker-delimited block that is REPLACED on every run
# (appending forever left stale armed channels behind when the camera set
# shrank). Legacy blocks from older versions (comment + preset-shaped lines,
# no markers) are stripped once. All other user lines are preserved.
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
$beginMarker = '# --- preset make-replay-test-collection ---'
$endMarker = '# --- /preset make-replay-test-collection ---'
$block = @($beginMarker, "# preset make-replay-test-collection $(Get-Date -Format yyyyMMdd-HHmmss) src=$VideoDir")
for ($i = 0; $i -lt $camNames.Count; $i++) {
    $block += "channel|$i|$($camNames[$i])|$($camNames[$i])|1|0"
}
$block += "liveScene|LIVE"
$block += "setting|replaySceneName|REPLAY"
$block += "setting|autoReturnToLive|1"
if ($StingerPath) { $block += "setting|stingerTransitionName|3Mix Stinger" }
$block += $endMarker

$existing = @()
if (Test-Path $statePath) {
    Copy-Item $statePath ($statePath + ".bak-" + (Get-Date -Format yyyyMMdd-HHmmss)) -Force
    $existing = @([IO.File]::ReadAllLines($statePath, (New-Object Text.UTF8Encoding($false))))
}
$kept = @()
$mode = 0 # 0=keep, 1=inside marked block, 2=inside legacy block (conditional)
foreach ($line in $existing) {
    $t = $line.Trim()
    if ($mode -eq 1) {
        if ($t -eq $endMarker) { $mode = 0 }
        continue
    }
    if ($mode -eq 2) {
        if ($line -match '^(channel\|\d+\|[^|]+\|[^|]+\|1\|0|liveScene\|.*|setting\|replaySceneName\|REPLAY|setting\|autoReturnToLive\|1|setting\|stingerTransitionName\|3Mix Stinger)$') { continue }
        $mode = 0
    }
    if ($t -eq $beginMarker) { $mode = 1; continue }
    if ($line -match '^# preset make-replay-test-collection ') { $mode = 2; continue }
    $kept += $line
}
$outLines = @($kept) + @($block)
[IO.File]::WriteAllLines($statePath, [string[]]$outLines, (New-Object Text.UTF8Encoding($false)))
Write-Host "Preset aplicado em $statePath (cameras armadas; bloco anterior substituido, demais linhas preservadas)" -ForegroundColor Green

Write-Host "`nPronto. Abra o OBS, escolha a colecao '$CollectionName' no menu Colecao de cenas (topo),`ndepois abra Paineis > 3Mix Replay: as cameras ja vem ARMADAS (mapeadas).`nO buffer comeca DESLIGADO por padrao: aperte o botao REC no topo do dock (BUFFER PARADO -> GRAVANDO),`nespere encher alguns segundos, marque um lance e aperte TAKE. Corte entre Camera 1..N no OBS a vontade." -ForegroundColor Green
