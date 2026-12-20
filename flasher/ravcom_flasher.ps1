# RavCom Flasher – writes the node SD card (Orange Pi), flashes the ESP32 radio modems and updates nodes and modems.
# Always downloads the newest release from GitHub. Windows 10/11, PowerShell 5.1, run via RavCom-Flasher.bat.
# RavCom by Raviolimeister (RAV1805) – PolyForm Noncommercial 1.0.0, see NOTICE.

$ErrorActionPreference = 'Stop'
$FlasherVersion = '2.0'
$Repo = 'TheRaviolimeister/RavCom'
$Cache = Join-Path $env:LOCALAPPDATA 'RavCom\Flasher'
New-Item -ItemType Directory -Force -Path $Cache | Out-Null
$SettingsFile = Join-Path $Cache 'settings.json'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Net.Http
[Windows.Forms.Application]::EnableVisualStyles()

# ------------------------------------------------------------------ settings
$defaults = [ordered]@{
  Theme = 'System'            # System | Light | Dark
  ConsoleUser = 'root'
  ConsolePassword = 'lr2021node'
  WebPassword = 'lr2021node'
  ConsoleBaud = 1500000       # 1500000 | 500000 | 115200 (the Orange Pi UART can only do 1500000/n exactly)
  NodeAddress = ''            # extra address for network updates (besides 192.168.7.1 and 10.42.0.1)
  ForceUpdate = $false
}
$script:cfg = [ordered]@{}
foreach ($k in $defaults.Keys) { $script:cfg[$k] = $defaults[$k] }
if (Test-Path $SettingsFile) {
  try {
    $j = Get-Content -Raw -Encoding UTF8 $SettingsFile | ConvertFrom-Json
    foreach ($k in $defaults.Keys) { if ($null -ne $j.$k) { $script:cfg[$k] = $j.$k } }
  } catch { }
}
function Save-Settings { $script:cfg | ConvertTo-Json | Set-Content -Encoding UTF8 $SettingsFile }

# ------------------------------------------------------------------ worker (runs in a background runspace)
$worker = {
  param($sync, $job)
  $ErrorActionPreference = 'Stop'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  Add-Type -AssemblyName System.Net.Http
  function Log([string]$s) { [void]$sync.Log.Add($s) }
  function Prog([int]$p, [string]$s) { $sync.Pct = [Math]::Max(0, [Math]::Min(100, $p)); if ($s) { $sync.Status = $s } }
  function Check-Cancel { if ($sync.Cancel) { throw 'Cancelled' } }

  function Get-File([string]$url, [string]$dest, [string]$what) {
    if (Test-Path $dest) { return }
    Log ('Downloading {0} …' -f $what)
    $http = New-Object Net.Http.HttpClient
    $http.Timeout = [TimeSpan]::FromMinutes(60)
    $http.DefaultRequestHeaders.UserAgent.ParseAdd('RavCom-Flasher')
    $resp = $http.GetAsync($url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).Result
    if (-not $resp.IsSuccessStatusCode) { throw ("HTTP {0}: {1}" -f [int]$resp.StatusCode, $url) }
    $len = $resp.Content.Headers.ContentLength
    $in = $resp.Content.ReadAsStreamAsync().Result
    $tmp = "$dest.part"
    $out = [IO.File]::Create($tmp)
    $buf = New-Object byte[] (1MB); $done = 0L
    try {
      while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
        $out.Write($buf, 0, $n); $done += $n
        if ($len) { Prog ([int](100 * $done / $len)) ('{0}: {1:N1} / {2:N1} MB' -f $what, ($done / 1MB), ($len / 1MB)) }
        Check-Cancel
      }
    } finally { $out.Close(); $in.Close(); $http.Dispose() }
    Move-Item -Force $tmp $dest
  }

  function Test-Sha([string]$file, [string]$expected) {
    if (-not $expected) { Log 'Note: no checksum found in the release.'; return }
    Prog 0 'Checking checksum …'
    $h = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLower()
    if ($h -ne $expected.ToLower()) { Remove-Item -Force $file; throw 'Checksum mismatch – file deleted, please try again.' }
    Log ('Checksum ok ({0}…)' -f $h.Substring(0, 16))
  }

  function Get-Esptool {
    $et = Get-ChildItem -Recurse -Filter esptool.exe (Join-Path $job.Cache 'esptool') -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($et) { return $et }
    $rel = Invoke-RestMethod -UseBasicParsing -Headers @{ 'User-Agent' = 'RavCom-Flasher' } 'https://api.github.com/repos/espressif/esptool/releases/latest'
    $a = $rel.assets | Where-Object { $_.name -match 'windows-amd64\.zip$' } | Select-Object -First 1
    if (-not $a) { throw 'esptool for Windows not found' }
    $zip = Join-Path $job.Cache $a.name
    Get-File $a.browser_download_url $zip 'esptool'
    Expand-Archive -Force $zip (Join-Path $job.Cache 'esptool')
    Get-ChildItem -Recurse -Filter esptool.exe (Join-Path $job.Cache 'esptool') | Select-Object -First 1
  }

  function Invoke-Esptool([string]$exe, [string]$arguments) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $line = ''
    while (-not $p.StandardOutput.EndOfStream) {
      $c = [char]$p.StandardOutput.Read()
      if ($c -eq "`r" -or $c -eq "`n") {
        if ($line -match '\((\d+) ?%\)') { Prog ([int]$Matches[1]) ('Writing {0} %' -f $Matches[1]) }
        elseif ($line.Trim()) { Log $line.Trim() }
        $line = ''
      } else { $line += $c }
    }
    $p.WaitForExit()
    $err = $errTask.Result
    if ($p.ExitCode -ne 0) {
      if ($err) { Log $err.Trim() }
      throw 'esptool failed. Tip: hold BOOT on the ESP32, press RST, release BOOT and try again.'
    }
  }

  # ---------------- node console (USB-UART cable at the console socket)
  function Read-Until($sp, [string[]]$patterns, [double]$sec) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); $acc = ''
    while ($sw.Elapsed.TotalSeconds -lt $sec) {
      Check-Cancel
      $n = $sp.BytesToRead
      if ($n -gt 0) {
        $b = New-Object byte[] $n
        $k = $sp.Read($b, 0, $n)
        $acc += [Text.Encoding]::UTF8.GetString($b, 0, $k)
        foreach ($p in $patterns) { if ($acc -match $p) { return @{ Text = $acc; Hit = $p; M = $Matches } } }
      } else { Start-Sleep -Milliseconds 30 }
    }
    @{ Text = $acc; Hit = $null; M = $null }
  }
  function Send-Text($sp, [string]$s) { $b = [Text.Encoding]::UTF8.GetBytes($s); $sp.Write($b, 0, $b.Length) }
  function Invoke-Shell($sp, [string]$cmd, [double]$sec) {
    $sp.DiscardInBuffer()
    # the marker in the command line reads __E""X, the output reads __EX<code>__ – so the echo never matches
    Send-Text $sp ($cmd + '; echo __E""X$?__' + "`r")
    $r = Read-Until $sp @('__EX(\d+)__') $sec
    if (-not $r.Hit) { throw ('The node did not answer in time ({0}).' -f $cmd.Split(' ')[0]) }
    $out = $r.Text.Substring(0, $r.Text.IndexOf('__EX'))
    $lines = @($out -split "`r?`n" | ForEach-Object { ($_ -replace '^(# )+', '').TrimEnd() } | Where-Object { $_ -and $_ -notmatch '__E""X' })
    @{ Code = [int]$r.M[1]; Out = ($lines -join "`n") }
  }
  function Open-Console([string]$port) {
    $sp = New-Object IO.Ports.SerialPort $port, 115200, 'None', 8, 'One'
    $sp.DtrEnable = $false; $sp.RtsEnable = $false; $sp.Handshake = 'None'
    $sp.ReadTimeout = 500; $sp.WriteTimeout = 60000; $sp.WriteBufferSize = 65536
    $sp.Open()
    $sp
  }
  function Connect-Console($sp) {
    # end a serial bridge left over from the app ("node cable"), then log in
    $sp.Write([byte[]](0, 0x7F, 0x51, 0), 0, 4)
    Start-Sleep -Milliseconds 1500
    $sp.DiscardInBuffer()
    for ($i = 0; $i -lt 6; $i++) {
      Send-Text $sp "`r"
      $r = Read-Until $sp @('login:\s*$', 'Password:\s*$', '[#$]\s*$') 3
      if ($r.Hit -eq 'login:\s*$') {
        Send-Text $sp ($job.User + "`r"); $r = Read-Until $sp @('Password:\s*$') 6
      }
      if ($r.Hit -eq 'Password:\s*$') {
        Send-Text $sp ($job.Password + "`r"); $r = Read-Until $sp @('[#$]\s*$', 'incorrect') 12
        if ($r.Hit -eq 'incorrect') { throw 'Login failed – check user and password in Settings.' }
      }
      if ($r.Hit -eq '[#$]\s*$') {
        Send-Text $sp "stty -echo; export TERM=dumb PS1='# '`r"
        Start-Sleep -Milliseconds 600; $sp.DiscardInBuffer()
        return
      }
    }
    throw 'The node does not answer on this port. Is it switched on and finished starting? Is it the console port (CH340/CP2102)?'
  }
  function Get-NodeVersion($sp) {
    $r = Invoke-Shell $sp 'cat /opt/lr2021/package_version 2>/dev/null || sed -n "s/^VERSION = \"\(.*\)\"/service \1/p" /opt/lr2021/lr2021d.py' 15
    ($r.Out -split "`n")[-1].Trim()
  }
  function Send-Raw($sp, [byte[]]$data, [string]$dst, [int]$baud) {
    $n = $data.Length
    $limit = [int]([Math]::Ceiling($n * 10.0 / $baud * 3)) + 30
    $sp.DiscardInBuffer()
    # the node waits 2 s before answering, so that the PC is back at 115200 by then
    $cmd = 'stty {0} raw -echo; timeout {1} head -c {2} > {3}; stty 115200 sane -echo; sleep 2; echo __S""IZE$(stat -c %s {3} 2>/dev/null)__' -f $baud, $limit, $n, $dst
    Send-Text $sp ($cmd + "`r")
    Start-Sleep -Milliseconds 800
    $sp.BaudRate = $baud
    Start-Sleep -Milliseconds 300
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $ch = 16384
    try {
      for ($i = 0; $i -lt $n; $i += $ch) {
        $len = [Math]::Min($ch, $n - $i)
        $sp.Write($data, $i, $len)
        $kb = ($i + $len) / 1KB / [Math]::Max($sw.Elapsed.TotalSeconds, 0.1)
        Prog ([int](100 * ($i + $len) / $n)) ('Sending to the node: {0:N1} / {1:N1} MB · {2:N0} KB/s' -f (($i + $len) / 1MB), ($n / 1MB), $kb)
        if ($sync.Cancel) { Log ('Cancelled – the node console needs up to {0} s to return to normal.' -f $limit); throw 'Cancelled' }
      }
      while ($sp.BytesToWrite -gt 0) { Start-Sleep -Milliseconds 20 }
      Start-Sleep -Milliseconds 300
    } finally {
      $sp.BaudRate = 115200
    }
    Log ('Sent {0:N1} MB in {1:N0} s at {2} baud.' -f ($n / 1MB), $sw.Elapsed.TotalSeconds, $baud)
    $r = Read-Until $sp @('__SIZE(\d*)__') ($limit + 5)
    if (-not $r.Hit) { throw 'The node did not come back after the transfer.' }
    $got = 0; if ($r.M[1]) { $got = [long]$r.M[1] }
    $got
  }

  try {
    if ($job.Kind -eq 'esp') {
      # --- ESP32 over USB: full flash (erases settings) or update (keeps settings)
      $et = Get-Esptool
      $fw = Join-Path $job.Cache ("{0}-{1}" -f $job.Version, $job.Asset)
      Get-File $job.Url $fw ('firmware ESP32 {0}' -f $job.Role)
      Test-Sha $fw $job.Sha
      if ($job.Mode -eq 'update') {
        # merged image: bootloader 0x0, partitions 0x8000, NVS 0x9000 (settings), otadata 0xE000, app 0x10000.
        # The update writes from 0xE000 on: new app, boot slot reset to app0, settings in NVS stay.
        $all = [IO.File]::ReadAllBytes($fw)
        $part = Join-Path $job.Cache ("{0}-{1}.update" -f $job.Version, $job.Asset)
        $slice = New-Object byte[] ($all.Length - 0xE000)
        [Array]::Copy($all, 0xE000, $slice, 0, $slice.Length)
        [IO.File]::WriteAllBytes($part, $slice)
        Log ('Updating ESP32 {0} on {1} to {2} (settings are kept) …' -f $job.Role, $job.Port, $job.Version)
        Invoke-Esptool $et.FullName "--chip esp32s3 --port $($job.Port) --baud 460800 write-flash 0xE000 `"$part`""
        Remove-Item -Force $part -ErrorAction SilentlyContinue
      } else {
        Log ('Flashing ESP32 {0} on {1} (complete, settings are reset) …' -f $job.Role, $job.Port)
        Invoke-Esptool $et.FullName "--chip esp32s3 --port $($job.Port) --baud 460800 write-flash 0x0 `"$fw`""
      }
      Prog 100 'Done'
      Log 'DONE. Unplug and replug the USB cable (or press RST) to start the new firmware.'
    } elseif ($job.Kind -eq 'node-serial') {
      # --- node software over the console cable, fast: raw bytes at up to 1.5 MBaud instead of text
      $pkg = Join-Path $job.Cache $job.Asset
      Get-File $job.Url $pkg 'node update'
      Test-Sha $pkg $job.Sha
      $data = [IO.File]::ReadAllBytes($pkg)
      $want = (Get-FileHash -Algorithm SHA256 $pkg).Hash.ToLower()
      Prog 0 'Connecting to the node …'
      Log ('Opening {0} …' -f $job.Port)
      $sp = Open-Console $job.Port
      try {
        Connect-Console $sp
        $cur = Get-NodeVersion $sp
        Log ('Logged in. Installed: {0} · newest: {1}' -f $cur, $job.Version)
        if ($cur -eq $job.Version -and -not $job.Force) {
          Log 'The node is already up to date (Settings → "Install even if the version is the same" to install again).'
          $sync.Info = 'The node is already up to date.'
        } else {
          $dst = '/root/ravcom-update.tgz'
          $ok = $false
          $bauds = @($job.Baud, 500000, 115200) | Where-Object { $_ -le $job.Baud } | Select-Object -Unique
          foreach ($b in $bauds) {
            Check-Cancel
            $got = Send-Raw $sp $data $dst $b
            if ($got -eq $data.Length) {
              $r = Invoke-Shell $sp "sha256sum $dst" 60
              if ($r.Out -match $want) { $ok = $true; Log 'Checksum on the node ok.'; break }
            }
            Log ('Transfer at {0} baud not clean (received {1:N0} of {2:N0} bytes) – trying slower.' -f $b, $got, $data.Length)
          }
          if (-not $ok) { throw 'The transfer did not arrive intact.' }
          Prog 100 'Installing on the node …'
          Log 'Installing (about 10–60 s) …'
          $r = Invoke-Shell $sp "lr2021-update $dst 2>&1 | tail -n 15; rm -f $dst" 300
          foreach ($l in ($r.Out -split "`n")) { if ($l.Trim()) { Log ('  ' + $l.Trim()) } }
          Start-Sleep -Seconds 3
          $now = Get-NodeVersion $sp
          if ($now -ne $job.Version) { throw ('After the update the node reports {0} instead of {1}.' -f $now, $job.Version) }
          if ($r.Out -match 'reboot|Neustart') {
            Log ('DONE – the node now runs {0}. Please restart the node once (switch off and on) so that the new system settings take effect.' -f $now)
            $sync.Info = 'The node now runs ' + $now + ".`n`nPlease restart the node once (switch off and on) so that the new system settings take effect."
          } else {
            Log ('DONE – the node now runs {0}. The service restarted by itself, no reboot needed.' -f $now)
            $sync.Info = 'The node now runs ' + $now + '.'
          }
        }
        try { Send-Text $sp "exit`r" } catch { }
      } finally { $sp.Close() }
      Prog 100 'Done'
    } elseif ($job.Kind -eq 'node-net') {
      # --- node software over the network (USB cable at the Pi's USB-C, WLAN hotspot or own address)
      $pkg = Join-Path $job.Cache $job.Asset
      Get-File $job.Url $pkg 'node update'
      Test-Sha $pkg $job.Sha
      $auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('admin:' + $job.WebPassword))
      $http = New-Object Net.Http.HttpClient
      $http.Timeout = [TimeSpan]::FromMinutes(10)
      $http.DefaultRequestHeaders.Add('Authorization', $auth)
      $base = $null
      foreach ($a in $job.Addresses) {
        Check-Cancel
        Prog 0 ('Looking for the node at {0} …' -f $a)
        try {
          $t = $http.GetAsync("http://$a/api/status")
          if ($t.Wait(4000)) {
            $resp = $t.Result
            if ([int]$resp.StatusCode -eq 401) { throw 'The node rejected the web password – set it in Settings.' }
            if ($resp.IsSuccessStatusCode) {
              $st = $resp.Content.ReadAsStringAsync().Result | ConvertFrom-Json
              $base = "http://$a"; Log ('Node found at {0} ({1}, service {2}).' -f $a, $st.name, $st.version); break
            }
          }
        } catch [System.AggregateException] { }
      }
      if (-not $base) { throw ('No node found at {0}. USB: cable at the USB-C socket of the Orange Pi (data cable). WLAN: connect the PC to the RavCom-xxxx hotspot.' -f ($job.Addresses -join ', ')) }
      Prog 30 'Sending the update …'
      Log 'Sending the update package …'
      $content = New-Object Net.Http.ByteArrayContent (, [IO.File]::ReadAllBytes($pkg))
      $resp = $http.PostAsync("$base/api/update", $content).Result
      $txt = $resp.Content.ReadAsStringAsync().Result
      if (-not $resp.IsSuccessStatusCode) { throw ('The node answered {0}: {1}' -f [int]$resp.StatusCode, $txt) }
      $res = $txt | ConvertFrom-Json
      foreach ($l in (("" + $res.ausgabe) -split "`n")) { if ($l.Trim()) { Log ('  ' + $l.Trim()) } }
      if (-not $res.ok) { throw ("" + $res.meldung) }
      $http.Dispose()
      Prog 100 'Done'
      Log 'DONE – update installed, the node service restarts by itself (no reboot needed).'
      $sync.Info = 'Update installed.'
    } else {
      # --- SD card for the Orange Pi
      $gz = Join-Path $job.Cache $job.Asset
      Get-File $job.Url $gz 'SD image'
      Test-Sha $gz $job.Sha
      $n = $job.Disk
      $d = Get-Disk -Number $n
      if ($d.BusType -notin @('SD', 'USB', 'MMC') -or $d.IsBoot -or $d.IsSystem -or $d.Size -gt 256GB) { throw 'Unsafe target disk – cancelled' }
      Log ('Writing to disk {0} ({1}, {2:N1} GB) …' -f $n, $d.FriendlyName, ($d.Size / 1e9))
      $locks = @(); $offline = $false
      try {
        if ($d.IsReadOnly) { Set-Disk -Number $n -IsReadOnly $false }
        foreach ($pt in @(Get-Partition -DiskNumber $n -ErrorAction SilentlyContinue)) {
          $v = $pt | Get-Volume -ErrorAction SilentlyContinue
          if ($v -and $v.Path) { $locks += [RavRawDisk]::LockDismount($v.Path.TrimEnd('\')) }
        }
        try { Set-Disk -Number $n -IsOffline $true; $offline = $true } catch { }
        $h = [RavRawDisk]::Open("\\.\PhysicalDrive$n", $true)
        $disk = New-Object IO.FileStream($h, [IO.FileAccess]::ReadWrite, 1)
        $src = [IO.File]::OpenRead($gz)
        $z = New-Object IO.Compression.GZipStream($src, [IO.Compression.CompressionMode]::Decompress)
        $sha = [Security.Cryptography.SHA256]::Create()
        $buf = New-Object byte[] (4MB); $done = 0L
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($true) {
          $r = 0
          while ($r -lt $buf.Length) { $k = $z.Read($buf, $r, $buf.Length - $r); if ($k -le 0) { break }; $r += $k }
          if ($r -le 0) { break }
          $w = $r
          if ($w % 512) { $pad = 512 - ($w % 512); [Array]::Clear($buf, $w, $pad); $w += $pad }
          $disk.Write($buf, 0, $w)
          [void]$sha.TransformBlock($buf, 0, $w, $null, 0)
          $done += $w
          Prog ([int](100 * $src.Position / $src.Length)) ('Writing: {0:N0} MB, {1:N1} MB/s' -f ($done / 1MB), (($done / 1MB) / [Math]::Max($sw.Elapsed.TotalSeconds, 0.1)))
          if ($sync.Cancel) { throw 'Cancelled – the card is incomplete, write it again.' }
          if ($r -lt $buf.Length) { break }
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $want = [BitConverter]::ToString($sha.Hash)
        $disk.Flush(); $disk.Close(); $z.Close()
        Log ('Written: {0:N0} MB in {1:N0} s. Verifying …' -f ($done / 1MB), $sw.Elapsed.TotalSeconds)
        # read everything back and compare
        $h = [RavRawDisk]::Open("\\.\PhysicalDrive$n", $false)
        $disk = New-Object IO.FileStream($h, [IO.FileAccess]::Read, 1)
        $sha = [Security.Cryptography.SHA256]::Create()
        $left = $done
        while ($left -gt 0) {
          $want2 = [int][Math]::Min([long]$buf.Length, $left)
          $r = 0
          while ($r -lt $want2) { $k = $disk.Read($buf, $r, $want2 - $r); if ($k -le 0) { break }; $r += $k }
          if ($r -le 0) { break }
          [void]$sha.TransformBlock($buf, 0, $r, $null, 0)
          $left -= $r
          Prog ([int](100 * ($done - $left) / $done)) ('Verifying: {0:N0} / {1:N0} MB' -f (($done - $left) / 1MB), ($done / 1MB))
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $disk.Close()
        if ([BitConverter]::ToString($sha.Hash) -ne $want) { throw 'VERIFY FAILED – do not use the card; write it again or use another card.' }
      } finally {
        foreach ($l in $locks) { try { $l.Close() } catch { } }
        if ($offline) { try { Set-Disk -Number $n -IsOffline $false } catch { } }
      }
      Log 'Card verified. Ejecting …'
      Prog 100 'Ejecting the card …'
      $ejected = $false
      Start-Sleep -Seconds 2                      # Windows re-reads the new partition table first
      $locks = @()
      try {
        foreach ($pt in @(Get-Partition -DiskNumber $n -ErrorAction SilentlyContinue)) {
          $v = $pt | Get-Volume -ErrorAction SilentlyContinue
          if ($v -and $v.Path) { try { $locks += [RavRawDisk]::LockDismount($v.Path.TrimEnd('\')) } catch { } }
        }
        [RavRawDisk]::Eject("\\.\PhysicalDrive$n")
        $ejected = $true
      } catch {
        Log ('Could not eject the card automatically ({0}).' -f $_.Exception.Message)
      } finally {
        foreach ($l in $locks) { try { $l.Close() } catch { } }
      }
      Prog 100 'Done'
      if ($ejected) {
        Log 'DONE – card verified and ejected. You can remove it now. Put the card into the Orange Pi and power on; the first start takes 2–4 minutes. The node then updates the ESP32 modems by itself.'
        $sync.Info = "The SD card was verified and ejected.`n`nYou can remove it now."
      } else {
        Log 'DONE – card verified. Please eject it yourself ("Safely Remove Hardware" in the taskbar) before removing it. If Windows asks to format the disk → CANCEL. Put the card into the Orange Pi and power on; the first start takes 2–4 minutes.'
        $sync.Info = "The SD card was verified.`n`nIt could not be ejected automatically: please use `"Safely Remove Hardware`" before removing it."
      }
    }
    $sync.Ok = $true
  } catch {
    Log ('ERROR: {0}' -f $_.Exception.Message)
    $sync.Ok = $false
  } finally {
    $sync.Done = $true
  }
}

$native = @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class RavRawDisk {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool DeviceIoControl(SafeFileHandle h, uint code, IntPtr inBuf, uint inSize, IntPtr outBuf, uint outSize, out uint ret, IntPtr ov);
  const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000, SHARE_RW = 3, OPEN_EXISTING = 3;
  const uint FSCTL_LOCK_VOLUME = 0x00090018, FSCTL_DISMOUNT_VOLUME = 0x00090020;
  public static SafeFileHandle Open(string path, bool write) {
    SafeFileHandle h = CreateFile(path, write ? (GENERIC_READ | GENERIC_WRITE) : GENERIC_READ, SHARE_RW, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
    if (h.IsInvalid) throw new IOException("Cannot open " + path + " (Windows error " + Marshal.GetLastWin32Error() + ")");
    return h;
  }
  public static SafeFileHandle LockDismount(string vol) {
    SafeFileHandle h = Open(vol, true);
    uint r;
    if (!DeviceIoControl(h, FSCTL_LOCK_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out r, IntPtr.Zero))
      throw new IOException("Drive " + vol + " is in use – close Explorer windows and programs on the card");
    DeviceIoControl(h, FSCTL_DISMOUNT_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out r, IntPtr.Zero);
    return h;
  }
  const uint IOCTL_STORAGE_MEDIA_REMOVAL = 0x002D4804, IOCTL_STORAGE_EJECT_MEDIA = 0x002D4808;
  // like "Eject" in Explorer: allow removal, then eject the medium (the card reader stays, the card is gone)
  public static void Eject(string disk) {
    using (SafeFileHandle h = Open(disk, true)) {
      uint r;
      IntPtr p = Marshal.AllocHGlobal(1);
      try { Marshal.WriteByte(p, 0); DeviceIoControl(h, IOCTL_STORAGE_MEDIA_REMOVAL, p, 1, IntPtr.Zero, 0, out r, IntPtr.Zero); }
      finally { Marshal.FreeHGlobal(p); }
      if (!DeviceIoControl(h, IOCTL_STORAGE_EJECT_MEDIA, IntPtr.Zero, 0, IntPtr.Zero, 0, out r, IntPtr.Zero))
        throw new IOException("Windows error " + Marshal.GetLastWin32Error());
    }
  }
}
public static class RavWin {
  [DllImport("dwmapi.dll")]
  static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
  public static void DarkTitle(IntPtr hwnd, bool dark) {
    int v = dark ? 1 : 0;
    if (DwmSetWindowAttribute(hwnd, 20, ref v, 4) != 0) DwmSetWindowAttribute(hwnd, 19, ref v, 4);
  }
}
"@
Add-Type -TypeDefinition $native

# ------------------------------------------------------------------ release lookup
$script:rel = $null
function Get-Text([string]$url) {
  $wc = New-Object Net.WebClient
  $wc.Headers.Add('User-Agent', 'RavCom-Flasher')
  $wc.Encoding = [Text.Encoding]::UTF8
  try { $wc.DownloadString($url) } finally { $wc.Dispose() }
}

function Get-Release {
  $h = @{ 'User-Agent' = 'RavCom-Flasher' }
  $all = Invoke-RestMethod -UseBasicParsing -Headers $h "https://api.github.com/repos/$Repo/releases?per_page=30"
  $all = @($all | Where-Object { -not $_.draft -and -not $_.prerelease })
  if (-not $all) { throw 'no release found' }
  $latest = $all[0]
  $sums = @{}
  $s = $latest.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
  if ($s) {
    foreach ($ln in ((Get-Text $s.browser_download_url) -split "`n")) {
      $p = $ln.Trim() -split '\s+\*?'
      if ($p.Count -ge 2) { $sums[$p[1]] = $p[0] }
    }
  }
  # the SD image is not built for every release: take the newest release that has one
  $sd = $null
  foreach ($r in $all) {
    $a = $r.assets | Where-Object { $_.name -match '^RavCom-Node-SD-.*\.img\.gz$' } | Select-Object -First 1
    if ($a) {
      $shaA = $r.assets | Where-Object { $_.name -eq "$($a.name).sha256" } | Select-Object -First 1
      $shaV = ''
      if ($shaA) { $shaV = ((Get-Text $shaA.browser_download_url).Trim() -split '\s+')[0] }
      $sd = @{ Url = $a.browser_download_url; Name = $a.name; Size = $a.size; Sha = $shaV; Version = $r.tag_name }
      break
    }
  }
  $fw = @{}
  foreach ($role in 'A', 'B') {
    $a = $latest.assets | Where-Object { $_.name -eq "LR2021-Modem-$role.bin" } | Select-Object -First 1
    if ($a) { $fw[$role] = @{ Url = $a.browser_download_url; Name = $a.name; Sha = $sums[$a.name] } }
  }
  $node = $null
  $a = $latest.assets | Where-Object { $_.name -match '^LR2021-Node-update-.*\.tar\.gz$' } | Select-Object -First 1
  if ($a) { $node = @{ Url = $a.browser_download_url; Name = $a.name; Size = $a.size; Sha = $sums[$a.name] } }
  @{ Version = $latest.tag_name; Plain = $latest.tag_name.TrimStart('v'); Sd = $sd; Fw = $fw; Node = $node }
}

function Get-Cards {
  @(Get-Disk | Where-Object { $_.BusType -in @('SD', 'USB', 'MMC') -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -gt 2GB -and $_.Size -le 256GB } |
    ForEach-Object {
      $letters = (@(Get-Partition -DiskNumber $_.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter }) | ForEach-Object { "$($_.DriveLetter):" }) -join ' '
      [pscustomobject]@{ Key = $_.Number; Text = ('{0}  {1:N1} GB  {2}  (Disk {3})' -f $letters, ($_.Size / 1e9), $_.FriendlyName, $_.Number).Trim() }
    })
}

function Get-Ports {
  @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\((COM\d+)\)' } | ForEach-Object {
      $null = $_.Name -match '\((COM\d+)\)'
      $port = $Matches[1]
      $kind = ''
      if ($_.PNPDeviceID -match 'VID_1A86&PID_7523|VID_10C4&PID_EA60') { $kind = 'console' }
      elseif ($_.PNPDeviceID -match 'VID_1A86&PID_55D3|VID_303A') { $kind = 'esp' }
      [pscustomobject]@{ Key = $port; Text = $_.Name; Kind = $kind }
    } | Sort-Object Key)
}

# ------------------------------------------------------------------ theme
function Test-DarkSystem {
  try { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme -eq 0 } catch { $false }
}
$script:dark = $false
$script:C = @{}
function Set-Palette {
  $script:dark = ($script:cfg.Theme -eq 'Dark') -or ($script:cfg.Theme -eq 'System' -and (Test-DarkSystem))
  if ($script:dark) {
    $script:C = @{ Bg = [Drawing.Color]::FromArgb(30, 31, 34); Panel = [Drawing.Color]::FromArgb(43, 45, 49); Fg = [Drawing.Color]::FromArgb(230, 230, 232)
      Muted = [Drawing.Color]::FromArgb(150, 154, 160); Line = [Drawing.Color]::FromArgb(70, 73, 78); Input = [Drawing.Color]::FromArgb(24, 25, 28)
      Accent = [Drawing.Color]::FromArgb(222, 172, 84); AccentFg = [Drawing.Color]::FromArgb(30, 22, 8); Btn = [Drawing.Color]::FromArgb(58, 61, 66) }
  } else {
    $script:C = @{ Bg = [Drawing.Color]::FromArgb(243, 243, 243); Panel = [Drawing.Color]::White; Fg = [Drawing.Color]::FromArgb(28, 28, 30)
      Muted = [Drawing.Color]::FromArgb(105, 105, 110); Line = [Drawing.Color]::FromArgb(210, 210, 214); Input = [Drawing.Color]::White
      Accent = [Drawing.Color]::FromArgb(196, 140, 52); AccentFg = [Drawing.Color]::White; Btn = [Drawing.Color]::FromArgb(232, 232, 236) }
  }
}
function Set-ControlTheme($ctl) {
  $P = $script:C
  switch -Regex ($ctl.GetType().Name) {
    '^(TextBox|ComboBox|NumericUpDown)$' { $ctl.BackColor = $P.Input; $ctl.ForeColor = $P.Fg; if ($ctl -is [Windows.Forms.ComboBox]) { $ctl.FlatStyle = 'Flat' } }
    '^Button$' {
      $ctl.FlatStyle = 'Flat'
      if ([string]$ctl.Tag -match '^tab') { $ctl.FlatAppearance.BorderSize = 0 }
      elseif ($ctl.Tag -eq 'primary') { $ctl.FlatAppearance.BorderSize = 1; $ctl.FlatAppearance.BorderColor = $P.Accent; $ctl.BackColor = $P.Accent; $ctl.ForeColor = $P.AccentFg }
      else { $ctl.FlatAppearance.BorderSize = 1; $ctl.FlatAppearance.BorderColor = $P.Line; $ctl.BackColor = $P.Btn; $ctl.ForeColor = $P.Fg }
    }
    '^(Label|RadioButton|CheckBox|GroupBox|LinkLabel)$' {
      $ctl.ForeColor = $P.Fg
      if ($ctl.Tag -eq 'muted') { $ctl.ForeColor = $P.Muted }
      if ($ctl -is [Windows.Forms.LinkLabel]) { $ctl.LinkColor = $P.Accent; $ctl.ActiveLinkColor = $P.Accent; $ctl.LinkBehavior = 'HoverUnderline' }
    }
    '^(Panel|FlowLayoutPanel)$' { if ($ctl.Tag -eq 'line') { $ctl.BackColor = $P.Line } elseif ($ctl.Tag -eq 'page') { $ctl.BackColor = $P.Panel } else { $ctl.BackColor = $P.Bg } }
  }
  foreach ($k in $ctl.Controls) { Set-ControlTheme $k }
}

# ------------------------------------------------------------------ window helpers
$fontUi = New-Object Drawing.Font('Segoe UI', 10)
function New-Label([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [string]$tag = '') {
  $l = New-Object Windows.Forms.Label; $l.Text = $text; $l.Location = New-Object Drawing.Point($x, $y); $l.Size = New-Object Drawing.Size($w, $h); $l.Tag = $tag; $l
}
function New-Button([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [string]$tag = '') {
  $b = New-Object Windows.Forms.Button; $b.Text = $text; $b.Location = New-Object Drawing.Point($x, $y); $b.Size = New-Object Drawing.Size($w, $h); $b.Tag = $tag; $b
}
function New-Radio([string]$text, [int]$x, [int]$y, [int]$w) {
  $r = New-Object Windows.Forms.RadioButton; $r.Text = $text; $r.Location = New-Object Drawing.Point($x, $y); $r.Size = New-Object Drawing.Size($w, 26); $r
}
function New-Combo([int]$x, [int]$y, [int]$w) {
  $c = New-Object Windows.Forms.ComboBox; $c.DropDownStyle = 'DropDownList'; $c.Location = New-Object Drawing.Point($x, $y); $c.Size = New-Object Drawing.Size($w, 28); $c
}

$form = New-Object Windows.Forms.Form
$form.Text = 'RavCom Flasher'
$form.ClientSize = New-Object Drawing.Size(660, 668)
$form.StartPosition = 'CenterScreen'
$form.Font = $fontUi
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

$iconB64 = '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'
try {
  $ms = New-Object IO.MemoryStream (, [Convert]::FromBase64String($iconB64))
  $logo = [Drawing.Bitmap]::FromStream($ms)
  $form.Icon = [Drawing.Icon]::FromHandle(([Drawing.Bitmap]$logo).GetHicon())
} catch { $logo = $null }

# header
$pic = New-Object Windows.Forms.PictureBox
$pic.Location = New-Object Drawing.Point(16, 12); $pic.Size = New-Object Drawing.Size(44, 44); $pic.SizeMode = 'Zoom'
if ($logo) { $pic.Image = $logo }
$form.Controls.Add($pic)
$title = New-Label 'RavCom Flasher' 68 10 400 30
$title.Font = New-Object Drawing.Font('Segoe UI', 15, [Drawing.FontStyle]::Bold)
$form.Controls.Add($title)
$ver = New-Label 'Looking for the newest version on GitHub …' 70 38 570 22 'muted'
$form.Controls.Add($ver)

# tab strip (own drawing so that it also looks right in dark mode)
$tabBar = New-Object Windows.Forms.Panel
$tabBar.Location = New-Object Drawing.Point(0, 68); $tabBar.Size = New-Object Drawing.Size(660, 38)
$form.Controls.Add($tabBar)
$tabLine = New-Object Windows.Forms.Panel; $tabLine.Tag = 'line'
$tabLine.Location = New-Object Drawing.Point(0, 105); $tabLine.Size = New-Object Drawing.Size(660, 1)
$form.Controls.Add($tabLine)
$pages = @{}
$tabButtons = @{}
$script:tab = 'Flash'
$x = 16
foreach ($name in 'Flash', 'Update', 'Settings') {
  $b = New-Button $name $x 4 112 34 "tab:$name"
  $b.FlatAppearance.BorderSize = 0
  $b.Font = New-Object Drawing.Font('Segoe UI', 10.5, [Drawing.FontStyle]::Bold)
  $b.Add_Click({ param($s, $e) Show-Tab ($s.Tag.Substring(4)) })
  $tabBar.Controls.Add($b); $tabButtons[$name] = $b
  $p = New-Object Windows.Forms.Panel; $p.Tag = 'page'
  $p.Location = New-Object Drawing.Point(0, 106); $p.Size = New-Object Drawing.Size(660, 302)
  $form.Controls.Add($p); $pages[$name] = $p
  $x += 116
}
$tabMark = New-Object Windows.Forms.Panel
$tabMark.Size = New-Object Drawing.Size(112, 3)
$tabBar.Controls.Add($tabMark); $tabMark.BringToFront()

function Show-Tab([string]$name) {
  if ($script:running) { return }
  $script:tab = $name
  foreach ($k in $pages.Keys) { $pages[$k].Visible = ($k -eq $name) }
  foreach ($k in $tabButtons.Keys) {
    $b = $tabButtons[$k]
    if ($k -eq $name) { $b.BackColor = $script:C.Panel; $b.ForeColor = $script:C.Fg } else { $b.BackColor = $script:C.Bg; $b.ForeColor = $script:C.Muted }
    $b.FlatAppearance.MouseOverBackColor = $script:C.Panel; $b.FlatAppearance.MouseDownBackColor = $script:C.Panel
  }
  $tabMark.BackColor = $script:C.Accent
  $tabMark.Location = New-Object Drawing.Point($tabButtons[$name].Left, 35)
  $tabMark.BringToFront()
  Update-Targets
}

# ---- page: Flash
$pf = $pages['Flash']
$pf.Controls.Add((New-Label '1. What do you want to flash?' 16 12 620 22))
$rbSd = New-Radio 'Orange Pi – write the SD card (node software, everything on the card is erased)' 24 38 620
$rbSd.Checked = $true
$rbA = New-Radio 'ESP32 A – 868 MHz (Core2021-HF) – complete, settings are reset' 24 66 620
$rbB = New-Radio 'ESP32 B – 433 MHz (Core2021-LF) – complete, settings are reset' 24 94 620
$pf.Controls.AddRange(@($rbSd, $rbA, $rbB))
$lblT = New-Label '' 16 132 620 22
$cmb = New-Combo 16 156 510
$btnR = New-Button 'Refresh' 536 155 108 30
$hint = New-Label '' 16 194 628 100 'muted'
$pf.Controls.AddRange(@($lblT, $cmb, $btnR, $hint))

# ---- page: Update
$pu = $pages['Update']
$pu.Controls.Add((New-Label '1. What do you want to update? (keeps all settings)' 16 12 620 22))
$ruNode = New-Radio 'Node software (Orange Pi) – over USB or network' 24 38 620
$ruNode.Checked = $true
$ruA = New-Radio 'ESP32 A – 868 MHz – firmware over USB, settings stay' 24 66 620
$ruB = New-Radio 'ESP32 B – 433 MHz – firmware over USB, settings stay' 24 94 620
$pu.Controls.AddRange(@($ruNode, $ruA, $ruB))
$lblU = New-Label '' 16 132 620 22
$cmbU = New-Combo 16 156 510
$btnRU = New-Button 'Refresh' 536 155 108 30
$hintU = New-Label '' 16 194 628 100 'muted'
$pu.Controls.AddRange(@($lblU, $cmbU, $btnRU, $hintU))

# ---- page: Settings
$ps_ = $pages['Settings']
$ps_.Controls.Add((New-Label 'Appearance' 16 12 300 22))
$cmbTheme = New-Combo 200 8 200
[void]$cmbTheme.Items.AddRange(@('Like Windows', 'Light', 'Dark'))
$cmbTheme.SelectedIndex = [Math]::Max(0, @('System', 'Light', 'Dark').IndexOf([string]$script:cfg.Theme))
$ps_.Controls.Add($cmbTheme)
$ps_.Controls.Add((New-Label 'Node login (console cable)' 16 52 180 22))
$tbUser = New-Object Windows.Forms.TextBox; $tbUser.Location = New-Object Drawing.Point(200, 50); $tbUser.Size = New-Object Drawing.Size(140, 26); $tbUser.Text = $script:cfg.ConsoleUser
$tbPass = New-Object Windows.Forms.TextBox; $tbPass.Location = New-Object Drawing.Point(350, 50); $tbPass.Size = New-Object Drawing.Size(180, 26); $tbPass.Text = $script:cfg.ConsolePassword; $tbPass.UseSystemPasswordChar = $true
$ps_.Controls.AddRange(@($tbUser, $tbPass))
$ps_.Controls.Add((New-Label 'Web admin password' 16 88 180 22))
$tbWeb = New-Object Windows.Forms.TextBox; $tbWeb.Location = New-Object Drawing.Point(200, 86); $tbWeb.Size = New-Object Drawing.Size(330, 26); $tbWeb.Text = $script:cfg.WebPassword; $tbWeb.UseSystemPasswordChar = $true
$ps_.Controls.Add($tbWeb)
$ps_.Controls.Add((New-Label 'Console speed' 16 124 180 22))
$cmbBaud = New-Combo 200 120 330
$bauds = @(1500000, 500000, 115200)
[void]$cmbBaud.Items.AddRange(@('Fast – 1.5 MBaud (about 1–2 min)', 'Medium – 500 kBaud (about 4 min)', 'Safe – 115.2 kBaud (about 15 min)'))
$cmbBaud.SelectedIndex = [Math]::Max(0, $bauds.IndexOf([int]$script:cfg.ConsoleBaud))
$ps_.Controls.Add($cmbBaud)
$ps_.Controls.Add((New-Label 'Own node address' 16 160 180 22))
$tbAddr = New-Object Windows.Forms.TextBox; $tbAddr.Location = New-Object Drawing.Point(200, 158); $tbAddr.Size = New-Object Drawing.Size(330, 26); $tbAddr.Text = $script:cfg.NodeAddress
$ps_.Controls.Add($tbAddr)
$cbForce = New-Object Windows.Forms.CheckBox; $cbForce.Text = 'Install even if the version is the same'; $cbForce.Location = New-Object Drawing.Point(200, 192); $cbForce.Size = New-Object Drawing.Size(420, 26); $cbForce.Checked = [bool]$script:cfg.ForceUpdate
$ps_.Controls.Add($cbForce)
$lblCache = New-Label '' 16 232 370 22 'muted'
$btnCache = New-Button 'Clear downloads' 400 226 140 30
$btnOpen = New-Button 'Open folder' 548 226 96 30
$ps_.Controls.AddRange(@($lblCache, $btnCache, $btnOpen))
$lnk = New-Object Windows.Forms.LinkLabel; $lnk.Text = "RavCom Flasher $FlasherVersion · github.com/$Repo"; $lnk.Location = New-Object Drawing.Point(16, 268); $lnk.Size = New-Object Drawing.Size(620, 22)
$ps_.Controls.Add($lnk)

# ---- common bottom part
$btnGo = New-Button 'Flash' 16 418 200 40 'primary'
$btnGo.Font = New-Object Drawing.Font('Segoe UI', 11, [Drawing.FontStyle]::Bold)
$btnGo.Enabled = $false
$btnX = New-Button 'Cancel' 226 418 120 40
$btnX.Enabled = $false
$form.Controls.AddRange(@($btnGo, $btnX))
$bar = New-Object Windows.Forms.ProgressBar
$bar.Location = New-Object Drawing.Point(16, 468); $bar.Size = New-Object Drawing.Size(628, 20)
$form.Controls.Add($bar)
$stat = New-Label '' 16 492 628 22
$form.Controls.Add($stat)
$log = New-Object Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'; $log.BorderStyle = 'FixedSingle'
$log.Location = New-Object Drawing.Point(16, 516); $log.Size = New-Object Drawing.Size(628, 118)
$log.Font = New-Object Drawing.Font('Consolas', 9)
$form.Controls.Add($log)
$foot = New-Label ('RavCom by Raviolimeister (RAV1805) · no warranty') 16 640 628 22 'muted'
$form.Controls.Add($foot)

$LogFile = Join-Path $Cache 'flasher.log'
function Add-Log([string]$s) {
  $log.AppendText($s + "`r`n")
  try { Add-Content -Encoding UTF8 -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $s) } catch { }
}

function Apply-Theme {
  Set-Palette
  $form.BackColor = $script:C.Bg; $form.ForeColor = $script:C.Fg
  foreach ($c in $form.Controls) { Set-ControlTheme $c }
  $log.BackColor = $script:C.Input; $log.ForeColor = $script:C.Fg
  try { [RavWin]::DarkTitle($form.Handle, $script:dark) } catch { }
  Show-Tab $script:tab
  $form.Refresh()
}

function Update-CacheInfo {
  $sz = (Get-ChildItem -Recurse -File $Cache -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'settings.json' } | Measure-Object -Sum Length).Sum
  $lblCache.Text = 'Downloaded files: {0:N0} MB' -f ($sz / 1MB)
}

# ---- targets per page
$script:targets = @()
function Get-NetAddresses {
  $l = @('192.168.7.1', '10.42.0.1')
  if ($script:cfg.NodeAddress) { $l = @($script:cfg.NodeAddress.Trim()) + $l }
  $l
}
function Update-Targets {
  $script:targets = @()
  if ($script:tab -eq 'Flash') {
    $cmb.Items.Clear()
    $btnGo.Text = 'Flash'
    if ($rbSd.Checked) {
      $lblT.Text = '2. Choose the SD card (everything on it is erased):'
      $script:targets = @(Get-Cards)
      $hint.Text = 'Insert the card into the card reader and press "Refresh". Only removable disks up to 256 GB are shown. At least 8 GB.'
      if (-not $isAdmin) { $hint.Text += ' Writing needs administrator rights – please start via RavCom-Flasher.bat.' }
    } else {
      $lblT.Text = '2. Choose the COM port of the ESP32:'
      $script:targets = @(Get-Ports | Sort-Object { $_.Kind -ne 'esp' })
      $hint.Text = 'For new ESP32s: plug the USB cable into the "COM"/"UART" socket of the ESP32 DevKit and press "Refresh". This writes everything and resets the modem settings – to only bring a working modem up to date, use the Update tab. Mind the role: A = 868 MHz module, B = 433 MHz module.'
    }
    foreach ($t in $script:targets) { [void]$cmb.Items.Add($t.Text) }
    if ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 } else { [void]$cmb.Items.Add('(nothing found)'); $cmb.SelectedIndex = 0 }
  } elseif ($script:tab -eq 'Update') {
    $cmbU.Items.Clear()
    $btnGo.Text = 'Update'
    if ($ruNode.Checked) {
      $lblU.Text = '2. How is the node connected?'
      foreach ($p in (Get-Ports | Sort-Object { $_.Kind -ne 'console' })) {
        $script:targets += [pscustomobject]@{ Key = $p.Key; Text = ('Console cable: {0}' -f $p.Text); Kind = 'serial' }
      }
      foreach ($a in (Get-NetAddresses)) {
        $what = 'own address'
        if ($a -eq '192.168.7.1') { $what = 'USB cable at the Pi''s USB-C socket' } elseif ($a -eq '10.42.0.1') { $what = 'WLAN hotspot RavCom-xxxx' }
        $script:targets += [pscustomobject]@{ Key = $a; Text = ('Network: {0} ({1})' -f $a, $what); Kind = 'net' }
      }
      $hintU.Text = 'Console cable = USB cable at the node''s console socket (CH340/CP2102). The update is sent fast (up to 1.5 MBaud, Settings) and checked with its checksum; if the line is not clean it is sent again more slowly. Close the RavCom app first if it uses the cable. Network: the update goes to the node''s web interface (web admin password in Settings).'
    } else {
      $lblU.Text = '2. Choose the COM port of the ESP32:'
      $script:targets = @(Get-Ports | Sort-Object { $_.Kind -ne 'esp' })
      $hintU.Text = 'Plug the USB cable into the "COM"/"UART" socket of the ESP32 DevKit. Only the program is replaced, the saved modem settings stay. ESP32s that sit in a node are normally updated by the node itself, without a cable.'
    }
    foreach ($t in $script:targets) { [void]$cmbU.Items.Add($t.Text) }
    if ($cmbU.Items.Count -gt 0) { $cmbU.SelectedIndex = 0 } else { [void]$cmbU.Items.Add('(nothing found)'); $cmbU.SelectedIndex = 0 }
  } else {
    Update-CacheInfo
  }
  Update-Go
}

function Update-Go {
  $btnGo.Visible = $script:tab -ne 'Settings'; $btnX.Visible = $btnGo.Visible
  $ok = $script:rel -ne $null -and $script:targets.Count -gt 0 -and -not $script:running
  if ($script:tab -eq 'Flash') {
    if ($ok -and $rbSd.Checked) { $ok = $script:rel.Sd -ne $null -and $isAdmin }
    if ($ok -and $rbA.Checked) { $ok = $script:rel.Fw.ContainsKey('A') }
    if ($ok -and $rbB.Checked) { $ok = $script:rel.Fw.ContainsKey('B') }
  } elseif ($script:tab -eq 'Update') {
    if ($ok -and $ruNode.Checked) { $ok = $script:rel.Node -ne $null }
    if ($ok -and $ruA.Checked) { $ok = $script:rel.Fw.ContainsKey('A') }
    if ($ok -and $ruB.Checked) { $ok = $script:rel.Fw.ContainsKey('B') }
  } else { $ok = $false }
  $btnGo.Enabled = $ok
  if ($btnGo.Enabled) { $btnGo.BackColor = $script:C.Accent; $btnGo.ForeColor = $script:C.AccentFg } else { $btnGo.BackColor = $script:C.Btn; $btnGo.ForeColor = $script:C.Muted }
}

foreach ($r in @($rbSd, $rbA, $rbB, $ruNode, $ruA, $ruB)) { $r.Add_CheckedChanged({ param($s, $e) if ($s.Checked) { Update-Targets } }) }
$btnR.Add_Click({ Update-Targets })
$btnRU.Add_Click({ Update-Targets })

# ---- settings events
function Save-Form {
  $script:cfg.Theme = @('System', 'Light', 'Dark')[$cmbTheme.SelectedIndex]
  $script:cfg.ConsoleUser = $tbUser.Text.Trim()
  $script:cfg.ConsolePassword = $tbPass.Text
  $script:cfg.WebPassword = $tbWeb.Text
  $script:cfg.ConsoleBaud = $bauds[$cmbBaud.SelectedIndex]
  $script:cfg.NodeAddress = $tbAddr.Text.Trim()
  $script:cfg.ForceUpdate = $cbForce.Checked
  Save-Settings
}
$cmbTheme.Add_SelectedIndexChanged({ Save-Form; Apply-Theme })
foreach ($c in @($tbUser, $tbPass, $tbWeb, $tbAddr)) { $c.Add_Leave({ Save-Form }) }
$cmbBaud.Add_SelectedIndexChanged({ Save-Form })
$cbForce.Add_CheckedChanged({ Save-Form })
$btnCache.Add_Click({
  Get-ChildItem $Cache -Force | Where-Object { $_.Name -ne 'settings.json' } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  Update-CacheInfo
})
$btnOpen.Add_Click({ Start-Process explorer.exe $Cache })
$lnk.Add_LinkClicked({ Start-Process "https://github.com/$Repo/releases/latest" })

# ---- running a job
$script:sync = $null; $script:ps = $null; $script:running = $false
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick({
  $s = $script:sync
  if (-not $s) { return }
  while ($s.Log.Count -gt 0) { Add-Log $s.Log[0]; $s.Log.RemoveAt(0) }
  $bar.Value = [int]$s.Pct
  $stat.Text = $s.Status
  if ($s.Done) {
    $timer.Stop()
    $script:running = $false
    $btnX.Enabled = $false
    foreach ($p in $pages.Values) { $p.Enabled = $true }
    $tabBar.Enabled = $true
    Update-Go
    if ($s.Ok) {
      $m = 'Done!'
      if ($s.Info) { $m = 'Done! ' + $s.Info }
      [Windows.Forms.MessageBox]::Show($m, 'RavCom Flasher', 'OK', 'Information') | Out-Null
    }
    else { [Windows.Forms.MessageBox]::Show('Something went wrong – see the log.', 'RavCom Flasher', 'OK', 'Error') | Out-Null }
  }
})

function Start-Job2($job) {
  $log.Clear()
  try { if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) { Remove-Item -Force $LogFile } } catch { }
  Add-Log ('--- {0} · {1}' -f $job.Kind, $job.Version)
  $script:sync = [hashtable]::Synchronized(@{ Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)); Pct = 0; Status = ''; Done = $false; Ok = $false; Cancel = $false; Info = '' })
  $rs = [runspacefactory]::CreateRunspace()
  $rs.Open()
  $script:ps = [powershell]::Create()
  $script:ps.Runspace = $rs
  [void]$script:ps.AddScript('param($c) Add-Type -TypeDefinition $c').AddArgument($native).AddStatement()
  [void]$script:ps.AddScript($worker).AddArgument($script:sync).AddArgument($job)
  $script:running = $true
  $btnGo.Enabled = $false; $btnX.Enabled = $true
  foreach ($p in $pages.Values) { $p.Enabled = $false }
  $tabBar.Enabled = $false
  Update-Go
  [void]$script:ps.BeginInvoke()
  $timer.Start()
}

$btnGo.Add_Click({
  Save-Form
  $job = @{ Cache = $Cache; Version = $script:rel.Version }
  if ($script:tab -eq 'Flash') {
    $t = $script:targets[$cmb.SelectedIndex]
    if ($rbSd.Checked) {
      $msg = "ALL data on this card will be erased:`n`n{0}`n`nReally continue?" -f $t.Text
      if ([Windows.Forms.MessageBox]::Show($msg, 'RavCom Flasher', 'YesNo', 'Warning') -ne 'Yes') { return }
      $job.Kind = 'sd'; $job.Disk = [int]$t.Key; $job.Url = $script:rel.Sd.Url; $job.Asset = $script:rel.Sd.Name; $job.Sha = $script:rel.Sd.Sha
    } else {
      $role = 'A'; if ($rbB.Checked) { $role = 'B' }
      $f = $script:rel.Fw[$role]
      $job.Kind = 'esp'; $job.Mode = 'flash'; $job.Role = $role; $job.Port = $t.Key; $job.Url = $f.Url; $job.Asset = $f.Name; $job.Sha = $f.Sha
    }
  } else {
    $t = $script:targets[$cmbU.SelectedIndex]
    if ($ruNode.Checked) {
      $n = $script:rel.Node
      $job.Url = $n.Url; $job.Asset = $n.Name; $job.Sha = $n.Sha; $job.Version = $script:rel.Plain; $job.Force = [bool]$script:cfg.ForceUpdate
      if ($t.Kind -eq 'serial') {
        $job.Kind = 'node-serial'; $job.Port = $t.Key; $job.User = $script:cfg.ConsoleUser; $job.Password = $script:cfg.ConsolePassword; $job.Baud = [int]$script:cfg.ConsoleBaud
      } else {
        $job.Kind = 'node-net'; $job.Addresses = @($t.Key); $job.WebPassword = $script:cfg.WebPassword
      }
    } else {
      $role = 'A'; if ($ruB.Checked) { $role = 'B' }
      $f = $script:rel.Fw[$role]
      $job.Kind = 'esp'; $job.Mode = 'update'; $job.Role = $role; $job.Port = $t.Key; $job.Url = $f.Url; $job.Asset = $f.Name; $job.Sha = $f.Sha
    }
  }
  Start-Job2 $job
})
$btnX.Add_Click({ if ($script:sync) { $script:sync.Cancel = $true } })
$form.Add_FormClosing({ param($s, $e) if ($script:running) { $e.Cancel = $true; [Windows.Forms.MessageBox]::Show('Please wait until the operation has finished (or press "Cancel").', 'RavCom Flasher') | Out-Null } })

$form.Add_Shown({
  Apply-Theme
  $form.Refresh()
  try {
    $script:rel = Get-Release
    $sdTxt = 'no SD image in the release'
    if ($script:rel.Sd) { $sdTxt = 'SD image {0} ({1:N0} MB)' -f $script:rel.Sd.Version, ($script:rel.Sd.Size / 1MB) }
    $ver.Text = 'Newest version: {0} · {1}' -f $script:rel.Version, $sdTxt
  } catch {
    $ver.Text = 'GitHub not reachable – check the internet connection and restart.'
    Add-Log $_.Exception.Message
  }
  Update-Targets
})

[void]$form.ShowDialog()
