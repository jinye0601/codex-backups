<#
Record the screen with audio to a reasonably small MP4 file with FFmpeg.

Use only for screen content you own or have permission to record.
This script does not log in to websites, bypass DRM, or download protected media.

Examples:
  .\record_screen.ps1
  .\record_screen.ps1 -Duration "02:00:00" -Output ".\videos\lecture.mp4"
  .\record_screen.ps1 -Profile tiny -Duration "02:00:00"
  .\record_screen.ps1 -ListAudioDevices
  .\record_screen.ps1 -AudioDevice "Stereo Mix (Realtek(R) Audio)"
  .\record_screen.ps1 -AudioDevice "Microphone Array (Realtek(R) Audio)"
  .\record_screen.ps1 -NoAudio
#>

param(
    [string]$Output = ".\videos\screen_recording.mp4",
    [string]$Duration = "03:00:00",
    [ValidateSet("tiny", "small", "balanced")]
    [string]$Profile = "small",
    [string]$AudioDevice = "system",
    [switch]$NoAudio,
    [switch]$ListAudioDevices
)

$ErrorActionPreference = "Stop"

$ffmpeg = Get-Command ffmpeg -ErrorAction SilentlyContinue
$ffmpegPath = $null
if ($ffmpeg) {
    $ffmpegPath = $ffmpeg.Source
} else {
    $wingetFfmpeg = Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter ffmpeg.exe -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if ($wingetFfmpeg) {
        $ffmpegPath = $wingetFfmpeg
    }
}

if (-not $ffmpegPath) {
    Write-Host "FFmpeg was not found on PATH." -ForegroundColor Yellow
    Write-Host "Install it first, then reopen PowerShell. For example:"
    Write-Host "  winget install Gyan.FFmpeg"
    Write-Host ""
    Write-Host "After installing, run this script again."
    exit 1
}

function Invoke-FfmpegListDevices {
    param(
        [string]$FfmpegPath
    )

    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $FfmpegPath
    $processInfo.Arguments = "-hide_banner -list_devices true -f dshow -i dummy"
    $processInfo.UseShellExecute = $false
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo
    [void]$process.Start()
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    return ($stdout + "`n" + $stderr)
}

function Add-RecordingPowerSettingsType {
    if ("RecordingPowerSettings" -as [type]) {
        return
    }

    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class RecordingPowerSettings
{
    [Flags]
    private enum ExecutionState : uint
    {
        ES_CONTINUOUS = 0x80000000,
        ES_SYSTEM_REQUIRED = 0x00000001,
        ES_DISPLAY_REQUIRED = 0x00000002
    }

    [DllImport("kernel32.dll")]
    private static extern ExecutionState SetThreadExecutionState(ExecutionState esFlags);

    public static void KeepAwake()
    {
        SetThreadExecutionState(ExecutionState.ES_CONTINUOUS | ExecutionState.ES_SYSTEM_REQUIRED | ExecutionState.ES_DISPLAY_REQUIRED);
    }

    public static void Restore()
    {
        SetThreadExecutionState(ExecutionState.ES_CONTINUOUS);
    }
}
"@
}

function Add-WasapiLoopbackRecorderType {
    if ("WasapiLoopbackRecorder" -as [type]) {
        return
    }

    Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

public sealed class WasapiLoopbackRecorder : IDisposable
{
    private Thread thread;
    private volatile bool stopRequested;
    private Exception captureException;
    private ManualResetEventSlim readyEvent;
    private string outputPath;

    public void Start(string path)
    {
        outputPath = path;
        stopRequested = false;
        captureException = null;
        readyEvent = new ManualResetEventSlim(false);
        thread = new Thread(CaptureThread);
        thread.IsBackground = true;
        thread.SetApartmentState(ApartmentState.MTA);
        thread.Start();

        if (!readyEvent.Wait(10000))
        {
            throw new Exception("Timed out while starting WASAPI loopback capture.");
        }

        if (captureException != null)
        {
            throw new Exception("Failed to start WASAPI loopback capture.", captureException);
        }
    }

    public void Stop()
    {
        stopRequested = true;
        if (thread != null)
        {
            thread.Join();
            thread = null;
        }

        if (captureException != null)
        {
            throw new Exception("WASAPI loopback capture failed.", captureException);
        }
    }

    public void Dispose()
    {
        Stop();
        if (readyEvent != null)
        {
            readyEvent.Dispose();
            readyEvent = null;
        }
    }

    private void CaptureThread()
    {
        IMMDeviceEnumerator enumerator = null;
        IMMDevice device = null;
        IAudioClient audioClient = null;
        IAudioCaptureClient captureClient = null;
        IntPtr mixFormatPtr = IntPtr.Zero;
        FileStream stream = null;
        BinaryWriter writer = null;
        bool audioStarted = false;

        try
        {
            enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            Check(enumerator.GetDefaultAudioEndpoint(EDataFlow.eRender, ERole.eConsole, out device), "GetDefaultAudioEndpoint");

            Guid audioClientGuid = typeof(IAudioClient).GUID;
            object audioClientObject;
            Check(device.Activate(ref audioClientGuid, CLSCTX.CLSCTX_ALL, IntPtr.Zero, out audioClientObject), "Activate IAudioClient");
            audioClient = (IAudioClient)audioClientObject;

            Check(audioClient.GetMixFormat(out mixFormatPtr), "GetMixFormat");
            WaveFormatEx mixFormat = (WaveFormatEx)Marshal.PtrToStructure(mixFormatPtr, typeof(WaveFormatEx));
            SourceFormat sourceFormat = SourceFormat.FromWaveFormat(mixFormatPtr, mixFormat);

            Guid sessionGuid = Guid.Empty;
            Check(audioClient.Initialize(
                AUDCLNT_SHAREMODE.AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS.AUDCLNT_STREAMFLAGS_LOOPBACK,
                10000000,
                0,
                mixFormatPtr,
                ref sessionGuid), "Initialize");

            Guid captureClientGuid = typeof(IAudioCaptureClient).GUID;
            object captureClientObject;
            Check(audioClient.GetService(ref captureClientGuid, out captureClientObject), "GetService IAudioCaptureClient");
            captureClient = (IAudioCaptureClient)captureClientObject;

            stream = new FileStream(outputPath, FileMode.Create, FileAccess.Write, FileShare.Read);
            writer = new BinaryWriter(stream);
            WavWriter.WritePlaceholderHeader(writer, mixFormat.nChannels, mixFormat.nSamplesPerSec);

            Check(audioClient.Start(), "Start");
            audioStarted = true;
            readyEvent.Set();

            long dataBytes = 0;
            byte[] sourceBuffer = null;
            byte[] pcmBuffer = null;
            long audioClock = Stopwatch.GetTimestamp();

            while (!stopRequested)
            {
                uint packetFrames;
                Check(captureClient.GetNextPacketSize(out packetFrames), "GetNextPacketSize");
                if (packetFrames == 0)
                {
                    Thread.Sleep(10);
                    int silentFrames = (int)(((Stopwatch.GetTimestamp() - audioClock) * (long)mixFormat.nSamplesPerSec) / Stopwatch.Frequency);
                    if (silentFrames > 0)
                    {
                        int outputBytes = checked(silentFrames * mixFormat.nChannels * 2);
                        if (pcmBuffer == null || pcmBuffer.Length < outputBytes)
                        {
                            pcmBuffer = new byte[outputBytes];
                        }

                        Array.Clear(pcmBuffer, 0, outputBytes);
                        writer.Write(pcmBuffer, 0, outputBytes);
                        dataBytes += outputBytes;
                        audioClock += ((long)silentFrames * Stopwatch.Frequency) / mixFormat.nSamplesPerSec;
                    }
                    continue;
                }

                while (packetFrames > 0)
                {
                    IntPtr data;
                    uint framesToRead;
                    AudioClientBufferFlags flags;
                    ulong devicePosition;
                    ulong qpcPosition;
                    Check(captureClient.GetBuffer(out data, out framesToRead, out flags, out devicePosition, out qpcPosition), "GetBuffer");

                    try
                    {
                        int outputBytes = checked((int)framesToRead * mixFormat.nChannels * 2);
                        if (pcmBuffer == null || pcmBuffer.Length < outputBytes)
                        {
                            pcmBuffer = new byte[outputBytes];
                        }

                        if ((flags & AudioClientBufferFlags.Silent) == AudioClientBufferFlags.Silent)
                        {
                            Array.Clear(pcmBuffer, 0, outputBytes);
                        }
                        else
                        {
                            int sourceBytes = checked((int)framesToRead * mixFormat.nBlockAlign);
                            if (sourceBuffer == null || sourceBuffer.Length < sourceBytes)
                            {
                                sourceBuffer = new byte[sourceBytes];
                            }
                            Marshal.Copy(data, sourceBuffer, 0, sourceBytes);
                            ConvertToPcm16(sourceBuffer, pcmBuffer, (int)framesToRead, mixFormat.nChannels, sourceFormat);
                        }

                        writer.Write(pcmBuffer, 0, outputBytes);
                        dataBytes += outputBytes;
                        audioClock += ((long)framesToRead * Stopwatch.Frequency) / mixFormat.nSamplesPerSec;
                    }
                    finally
                    {
                        Check(captureClient.ReleaseBuffer(framesToRead), "ReleaseBuffer");
                    }

                    Check(captureClient.GetNextPacketSize(out packetFrames), "GetNextPacketSize");
                }
            }

            if (audioStarted)
            {
                audioClient.Stop();
                audioStarted = false;
            }

            WavWriter.FinalizeHeader(writer, dataBytes);
        }
        catch (Exception ex)
        {
            captureException = ex;
            if (readyEvent != null)
            {
                readyEvent.Set();
            }
        }
        finally
        {
            try
            {
                if (audioStarted && audioClient != null)
                {
                    audioClient.Stop();
                }
            }
            catch { }

            if (writer != null) writer.Dispose();
            if (stream != null) stream.Dispose();
            if (mixFormatPtr != IntPtr.Zero) Marshal.FreeCoTaskMem(mixFormatPtr);
            if (captureClient != null) Marshal.ReleaseComObject(captureClient);
            if (audioClient != null) Marshal.ReleaseComObject(audioClient);
            if (device != null) Marshal.ReleaseComObject(device);
            if (enumerator != null) Marshal.ReleaseComObject(enumerator);
        }
    }

    private static void ConvertToPcm16(byte[] source, byte[] destination, int frames, int channels, SourceFormat format)
    {
        int sourceIndex = 0;
        int destinationIndex = 0;
        int samples = frames * channels;

        for (int i = 0; i < samples; i++)
        {
            short value;
            if (format.IsFloat)
            {
                float sample = BitConverter.ToSingle(source, sourceIndex);
                if (sample > 1f) sample = 1f;
                if (sample < -1f) sample = -1f;
                value = (short)Math.Round(sample * 32767f);
            }
            else
            {
                switch (format.BytesPerSample)
                {
                    case 1:
                        value = (short)((source[sourceIndex] - 128) << 8);
                        break;
                    case 2:
                        value = BitConverter.ToInt16(source, sourceIndex);
                        break;
                    case 3:
                        int sample24 = source[sourceIndex] | (source[sourceIndex + 1] << 8) | (source[sourceIndex + 2] << 16);
                        if ((sample24 & 0x800000) != 0) sample24 |= unchecked((int)0xFF000000);
                        value = (short)(sample24 >> 8);
                        break;
                    case 4:
                        value = (short)(BitConverter.ToInt32(source, sourceIndex) >> 16);
                        break;
                    default:
                        throw new NotSupportedException("Unsupported PCM sample size: " + format.BytesPerSample);
                }
            }

            destination[destinationIndex++] = (byte)(value & 0xFF);
            destination[destinationIndex++] = (byte)((value >> 8) & 0xFF);
            sourceIndex += format.BytesPerSample;
        }
    }

    private static void Check(int hr, string operation)
    {
        if (hr < 0)
        {
            Marshal.ThrowExceptionForHR(hr);
        }
    }

    private struct SourceFormat
    {
        public bool IsFloat;
        public int BytesPerSample;

        public static SourceFormat FromWaveFormat(IntPtr ptr, WaveFormatEx format)
        {
            ushort tag = format.wFormatTag;
            if (tag == 0xFFFE && format.cbSize >= 22)
            {
                tag = (ushort)Marshal.ReadInt32(ptr, 24);
            }

            SourceFormat result = new SourceFormat();
            result.IsFloat = tag == 3;
            result.BytesPerSample = format.wBitsPerSample / 8;

            if (result.BytesPerSample <= 0 || result.BytesPerSample > 4)
            {
                throw new NotSupportedException("Unsupported audio bit depth: " + format.wBitsPerSample);
            }

            if (!result.IsFloat && tag != 1)
            {
                throw new NotSupportedException("Unsupported audio format tag: " + tag);
            }

            return result;
        }
    }

    private static class WavWriter
    {
        public static void WritePlaceholderHeader(BinaryWriter writer, ushort channels, uint sampleRate)
        {
            WriteAscii(writer, "RIFF");
            writer.Write((uint)0);
            WriteAscii(writer, "WAVE");
            WriteAscii(writer, "fmt ");
            writer.Write((uint)16);
            writer.Write((ushort)1);
            writer.Write(channels);
            writer.Write(sampleRate);
            writer.Write((uint)(sampleRate * channels * 2));
            writer.Write((ushort)(channels * 2));
            writer.Write((ushort)16);
            WriteAscii(writer, "data");
            writer.Write((uint)0);
        }

        public static void FinalizeHeader(BinaryWriter writer, long dataBytes)
        {
            if (dataBytes > UInt32.MaxValue - 36)
            {
                throw new InvalidOperationException("Captured WAV audio is too large.");
            }

            writer.Flush();
            Stream stream = writer.BaseStream;
            stream.Seek(4, SeekOrigin.Begin);
            writer.Write((uint)(36 + dataBytes));
            stream.Seek(40, SeekOrigin.Begin);
            writer.Write((uint)dataBytes);
            stream.Seek(0, SeekOrigin.End);
            writer.Flush();
        }

        private static void WriteAscii(BinaryWriter writer, string text)
        {
            writer.Write(System.Text.Encoding.ASCII.GetBytes(text));
        }
    }

    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class MMDeviceEnumerator { }

    private enum EDataFlow
    {
        eRender = 0,
        eCapture = 1,
        eAll = 2
    }

    private enum ERole
    {
        eConsole = 0,
        eMultimedia = 1,
        eCommunications = 2
    }

    [Flags]
    private enum CLSCTX
    {
        CLSCTX_INPROC_SERVER = 0x1,
        CLSCTX_INPROC_HANDLER = 0x2,
        CLSCTX_LOCAL_SERVER = 0x4,
        CLSCTX_REMOTE_SERVER = 0x10,
        CLSCTX_ALL = CLSCTX_INPROC_SERVER | CLSCTX_INPROC_HANDLER | CLSCTX_LOCAL_SERVER | CLSCTX_REMOTE_SERVER
    }

    private enum AUDCLNT_SHAREMODE
    {
        AUDCLNT_SHAREMODE_SHARED = 0,
        AUDCLNT_SHAREMODE_EXCLUSIVE = 1
    }

    [Flags]
    private enum AUDCLNT_STREAMFLAGS
    {
        AUDCLNT_STREAMFLAGS_LOOPBACK = 0x00020000
    }

    [Flags]
    private enum AudioClientBufferFlags
    {
        None = 0,
        DataDiscontinuity = 0x1,
        Silent = 0x2,
        TimestampError = 0x4
    }

    [StructLayout(LayoutKind.Sequential, Pack = 2)]
    private struct WaveFormatEx
    {
        public ushort wFormatTag;
        public ushort nChannels;
        public uint nSamplesPerSec;
        public uint nAvgBytesPerSec;
        public ushort nBlockAlign;
        public ushort wBitsPerSample;
        public ushort cbSize;
    }

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(EDataFlow dataFlow, uint dwStateMask, IntPtr ppDevices);
        int GetDefaultAudioEndpoint(EDataFlow dataFlow, ERole role, out IMMDevice ppEndpoint);
        int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string pwstrId, out IMMDevice ppDevice);
        int RegisterEndpointNotificationCallback(IntPtr pClient);
        int UnregisterEndpointNotificationCallback(IntPtr pClient);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMMDevice
    {
        int Activate(ref Guid iid, CLSCTX dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
        int OpenPropertyStore(uint stgmAccess, IntPtr ppProperties);
        int GetId(out IntPtr ppstrId);
        int GetState(out uint pdwState);
    }

    [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioClient
    {
        int Initialize(AUDCLNT_SHAREMODE ShareMode, AUDCLNT_STREAMFLAGS StreamFlags, long hnsBufferDuration, long hnsPeriodicity, IntPtr pFormat, ref Guid AudioSessionGuid);
        int GetBufferSize(out uint pNumBufferFrames);
        int GetStreamLatency(out long phnsLatency);
        int GetCurrentPadding(out uint pNumPaddingFrames);
        int IsFormatSupported(AUDCLNT_SHAREMODE ShareMode, IntPtr pFormat, out IntPtr ppClosestMatch);
        int GetMixFormat(out IntPtr ppDeviceFormat);
        int GetDevicePeriod(out long phnsDefaultDevicePeriod, out long phnsMinimumDevicePeriod);
        int Start();
        int Stop();
        int Reset();
        int SetEventHandle(IntPtr eventHandle);
        int GetService(ref Guid riid, [MarshalAs(UnmanagedType.IUnknown)] out object ppv);
    }

    [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioCaptureClient
    {
        int GetBuffer(out IntPtr ppData, out uint pNumFramesToRead, out AudioClientBufferFlags pdwFlags, out ulong pu64DevicePosition, out ulong pu64QPCPosition);
        int ReleaseBuffer(uint NumFramesRead);
        int GetNextPacketSize(out uint pNumFramesInNextPacket);
    }
}
"@
}

if ($ListAudioDevices) {
    Write-Host (Invoke-FfmpegListDevices -FfmpegPath $ffmpegPath)
    exit 0
}

function Get-AudioDevices {
    param(
        [string]$FfmpegPath
    )

    $deviceOutput = Invoke-FfmpegListDevices -FfmpegPath $FfmpegPath

    $devices = @()
    $currentDevice = $null
    foreach ($line in ($deviceOutput -split "`r?`n")) {
        if ($line -match '"(?<Name>[^"]+)"\s+\(audio\)') {
            $currentDevice = [PSCustomObject]@{
                Name = $Matches.Name
                AlternativeName = ""
                InputName = $Matches.Name
            }
            $devices += $currentDevice
        } elseif ($currentDevice -and $line -match 'Alternative name "(?<AlternativeName>[^"]+)"') {
            $currentDevice.AlternativeName = $Matches.AlternativeName
            $currentDevice.InputName = $Matches.AlternativeName
        }
    }
    return $devices
}

function Select-SystemAudioDevice {
    param(
        [object[]]$Devices
    )

    if (-not $Devices -or $Devices.Count -eq 0) {
        return ""
    }

    $systemAudioPatterns = @(
        "Stereo Mix",
        (-join @([char]0x7ACB, [char]0x4F53, [char]0x58F0, [char]0x6DF7, [char]0x97F3)),
        "What U Hear",
        "virtual-audio-capturer",
        "CABLE Output",
        "VB-Audio",
        "Voicemeeter Output",
        "ToDesk Virtual Audio"
    )

    foreach ($pattern in $systemAudioPatterns) {
        $match = $Devices | Where-Object {
            $_.Name -like "*$pattern*" -or $_.InputName -like "*$pattern*"
        } | Select-Object -First 1
        if ($match) {
            return $match
        }
    }

    return ""
}

function Select-FirstAudioDevice {
    param(
        [object[]]$Devices
    )

    if (-not $Devices -or $Devices.Count -eq 0) {
        return ""
    }

    return $Devices[0]
}

function Resolve-AudioDevice {
    param(
        [object[]]$Devices,
        [string]$DeviceName
    )

    $match = $Devices | Where-Object {
        $_.Name -eq $DeviceName -or $_.AlternativeName -eq $DeviceName -or $_.InputName -eq $DeviceName
    } | Select-Object -First 1

    if ($match) {
        return $match
    }

    return [PSCustomObject]@{
        Name = $DeviceName
        AlternativeName = ""
        InputName = $DeviceName
    }
}

function ConvertTo-CommandLineArgument {
    param(
        [string]$Argument
    )

    if ($null -eq $Argument -or $Argument.Length -eq 0) {
        return '""'
    }

    if ($Argument -notmatch '[\s"]') {
        return $Argument
    }

    $result = '"'
    $backslashes = 0
    foreach ($char in $Argument.ToCharArray()) {
        if ($char -eq '\') {
            $backslashes++
        } elseif ($char -eq '"') {
            $result += ('\' * ($backslashes * 2 + 1))
            $result += '"'
            $backslashes = 0
        } else {
            if ($backslashes -gt 0) {
                $result += ('\' * $backslashes)
                $backslashes = 0
            }
            $result += $char
        }
    }

    if ($backslashes -gt 0) {
        $result += ('\' * ($backslashes * 2))
    }

    $result += '"'
    return $result
}

function Start-FfmpegRecording {
    param(
        [string]$FfmpegPath,
        [string[]]$Arguments
    )

    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $FfmpegPath
    $processInfo.Arguments = (($Arguments | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join " ")
    $processInfo.UseShellExecute = $false
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $false
    $processInfo.RedirectStandardError = $false
    $processInfo.CreateNoWindow = $false

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $processInfo
    [void]$process.Start()

    $stoppedByF8 = $false
    while (-not $process.WaitForExit(200)) {
        $keyAvailable = $false
        try {
            $keyAvailable = [Console]::KeyAvailable
        } catch {
            $keyAvailable = $false
        }

        if ($keyAvailable) {
            $key = [Console]::ReadKey($true)
            if ($key.Key -eq [ConsoleKey]::F8) {
                $stoppedByF8 = $true
                Write-Host ""
                Write-Host "F8 detected. Finishing recording and muxing audio/video..." -ForegroundColor Yellow
                try {
                    $process.StandardInput.WriteLine("q")
                    $process.StandardInput.Flush()
                } catch {
                }

                if (-not $process.WaitForExit(15000)) {
                    throw "FFmpeg did not stop after F8."
                }
                break
            }
        }
    }

    if (-not $process.HasExited) {
        $process.WaitForExit()
    }

    return [PSCustomObject]@{
        ExitCode = $process.ExitCode
        StoppedByF8 = $stoppedByF8
    }
}

switch ($Profile) {
    "tiny" {
        $fps = "8"
        $height = "540"
        $crf = "34"
        $audioBitrate = "48k"
        $preset = "ultrafast"
    }
    "small" {
        $fps = "10"
        $height = "720"
        $crf = "31"
        $audioBitrate = "64k"
        $preset = "ultrafast"
    }
    "balanced" {
        $fps = "15"
        $height = "720"
        $crf = "28"
        $audioBitrate = "96k"
        $preset = "ultrafast"
    }
}

$useSystemLoopback = $false
$resolvedAudioDevice = $null
if (-not $NoAudio) {
    $audioName = $AudioDevice.Trim()
    if ($audioName.Length -eq 0 -or $audioName.Equals("system", [StringComparison]::OrdinalIgnoreCase)) {
        $useSystemLoopback = $true
    } elseif ($audioName.Equals("auto", [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "Detecting audio input..." -ForegroundColor Cyan
        $audioDevices = Get-AudioDevices -FfmpegPath $ffmpegPath
        $resolvedAudioDevice = Select-SystemAudioDevice -Devices $audioDevices
        if (-not $resolvedAudioDevice) {
            $resolvedAudioDevice = Select-FirstAudioDevice -Devices $audioDevices
            if ($resolvedAudioDevice) {
                Write-Host "No system audio device was detected. Falling back to: $($resolvedAudioDevice.Name)" -ForegroundColor Yellow
            } else {
                Write-Host "No DirectShow audio input was detected. Recording video without sound." -ForegroundColor Yellow
            }
        }
    } else {
        $audioDevices = Get-AudioDevices -FfmpegPath $ffmpegPath
        $resolvedAudioDevice = Resolve-AudioDevice -Devices $audioDevices -DeviceName $audioName
    }
}

$outputParent = Split-Path -Parent $Output
if ([string]::IsNullOrWhiteSpace($outputParent)) {
    $outputParent = "."
}

if (-not (Test-Path -LiteralPath $outputParent)) {
    New-Item -ItemType Directory -Force -Path $outputParent | Out-Null
}

$outputParentPath = (Resolve-Path -LiteralPath $outputParent).Path
$outputLeaf = Split-Path -Leaf $Output
if ([string]::IsNullOrWhiteSpace($outputLeaf)) {
    throw "Output must be a file path."
}

$finalOutput = Join-Path $outputParentPath $outputLeaf
$recordOutput = $finalOutput
$tempVideo = $null
$tempAudio = $null

if ($useSystemLoopback) {
    $tempStem = Join-Path $outputParentPath ("." + [IO.Path]::GetFileNameWithoutExtension($outputLeaf) + "." + [Guid]::NewGuid().ToString("N"))
    $tempVideo = "$tempStem.video.mp4"
    $tempAudio = "$tempStem.audio.wav"
    $recordOutput = $tempVideo
}

$argsList = @(
    "-hide_banner",
    "-loglevel", "warning",
    "-y",
    "-use_wallclock_as_timestamps", "1",
    "-f", "gdigrab",
    "-framerate", $fps,
    "-draw_mouse", "1",
    "-i", "desktop"
)

if (-not $useSystemLoopback -and $resolvedAudioDevice -and $resolvedAudioDevice.InputName.Trim().Length -gt 0) {
    $argsList += @(
        "-f", "dshow",
        "-i", "audio=$($resolvedAudioDevice.InputName)"
    )
}

$argsList += @(
    "-t", $Duration,
    "-vf", "setpts=PTS-STARTPTS,fps=$fps,scale=-2:$height",
    "-c:v", "libx264",
    "-preset", $preset,
    "-crf", $crf,
    "-pix_fmt", "yuv420p"
)

if (-not $useSystemLoopback -and $resolvedAudioDevice -and $resolvedAudioDevice.InputName.Trim().Length -gt 0) {
    $argsList += @(
        "-c:a", "aac",
        "-b:a", $audioBitrate
    )
} else {
    $argsList += @("-an")
}

$argsList += @(
    "-movflags", "+faststart",
    $recordOutput
)

Write-Host "Recording screen..." -ForegroundColor Green
Write-Host "  Output:   $finalOutput"
Write-Host "  Duration: $Duration"
Write-Host "  Profile:  $Profile ($height p, $fps fps, CRF $crf)"
Write-Host "  Preset:   $preset"
if ($useSystemLoopback) {
    Write-Host "  Audio:    Windows default playback device (system loopback)"
} elseif ($resolvedAudioDevice -and $resolvedAudioDevice.InputName.Trim().Length -gt 0) {
    Write-Host "  Audio:    $($resolvedAudioDevice.Name)"
    if ($resolvedAudioDevice.AlternativeName.Trim().Length -gt 0) {
        Write-Host "  Audio ID: $($resolvedAudioDevice.AlternativeName)"
    }
} else {
    Write-Host "  Audio:    off"
}
Write-Host ""
Write-Host "Press F8 in this window to stop early and finish the MP4."
Write-Host ""

$loopbackRecorder = $null
$loopbackStopError = $null
$recordingStartedAt = Get-Date
$ffmpegExitCode = $null

Write-Host "  Started:  $($recordingStartedAt.ToString('yyyy-MM-dd HH:mm:ss'))"

try {
    Add-RecordingPowerSettingsType
    [RecordingPowerSettings]::KeepAwake()

    if ($useSystemLoopback) {
        Add-WasapiLoopbackRecorderType
        $loopbackRecorder = New-Object WasapiLoopbackRecorder
        $loopbackRecorder.Start($tempAudio)
    }

    $ffmpegResult = Start-FfmpegRecording -FfmpegPath $ffmpegPath -Arguments $argsList
    $ffmpegExitCode = $ffmpegResult.ExitCode
} finally {
    if ($loopbackRecorder) {
        try {
            $loopbackRecorder.Stop()
        } catch {
            $loopbackStopError = $_
        }
    }

    if ("RecordingPowerSettings" -as [type]) {
        [RecordingPowerSettings]::Restore()
    }
}

$recordingEndedAt = Get-Date
$recordingElapsed = $recordingEndedAt - $recordingStartedAt
$recordingElapsedText = "{0:00}:{1:00}:{2:00}" -f [Math]::Floor($recordingElapsed.TotalHours), $recordingElapsed.Minutes, $recordingElapsed.Seconds
Write-Host "  Ended:    $($recordingEndedAt.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Host "  Elapsed:  $recordingElapsedText"

if ($ffmpegExitCode -ne 0) {
    throw "FFmpeg exited with code $ffmpegExitCode."
}

if ($loopbackStopError) {
    throw $loopbackStopError
}

if ($useSystemLoopback) {
    if (-not (Test-Path -LiteralPath $tempAudio) -or (Get-Item -LiteralPath $tempAudio).Length -le 44) {
        throw "System audio capture produced no audio data."
    }

    Write-Host ""
    Write-Host "Muxing video and system audio..." -ForegroundColor Green

    $mergeArgsList = @(
        "-hide_banner",
        "-loglevel", "warning",
        "-y",
        "-i", $tempVideo,
        "-i", $tempAudio,
        "-map", "0:v:0",
        "-map", "1:a:0",
    "-c:v", "copy",
    "-c:a", "aac",
    "-b:a", $audioBitrate,
    "-movflags", "+faststart",
    $finalOutput
)

    & $ffmpegPath @mergeArgsList
    if ($LASTEXITCODE -ne 0) {
        throw "FFmpeg merge exited with code $LASTEXITCODE."
    }

    Remove-Item -LiteralPath $tempVideo, $tempAudio -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "Done: $finalOutput" -ForegroundColor Green
