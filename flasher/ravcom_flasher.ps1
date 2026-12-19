# RavCom Flasher – writes the node SD card (Orange Pi) and flashes the ESP32 radio modems.
# Always downloads the newest release from GitHub. Windows 10/11, PowerShell 5.1, run via RavCom-Flasher.bat.
# RavCom by Raviolimeister (RAV1805) – PolyForm Noncommercial 1.0.0, see NOTICE.

$ErrorActionPreference = 'Stop'
$Repo = 'TheRaviolimeister/RavCom'
$Cache = Join-Path $env:LOCALAPPDATA 'RavCom\Flasher'
New-Item -ItemType Directory -Force -Path $Cache | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$de = (Get-Culture).TwoLetterISOLanguageName -eq 'de'
function T([string]$deText, [string]$enText) { if ($de) { $deText } else { $enText } }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Net.Http

# ------------------------------------------------------------------ worker (runs in a background runspace)
$worker = {
  param($sync, $job)
  $ErrorActionPreference = 'Stop'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  Add-Type -AssemblyName System.Net.Http
  function Log([string]$s) { [void]$sync.Log.Add($s) }
  function Prog([int]$p, [string]$s) { $sync.Pct = [Math]::Max(0, [Math]::Min(100, $p)); if ($s) { $sync.Status = $s } }
  function L([string]$d, [string]$e) { if ($job.De) { $d } else { $e } }

  function Get-File([string]$url, [string]$dest, [string]$what) {
    if (Test-Path $dest) { return }
    Log ((L 'Lade {0} …' 'Downloading {0} …') -f $what)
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
        if ($len) { Prog ([int](100 * $done / $len)) ((L '{0}: {1:N0} / {2:N0} MB' '{0}: {1:N0} / {2:N0} MB') -f $what, ($done / 1MB), ($len / 1MB)) }
        if ($sync.Cancel) { throw (L 'Abgebrochen' 'Cancelled') }
      }
    } finally { $out.Close(); $in.Close(); $http.Dispose() }
    Move-Item -Force $tmp $dest
  }

  function Test-Sha([string]$file, [string]$expected) {
    if (-not $expected) { Log (L 'Hinweis: keine Prüfsumme im Release gefunden.' 'Note: no checksum found in the release.'); return }
    Prog 0 (L 'Prüfsumme …' 'Checking checksum …')
    $h = (Get-FileHash -Algorithm SHA256 $file).Hash.ToLower()
    if ($h -ne $expected.ToLower()) { Remove-Item -Force $file; throw (L 'Prüfsumme falsch – Datei gelöscht, bitte noch einmal.' 'Checksum mismatch – file deleted, please try again.') }
    Log ((L 'Prüfsumme ok ({0}…)' 'Checksum ok ({0}…)') -f $h.Substring(0, 16))
  }

  try {
    if ($job.Kind -eq 'esp') {
      # --- esptool (official Espressif build) once into the cache
      $et = Get-ChildItem -Recurse -Filter esptool.exe (Join-Path $job.Cache 'esptool') -ErrorAction SilentlyContinue | Select-Object -First 1
      if (-not $et) {
        $rel = Invoke-RestMethod -UseBasicParsing -Headers @{ 'User-Agent' = 'RavCom-Flasher' } 'https://api.github.com/repos/espressif/esptool/releases/latest'
        $a = $rel.assets | Where-Object { $_.name -match 'windows-amd64\.zip$' } | Select-Object -First 1
        if (-not $a) { throw 'esptool for Windows not found' }
        $zip = Join-Path $job.Cache $a.name
        Get-File $a.browser_download_url $zip 'esptool'
        Expand-Archive -Force $zip (Join-Path $job.Cache 'esptool')
        $et = Get-ChildItem -Recurse -Filter esptool.exe (Join-Path $job.Cache 'esptool') | Select-Object -First 1
      }
      $fw = Join-Path $job.Cache ("{0}-{1}" -f $job.Version, $job.Asset)
      Get-File $job.Url $fw ((L 'Firmware ESP32 {0}' 'firmware ESP32 {0}') -f $job.Role)
      Test-Sha $fw $job.Sha
      Log ((L 'Flashe ESP32 {0} an {1} …' 'Flashing ESP32 {0} on {1} …') -f $job.Role, $job.Port)
      Prog 0 (L 'Flashen …' 'Flashing …')
      $psi = New-Object Diagnostics.ProcessStartInfo
      $psi.FileName = $et.FullName
      $psi.Arguments = "--chip esp32s3 --port $($job.Port) --baud 460800 write-flash 0x0 `"$fw`""
      $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
      $p = [Diagnostics.Process]::Start($psi)
      $errTask = $p.StandardError.ReadToEndAsync()
      $line = ''
      while (-not $p.StandardOutput.EndOfStream) {
        $c = [char]$p.StandardOutput.Read()
        if ($c -eq "`r" -or $c -eq "`n") {
          if ($line -match '\((\d+) ?%\)') { Prog ([int]$Matches[1]) ((L 'Flashen {0} %' 'Flashing {0} %') -f $Matches[1]) }
          elseif ($line.Trim()) { Log $line.Trim() }
          $line = ''
        } else { $line += $c }
      }
      $p.WaitForExit()
      $err = $errTask.Result
      if ($p.ExitCode -ne 0) {
        if ($err) { Log $err.Trim() }
        throw (L 'Flashen fehlgeschlagen. Tipp: BOOT-Taste am ESP32 halten, RST drücken, BOOT loslassen und noch einmal.' 'Flashing failed. Tip: hold BOOT on the ESP32, press RST, release BOOT and try again.')
      }
      Prog 100 (L 'Fertig' 'Done')
      Log (L 'FERTIG. USB-Kabel ab- und wieder anstecken (oder RST drücken), dann startet die neue Firmware. Künftige Updates spielt die Node selbst ein.' 'DONE. Unplug and replug the USB cable (or press RST) to start the new firmware. Future updates are installed by the node itself.')
    } else {
      # --- SD card for the Orange Pi
      $gz = Join-Path $job.Cache $job.Asset
      Get-File $job.Url $gz (L 'SD-Abbild' 'SD image')
      Test-Sha $gz $job.Sha
      $n = $job.Disk
      $d = Get-Disk -Number $n
      if ($d.BusType -notin @('SD', 'USB', 'MMC') -or $d.IsBoot -or $d.IsSystem -or $d.Size -gt 256GB) { throw 'Unsafe target disk – cancelled' }
      Log ((L 'Schreibe auf Disk {0} ({1}, {2:N1} GB) …' 'Writing to disk {0} ({1}, {2:N1} GB) …') -f $n, $d.FriendlyName, ($d.Size / 1e9))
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
          Prog ([int](100 * $src.Position / $src.Length)) ((L 'Schreiben: {0:N0} MB, {1:N1} MB/s' 'Writing: {0:N0} MB, {1:N1} MB/s') -f ($done / 1MB), (($done / 1MB) / [Math]::Max($sw.Elapsed.TotalSeconds, 0.1)))
          if ($sync.Cancel) { throw (L 'Abgebrochen – Karte ist unvollständig, bitte neu schreiben.' 'Cancelled – the card is incomplete, write it again.') }
          if ($r -lt $buf.Length) { break }
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $want = [BitConverter]::ToString($sha.Hash)
        $disk.Flush(); $disk.Close(); $z.Close()
        Log ((L 'Geschrieben: {0:N0} MB in {1:N0} s. Prüfe …' 'Written: {0:N0} MB in {1:N0} s. Verifying …') -f ($done / 1MB), $sw.Elapsed.TotalSeconds)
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
          Prog ([int](100 * ($done - $left) / $done)) ((L 'Prüfen: {0:N0} / {1:N0} MB' 'Verifying: {0:N0} / {1:N0} MB') -f (($done - $left) / 1MB), ($done / 1MB))
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $disk.Close()
        if ([BitConverter]::ToString($sha.Hash) -ne $want) { throw (L 'PRÜFUNG FEHLGESCHLAGEN – Karte nicht verwenden, neu schreiben oder andere Karte nehmen.' 'VERIFY FAILED – do not use the card; write it again or use another card.') }
      } finally {
        foreach ($l in $locks) { try { $l.Close() } catch { } }
        if ($offline) { try { Set-Disk -Number $n -IsOffline $false } catch { } }
      }
      Prog 100 (L 'Fertig' 'Done')
      Log (L 'FERTIG – Karte geprüft. Fragt Windows „Datenträger formatieren?“ → ABBRECHEN. Karte in den Orange Pi stecken, Strom an; der erste Start dauert 2–4 Minuten. Die ESP32 bringt die Node danach selbst auf den neuesten Stand.' 'DONE – card verified. If Windows asks to format the disk → CANCEL. Put the card into the Orange Pi and power on; the first start takes 2–4 minutes. The node then updates the ESP32 modems by itself.')
    }
    $sync.Ok = $true
  } catch {
    Log ((L 'FEHLER: {0}' 'ERROR: {0}') -f $_.Exception.Message)
    $sync.Ok = $false
  } finally {
    $sync.Done = $true
  }
}

$rawDisk = @"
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
}
"@
Add-Type -TypeDefinition $rawDisk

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
  @{ Version = $latest.tag_name; Sd = $sd; Fw = $fw }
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
      [pscustomobject]@{ Key = $Matches[1]; Text = $_.Name }
    } | Sort-Object Key)
}

# ------------------------------------------------------------------ window
$form = New-Object Windows.Forms.Form
$form.Text = 'RavCom Flasher'
$form.Size = New-Object Drawing.Size(640, 640)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false

$title = New-Object Windows.Forms.Label
$title.Text = 'RavCom Flasher'
$title.Font = New-Object Drawing.Font('Segoe UI', 16, [Drawing.FontStyle]::Bold)
$title.Location = New-Object Drawing.Point(16, 12); $title.AutoSize = $true
$form.Controls.Add($title)

$ver = New-Object Windows.Forms.Label
$ver.Text = (T 'Suche neueste Version auf GitHub …' 'Looking for the newest version on GitHub …')
$ver.Location = New-Object Drawing.Point(18, 48); $ver.Size = New-Object Drawing.Size(590, 22)
$form.Controls.Add($ver)

$grp = New-Object Windows.Forms.GroupBox
$grp.Text = (T '1. Was möchtest du flashen?' '1. What do you want to flash?')
$grp.Location = New-Object Drawing.Point(16, 78); $grp.Size = New-Object Drawing.Size(592, 128)
$form.Controls.Add($grp)
$rbSd = New-Object Windows.Forms.RadioButton
$rbSd.Text = (T 'Orange Pi – SD-Karte schreiben (Node-Software)' 'Orange Pi – write the SD card (node software)')
$rbSd.Location = New-Object Drawing.Point(14, 26); $rbSd.Size = New-Object Drawing.Size(560, 26); $rbSd.Checked = $true
$rbA = New-Object Windows.Forms.RadioButton
$rbA.Text = (T 'ESP32 A – 868 MHz (Core2021-HF, Meshtastic EU_868)' 'ESP32 A – 868 MHz (Core2021-HF, Meshtastic EU_868)')
$rbA.Location = New-Object Drawing.Point(14, 58); $rbA.Size = New-Object Drawing.Size(560, 26)
$rbB = New-Object Windows.Forms.RadioButton
$rbB.Text = (T 'ESP32 B – 433 MHz (Core2021-LF, 70 cm / LR-Funk)' 'ESP32 B – 433 MHz (Core2021-LF, 70 cm / LR radio)')
$rbB.Location = New-Object Drawing.Point(14, 90); $rbB.Size = New-Object Drawing.Size(560, 26)
$grp.Controls.AddRange(@($rbSd, $rbA, $rbB))

$lblT = New-Object Windows.Forms.Label
$lblT.Location = New-Object Drawing.Point(16, 216); $lblT.Size = New-Object Drawing.Size(592, 22)
$form.Controls.Add($lblT)
$cmb = New-Object Windows.Forms.ComboBox
$cmb.DropDownStyle = 'DropDownList'
$cmb.Location = New-Object Drawing.Point(16, 240); $cmb.Size = New-Object Drawing.Size(480, 28)
$form.Controls.Add($cmb)
$btnR = New-Object Windows.Forms.Button
$btnR.Text = (T 'Aktualisieren' 'Refresh')
$btnR.Location = New-Object Drawing.Point(504, 239); $btnR.Size = New-Object Drawing.Size(104, 30)
$form.Controls.Add($btnR)

$hint = New-Object Windows.Forms.Label
$hint.Location = New-Object Drawing.Point(16, 276); $hint.Size = New-Object Drawing.Size(592, 64)
$hint.ForeColor = [Drawing.Color]::DimGray
$form.Controls.Add($hint)

$btnGo = New-Object Windows.Forms.Button
$btnGo.Text = (T '3. Flashen' '3. Flash')
$btnGo.Font = New-Object Drawing.Font('Segoe UI', 11, [Drawing.FontStyle]::Bold)
$btnGo.Location = New-Object Drawing.Point(16, 346); $btnGo.Size = New-Object Drawing.Size(200, 40)
$btnGo.Enabled = $false
$form.Controls.Add($btnGo)
$btnX = New-Object Windows.Forms.Button
$btnX.Text = (T 'Abbrechen' 'Cancel')
$btnX.Location = New-Object Drawing.Point(226, 346); $btnX.Size = New-Object Drawing.Size(120, 40)
$btnX.Enabled = $false
$form.Controls.Add($btnX)

$bar = New-Object Windows.Forms.ProgressBar
$bar.Location = New-Object Drawing.Point(16, 398); $bar.Size = New-Object Drawing.Size(592, 22)
$form.Controls.Add($bar)
$stat = New-Object Windows.Forms.Label
$stat.Location = New-Object Drawing.Point(16, 424); $stat.Size = New-Object Drawing.Size(592, 22)
$form.Controls.Add($stat)
$log = New-Object Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
$log.Location = New-Object Drawing.Point(16, 450); $log.Size = New-Object Drawing.Size(592, 110)
$log.Font = New-Object Drawing.Font('Consolas', 9)
$form.Controls.Add($log)
$foot = New-Object Windows.Forms.Label
$foot.Text = 'RavCom by Raviolimeister (RAV1805) · github.com/' + $Repo + (T ' · ohne Gewähr' ' · no warranty')
$foot.ForeColor = [Drawing.Color]::Gray
$foot.Location = New-Object Drawing.Point(16, 568); $foot.Size = New-Object Drawing.Size(592, 22)
$form.Controls.Add($foot)

function Add-Log([string]$s) { $log.AppendText($s + "`r`n") }

function Update-Targets {
  $cmb.Items.Clear()
  $script:targets = @()
  if ($rbSd.Checked) {
    $lblT.Text = (T '2. SD-Karte wählen (alles darauf wird gelöscht):' '2. Choose the SD card (everything on it is erased):')
    $script:targets = @(Get-Cards)
    $hint.Text = (T 'Karte in den Kartenleser stecken und „Aktualisieren“. Es werden nur Wechseldatenträger bis 256 GB angezeigt. Mindestens 8 GB.' 'Insert the card into the card reader and press "Refresh". Only removable disks up to 256 GB are shown. At least 8 GB.')
    if (-not $isAdmin) { $hint.Text += (T ' Zum Schreiben braucht das Programm Administratorrechte – bitte über RavCom-Flasher.bat starten.' ' Writing needs administrator rights – please start via RavCom-Flasher.bat.') }
  } else {
    $lblT.Text = (T '2. COM-Port des ESP32 wählen:' '2. Choose the COM port of the ESP32:')
    $script:targets = @(Get-Ports)
    $hint.Text = (T 'USB-Kabel an die Buchse „COM“/„UART“ des ESP32-DevKit stecken (nicht „USB“) und „Aktualisieren“. Nur nötig für neue ESP32 – danach aktualisiert die Node sie selbst über die Pins. Auf die richtige Rolle achten: A = 868-MHz-Modul, B = 433-MHz-Modul.' 'Plug the USB cable into the "COM"/"UART" socket of the ESP32 DevKit (not "USB") and press "Refresh". Only needed for new ESP32s – afterwards the node updates them itself through the pins. Mind the role: A = 868 MHz module, B = 433 MHz module.')
  }
  foreach ($t in $script:targets) { [void]$cmb.Items.Add($t.Text) }
  if ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 } else { [void]$cmb.Items.Add((T '(nichts gefunden)' '(nothing found)')); $cmb.SelectedIndex = 0 }
  Update-Go
}

function Update-Go {
  $ok = $script:rel -ne $null -and $script:targets.Count -gt 0 -and -not $script:running
  if ($ok -and $rbSd.Checked) { $ok = $script:rel.Sd -ne $null -and $isAdmin }
  if ($ok -and $rbA.Checked) { $ok = $script:rel.Fw.ContainsKey('A') }
  if ($ok -and $rbB.Checked) { $ok = $script:rel.Fw.ContainsKey('B') }
  $btnGo.Enabled = $ok
}

$rbSd.Add_CheckedChanged({ Update-Targets })
$rbA.Add_CheckedChanged({ Update-Targets })
$rbB.Add_CheckedChanged({ Update-Targets })
$btnR.Add_Click({ Update-Targets })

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
    $grp.Enabled = $true; $cmb.Enabled = $true; $btnR.Enabled = $true
    Update-Go
    if ($s.Ok) { [Windows.Forms.MessageBox]::Show((T 'Fertig!' 'Done!'), 'RavCom Flasher', 'OK', 'Information') | Out-Null }
    else { [Windows.Forms.MessageBox]::Show((T 'Es ist ein Fehler aufgetreten – siehe Protokoll.' 'Something went wrong – see the log.'), 'RavCom Flasher', 'OK', 'Error') | Out-Null }
  }
})

$btnGo.Add_Click({
  $t = $script:targets[$cmb.SelectedIndex]
  $job = @{ Cache = $Cache; De = $de; Version = $script:rel.Version }
  if ($rbSd.Checked) {
    $msg = (T "ALLE Daten auf dieser Karte werden gelöscht:`n`n{0}`n`nWirklich weitermachen?" "ALL data on this card will be erased:`n`n{0}`n`nReally continue?") -f $t.Text
    if ([Windows.Forms.MessageBox]::Show($msg, 'RavCom Flasher', 'YesNo', 'Warning') -ne 'Yes') { return }
    $job.Kind = 'sd'; $job.Disk = [int]$t.Key; $job.Url = $script:rel.Sd.Url; $job.Asset = $script:rel.Sd.Name; $job.Sha = $script:rel.Sd.Sha
  } else {
    $role = 'A'; if ($rbB.Checked) { $role = 'B' }
    $f = $script:rel.Fw[$role]
    $job.Kind = 'esp'; $job.Role = $role; $job.Port = $t.Key; $job.Url = $f.Url; $job.Asset = $f.Name; $job.Sha = $f.Sha
  }
  $log.Clear()
  $script:sync = [hashtable]::Synchronized(@{ Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)); Pct = 0; Status = ''; Done = $false; Ok = $false; Cancel = $false })
  $rs = [runspacefactory]::CreateRunspace()
  $rs.Open()
  $script:ps = [powershell]::Create()
  $script:ps.Runspace = $rs
  [void]$script:ps.AddScript('param($c) Add-Type -TypeDefinition $c').AddArgument($rawDisk).AddStatement()
  [void]$script:ps.AddScript($worker).AddArgument($script:sync).AddArgument($job)
  $script:running = $true
  $btnGo.Enabled = $false; $btnX.Enabled = $true
  $grp.Enabled = $false; $cmb.Enabled = $false; $btnR.Enabled = $false
  [void]$script:ps.BeginInvoke()
  $timer.Start()
})
$btnX.Add_Click({ if ($script:sync) { $script:sync.Cancel = $true } })
$form.Add_FormClosing({ param($s, $e) if ($script:running) { $e.Cancel = $true; [Windows.Forms.MessageBox]::Show((T 'Bitte warten, bis der Vorgang fertig ist (oder „Abbrechen“).' 'Please wait until the operation has finished (or press "Cancel").'), 'RavCom Flasher') | Out-Null } })

$form.Add_Shown({
  $form.Refresh()
  try {
    $script:rel = Get-Release
    $sdTxt = (T 'kein SD-Abbild im Release' 'no SD image in the release')
    if ($script:rel.Sd) { $sdTxt = (T 'SD-Abbild {0} ({1:N0} MB)' 'SD image {0} ({1:N0} MB)') -f $script:rel.Sd.Version, ($script:rel.Sd.Size / 1MB) }
    $ver.Text = (T 'Neueste Version: {0} · {1}' 'Newest version: {0} · {1}') -f $script:rel.Version, $sdTxt
  } catch {
    $ver.Text = (T 'GitHub nicht erreichbar – Internetverbindung prüfen und neu starten.' 'GitHub not reachable – check the internet connection and restart.')
    Add-Log $_.Exception.Message
  }
  Update-Targets
})

[void]$form.ShowDialog()
