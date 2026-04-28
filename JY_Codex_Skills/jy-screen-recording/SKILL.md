---
name: jy-screen-recording
description: Generate ready-to-run Windows PowerShell commands for recording the screen with the bundled record_screen.ps1 script. Use when the user wants screen recording commands, asks to record screen video with system audio or microphone audio, chooses quality profiles, sets recording length/duration, names the output MP4 file, lists audio devices, or asks how to stop/finish a recording.
---

# JY Screen Recording

## Purpose

Generate a directly usable PowerShell command for `scripts/record_screen.ps1`. The script records the Windows desktop to MP4, supports system loopback audio by default, and accepts duration, output filename, quality profile, and audio options.

## Command Template

Use this template unless the user asks to run the recording:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\record_screen.ps1" -Duration "<HH:MM:SS>" -Output "<absolute_output_mp4>" -Profile <tiny|small|balanced>
```

Resolve `<skill_dir>` to the directory containing this skill. In this installation it is normally:

```text
C:\Users\jinye\.codex\skills\jy-screen-recording
```

If the bundled script is missing, fall back to:

```text
C:\Users\jinye\Documents\Yejin\AI workshop\record_screen.ps1
```

## Parameter Rules

- **Duration**: Convert user requests to `HH:MM:SS`, for example `20 minutes` -> `00:20:00`, `2 hours` -> `02:00:00`. If omitted, use `03:00:00`.
- **Output**: Use an absolute `.mp4` path. If the user only gives a filename, place it under `C:\Users\jinye\Documents\Yejin\AI workshop\videos\`.
- **Quality**:
  - `tiny`: smallest file and lowest load; good for long recordings or weak machines.
  - `small`: default; good balance for lectures and tutorials.
  - `balanced`: higher quality and heavier CPU use.
- **Audio**:
  - Default to computer/internal audio with the script default `-AudioDevice system`; omit the flag unless clarity helps.
  - Add `-NoAudio` when the user asks for silent/no-audio recording.
  - Add `-AudioDevice "auto"` only when the user explicitly wants a fallback audio input.
  - Add `-AudioDevice "<device name or device id>"` when the user specifies a microphone or DirectShow audio device.
- **Stopping early**: Tell the user to press `F8` in the recording PowerShell window. Do not tell them to use `Ctrl+C`, because that can interrupt muxing and leave temporary video/audio files separated.

## Output Style

Return the command first in a PowerShell code block. Add one short note explaining:

- what audio mode it will use,
- what quality profile it uses,
- that `F8` finishes early and produces the final MP4.

Do not run the command unless the user explicitly asks you to start recording.

## Examples

20-minute recording with system audio:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\jinye\.codex\skills\jy-screen-recording\scripts\record_screen.ps1" -Duration "00:20:00" -Output "C:\Users\jinye\Documents\Yejin\AI workshop\videos\lecture.mp4" -Profile small
```

High-quality 45-minute recording:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\jinye\.codex\skills\jy-screen-recording\scripts\record_screen.ps1" -Duration "00:45:00" -Output "C:\Users\jinye\Documents\Yejin\AI workshop\videos\demo.mp4" -Profile balanced
```

Silent recording:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\jinye\.codex\skills\jy-screen-recording\scripts\record_screen.ps1" -Duration "00:10:00" -Output "C:\Users\jinye\Documents\Yejin\AI workshop\videos\silent-demo.mp4" -Profile small -NoAudio
```

List available DirectShow audio devices:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\jinye\.codex\skills\jy-screen-recording\scripts\record_screen.ps1" -ListAudioDevices
```
