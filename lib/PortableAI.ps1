# Portable local inference. Loading this file does not launch a process or access the network.

function Initialize-PortableAINative {
    if ('Pulse.PortableNative' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Net;
using System.Runtime.InteropServices;
namespace Pulse {
    public static class PortableNative {
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        struct FindData {
            public uint Attributes; public System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
            public uint SizeHigh, SizeLow, Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=14)] public string AlternateName;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr FindFirstFileW(string name, out FindData data);
        [DllImport("kernel32.dll", SetLastError=true)] static extern bool FindClose(IntPtr handle);
        [DllImport("iphlpapi.dll", SetLastError=true)]
        static extern uint GetExtendedTcpTable(IntPtr table, ref int size, bool order, int family, int tableClass, uint reserved);
        public static bool IsNameSurrogate(string path) {
            FindData d; IntPtr h = FindFirstFileW(path, out d);
            if (h == new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            try { return (d.Attributes & 0x400u) != 0 && (d.Reserved0 & 0x20000000u) != 0; }
            finally { FindClose(h); }
        }
        // Return 0 when absent, -1 for an ambiguous or non-loopback listener.
        public static int ListenerOwner(int port) {
            for (int attempt = 0; attempt < 4; attempt++) {
                int size = 0; uint result = GetExtendedTcpTable(IntPtr.Zero, ref size, false, 2, 3, 0);
                if (result != 122 || size < 4 || size > 16777216) throw new InvalidOperationException("Cannot inspect listeners.");
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try {
                    result = GetExtendedTcpTable(buffer, ref size, false, 2, 3, 0);
                    if (result == 122) continue;
                    if (result != 0) throw new InvalidOperationException("Cannot inspect listeners.");
                    int count = Marshal.ReadInt32(buffer); int owner = 0;
                    if (count < 0 || count > (size - 4) / 24) throw new InvalidOperationException("Invalid listener table.");
                    uint loopback = BitConverter.ToUInt32(IPAddress.Loopback.GetAddressBytes(), 0);
                    for (int i = 0; i < count; i++) {
                        int offset = 4 + i * 24;
                        uint address = unchecked((uint)Marshal.ReadInt32(buffer, offset + 4));
                        uint raw = unchecked((uint)Marshal.ReadInt32(buffer, offset + 8));
                        int p = (int)(((raw & 255) << 8) | ((raw >> 8) & 255));
                        if (p != port) continue;
                        int pid = Marshal.ReadInt32(buffer, offset + 20);
                        if (address != loopback || pid <= 0 || (owner != 0 && owner != pid)) return -1;
                        owner = pid;
                    }
                    return owner;
                } finally { Marshal.FreeHGlobal(buffer); }
            }
            throw new InvalidOperationException("Cannot inspect listeners.");
        }
    }
}
'@ -ErrorAction Stop
}

function Assert-PortableAIPath {
    param([Parameter(Mandatory=$true)][string]$Path, [switch]$Directory)
    $full = [IO.Path]::GetFullPath($Path)
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if ($Directory -and -not $item.PSIsContainer) { throw 'Portable AI directory is missing.' }
    if (-not $Directory -and $item.PSIsContainer) { throw 'Portable AI file is missing.' }
    Initialize-PortableAINative
    $current = $full
    $root = [IO.Path]::GetPathRoot($full).TrimEnd('\')
    while ($current -and $current.TrimEnd('\') -ne $root) {
        if ([Pulse.PortableNative]::IsNameSurrogate($current)) { throw 'Portable AI paths cannot contain links or junctions.' }
        $current = [IO.Path]::GetDirectoryName($current.TrimEnd('\'))
    }
    return $full
}

function Get-PortableAIModels {
    param([Parameter(Mandatory=$true)][string]$AppRoot)
    $dir = Join-Path $AppRoot 'ai\models'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return }
    $null = Assert-PortableAIPath -Path $dir -Directory
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.gguf' -File -ErrorAction Stop | Sort-Object Name)) {
        if ($file.Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._ -]{0,180}\.gguf$') { continue }
        try { $null = Assert-PortableAIPath -Path $file.FullName; $file.Name } catch { continue }
    }
}

function Get-PortableAIListenerOwner {
    param([int]$Port)
    Initialize-PortableAINative
    return [Pulse.PortableNative]::ListenerOwner($Port)
}

function Assert-PortableAIReady {
    param([Parameter(Mandatory=$true)]$Handle)
    if ($null -eq $Handle.Process -or $Handle.Port -notmatch '^\d+$' -or [int]$Handle.Port -lt 1 -or [int]$Handle.Port -gt 65535 -or $Handle.Token -cnotmatch '^[0-9a-f]{64}$') { throw 'The portable AI session is invalid.' }
    try {
        if ($Handle.Process.HasExited -or $Handle.Process.Id -ne $Handle.ProcessId) { throw 'Stopped' }
        if ((Get-PortableAIListenerOwner -Port ([int]$Handle.Port)) -ne [int]$Handle.ProcessId) { throw 'Listener mismatch' }
    } catch { throw 'The portable AI server is not running on its verified local port.' }
}

function Stop-PortableAI {
    param($Handle)
    if ($null -eq $Handle -or $null -eq $Handle.Process) { return }
    try {
        if ($Handle.Process.Id -ne $Handle.ProcessId) { throw 'Invalid process' }
        if (-not $Handle.Process.HasExited) {
            $Handle.Process.Kill()
            if (-not $Handle.Process.WaitForExit(2000)) { throw 'Still running' }
        }
    } catch { throw 'The portable AI server could not be stopped.' }
}

function Stop-PortableAIStartupFailure {
    param($Handle, [hashtable]$OwnershipSlot)
    if ($null -eq $Handle) { return }
    try {
        Stop-PortableAI -Handle $Handle
        if ($null -ne $OwnershipSlot -and [object]::ReferenceEquals($OwnershipSlot.Handle, $Handle)) {
            $OwnershipSlot.Handle = $null
        }
    } catch {
        # Keep the handle in the shared slot so the UI can offer another stop.
    }
}

function Start-PortableAI {
    param([Parameter(Mandatory=$true)][string]$AppRoot, [Parameter(Mandatory=$true)][string]$ModelFile, [hashtable]$OwnershipSlot, [switch]$SelfTest)
    if ($ModelFile -notmatch '^[A-Za-z0-9][A-Za-z0-9._ -]{0,180}\.gguf$' -or [IO.Path]::GetFileName($ModelFile) -cne $ModelFile) { throw 'Select a valid local GGUF model file.' }
    $exe = Assert-PortableAIPath -Path (Join-Path $AppRoot 'ai\runtime\llama-server.exe')
    $model = Assert-PortableAIPath -Path (Join-Path (Join-Path $AppRoot 'ai\models') $ModelFile)
    if ($SelfTest) { return }
    if ($null -eq $OwnershipSlot -or -not $OwnershipSlot.IsSynchronized -or $OwnershipSlot.Handle) {
        throw 'A free shared process ownership slot is required.'
    }
    $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
    try { $listener.Start(); $port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port } finally { $listener.Stop() }
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $token = ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
    $process = $null; $handle = $null; $ready = $false
    try {
        if ($exe.Contains('"') -or $model.Contains('"')) { throw 'Invalid portable AI path.' }
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = $exe
        $start.WorkingDirectory = [IO.Path]::GetDirectoryName($exe)
        $start.Arguments = '-m "{0}" --host 127.0.0.1 --port {1} --api-key {2} --alias pulse-local -c 2048 -t 2 -ngl 0 --log-disable' -f $model, $port, $token
        $start.UseShellExecute = $false; $start.CreateNoWindow = $true; $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
        $process = [Diagnostics.Process]::Start($start)
        if ($null -eq $process) { throw 'The local AI server could not be started.' }
        $handle = @{ Process = $process; ProcessId = $process.Id; Port = $port; Token = $token; ModelFile = $ModelFile }
        $OwnershipSlot.Handle = $handle
        $deadline = [DateTime]::UtcNow.AddSeconds(45)
        while ([DateTime]::UtcNow -lt $deadline) {
            if ($process.HasExited) { throw 'The local AI server stopped while loading.' }
            $owner = Get-PortableAIListenerOwner -Port $port
            if ($owner -ne 0 -and $owner -ne $process.Id) { throw 'The local AI port is in use by another process.' }
            if ($owner -eq $process.Id) {
                try {
                    $request = [Net.HttpWebRequest]::Create("http://127.0.0.1:$port/health")
                    $request.Proxy = $null; $request.AllowAutoRedirect = $false; $request.Timeout = 1000; $request.ReadWriteTimeout = 1000
                    $request.Headers[[Net.HttpRequestHeader]::Authorization] = 'Bearer ' + $token
                    $response = $request.GetResponse()
                    try { $healthy = [int]$response.StatusCode -eq 200 } finally { $response.Close() }
                    if ($healthy) { Assert-PortableAIReady -Handle $handle; $ready = $true; return $handle }
                } catch [Net.WebException] { if ($_.Exception.Response) { $_.Exception.Response.Close() } }
            }
            Start-Sleep -Milliseconds 250
        }
        throw 'The local AI server did not become ready within 45 seconds.'
    } finally { if (-not $ready -and $null -ne $handle) { Stop-PortableAIStartupFailure -Handle $handle -OwnershipSlot $OwnershipSlot } }
}
