# TactriFree-Setup.ps1 - install / uninstall TactriFree (open-source J2534 driver + EcuFlash bridge for the OpenPort 2.0)
#
#   Install   : TactriFree-Setup.ps1                 (Administrator; or double-click "installer.cmd")
#   Uninstall : TactriFree-Setup.ps1 -Uninstall      (or Settings > Apps > TactriFree, or "Uninstall TactriFree.cmd")
#   Preview   : add -Plan  (shows every step, changes nothing, no Administrator needed)
#
# What install does (each step logged to <ProgramFiles>\TactriFree\logs\setup.log):
#  1. DLLs: tactrifree32.dll -> <ProgramFiles(x86)>\TactriFree, tactrifree64.dll -> <ProgramFiles>\TactriFree.
#     Log folder <ProgramFiles>\TactriFree\logs: the only place there that programs may write to (driver, bridge, setup logs).
#  2. J2534 registry entries "TactriFree" for 32-bit programs (WOW6432Node) and 64-bit programs (native key). An
#     OpenPort/Tactrix entry whose DLL no longer exists (left by a failed or removed install) is deleted: programs list
#     it as an adapter that can never open.
#     Programs that use the standard J2534 interface (FastECU, RomRaider, ...) then list "TactriFree J2534 for OpenPort 2.0".
#  3. USB driver: binds the cable (USB\VID_0403&PID_CC4D, or USB\VID_0403&PID_CC4C&MI_00; J2534 mode, never the CC4B
#     bootloader) to Microsoft's
#     built-in WinUSB driver. The package (tactrifree_winusb.inf + .cat) contains no driver code of its own. Its
#     catalog is signed on THIS PC with a certificate created here for that one purpose; the certificate is trusted
#     on this PC only and its private key is deleted right after signing, so nothing else can ever be signed with it.
#     Running setup over an older TactriFree is fine: an older TactriFree driver package is replaced (with the cable
#     plugged in the cable is re-bound at once - a short disconnect, like a replug), then the old package and its
#     certificate are removed. Another WinUSB setup that already works (e.g. Zadig + the EcuFlash interface ID) is
#     kept unless -RebindDriver.
#  4. Original Tactrix drivers: lists what it finds (OpenPort 2.0 driver package openport2.inf + its "openport" service,
#     Tactrix-signed OpenPort 1.3 FTDI packages, Tactrix J2534 entries + their op20pt DLL, Tactrix certificates) and
#     removes them (no question; each removal is shown and logged). No backup: reinstalling EcuFlash with its driver
#     option puts them back.
#  5. EcuFlash bridge: glu32.dll + tactrifree-bridge.ini into EcuFlash's folder (found via its uninstall entry, else
#     the default folder). Never overwrites a glu32.dll that is not the bridge; keeps an existing ini (your settings).
#     Then looks at the EcuFlash icons on the desktop, in the Start menu and on the taskbar, and says so if one opens
#     another copy of EcuFlash (without the bridge that copy does not see the cable). Icons are never changed.
#  6. EvoScan: EvoScan loads its J2534 driver by the file name op20pt32.dll (its own folder first), not from the J2534
#     registry. In every EvoScan folder found (<ProgramFiles(x86)>\EvoScan\*, EvoScan shortcuts) its op20pt32.dll is
#     renamed to op20pt32.dll.tactrix and tactrifree32.dll is copied in as op20pt32.dll. No question asked; every
#     change is shown and logged. Uninstall puts the original back.
#  7. An entry in Settings > Apps for uninstalling.
# Uninstall reverses every step that install recorded (install-state.json), except step 4; the cable then returns to
# whatever driver Windows has for it after a replug.
#
# Not affiliated with or endorsed by Tactrix. "OpenPort 2.0" names the hardware TactriFree is compatible with.
#
# TEST ONLY: -SandboxRoot <dir> redirects every folder to <dir> and every registry write to
# HKCU\Software\TactriFreeSandbox, skips Administrator checks and signs the catalog in the current user's store
# (no trust added, no driver installed). Used to test this script without changing the PC.

param([switch]$Uninstall, [switch]$Plan, [string]$EcuFlashDir = '', [switch]$SkipBridge, [switch]$SkipDriver,
      [switch]$RebindDriver, [string]$SandboxRoot = '', [switch]$NoPause)
$ErrorActionPreference = 'Stop'
$Version   = '1.7'
# Progress log in %TEMP%: written line by line from the very start (installer.cmd writes its own lines there first), so a
# failure at any point leaves a record; the full log is also written to <ProgramFiles>\TactriFree\logs\setup.log at the end.
# The one in %TEMP% stays after an uninstall.
$TempLog   = Join-Path $env:TEMP 'tactrifree-setup.log'
try { if((Test-Path -LiteralPath $TempLog) -and (Get-Item -LiteralPath $TempLog).Length -gt 1MB){ Move-Item -LiteralPath $TempLog ($TempLog + '.old') -Force }
      Add-Content -LiteralPath $TempLog -Value ("{0:yyyy-MM-dd HH:mm:ss} setup started: TactriFree-Setup.ps1 {1} ({2}), user {3}, PowerShell {4} {5}-bit, from {6}" -f (Get-Date),
          $Version, $(if($Uninstall){'uninstall'}elseif($Plan){'plan'}else{'install'}), [Environment]::UserName, $PSVersionTable.PSVersion, (8 * [IntPtr]::Size), $PSScriptRoot) -Encoding UTF8 } catch {}
$script:notDone = @()                         # steps that could not be done although setup went on: repeated at the end
$script:curStep = 'checks before starting'
# any error that is not handled on the spot: show it, log it in full, keep the window open
trap {
    $e = $_
    $out = @('', '#####################################################################',
             '  SETUP FAILED - please send a screenshot of this window, or the log file named below.',
             '#####################################################################',
             ('  step   : ' + $script:curStep), ('  error  : ' + $e.Exception.Message), ('  type   : ' + $e.Exception.GetType().FullName))
    if($e.InvocationInfo -and $e.InvocationInfo.ScriptLineNumber){ $out += ('  where  : line ' + $e.InvocationInfo.ScriptLineNumber + ': ' + ([string]$e.InvocationInfo.Line).Trim()) }
    $out += ('  windows: ' + [Environment]::OSVersion.VersionString + ', PowerShell ' + $PSVersionTable.PSVersion + ', ' + (8 * [IntPtr]::Size) + '-bit process')
    $out += ('  log    : ' + $TempLog)
    foreach($m in $out){ Write-Host $m -ForegroundColor Red
        $l = "{0:HH:mm:ss} {1}" -f (Get-Date), $m
        if($script:log){ $script:log.Add($l) }
        try { Add-Content -LiteralPath $TempLog -Value $l -Encoding UTF8 } catch {} }
    try { if($LogDir -and (Test-Path -LiteralPath $LogDir) -and -not $Plan){ Add-Content -LiteralPath $LogFile -Value $script:log -Encoding UTF8 } } catch {}
    if(-not $NoPause){ Read-Host 'Setup did NOT finish. Press Enter to close' | Out-Null }
    exit 1
}
$Here      = $PSScriptRoot
$HwIds     = @('USB\VID_0403&PID_CC4D', 'USB\VID_0403&PID_CC4C&MI_00')   # the cable, and its composite form
$GuidEf    = '{6D1781B7-C987-4F6C-8D4F-1EFC098BEA67}'     # interface ID EcuFlash's built-in library looks for
$Sandbox   = [bool]$SandboxRoot

# ---------------------------------------------------------------- locations
if($Sandbox){
    $PF64 = Join-Path $SandboxRoot 'Program Files'; $PF86 = Join-Path $SandboxRoot 'Program Files (x86)'
    $RegBase = [Microsoft.Win32.RegistryKey]::OpenBaseKey('CurrentUser','Default'); $RegPrefix = 'Software\TactriFreeSandbox\'
    $Reg32Root = $RegPrefix + 'SOFTWARE\WOW6432Node'; $Reg64Root = $RegPrefix + 'SOFTWARE'
} else {
    if(-not [Environment]::Is64BitOperatingSystem){ $PF64 = $env:ProgramFiles; $PF86 = $env:ProgramFiles }
    else { $PF64 = $env:ProgramW6432; if(-not $PF64){ $PF64 = $env:ProgramFiles }; $PF86 = ${env:ProgramFiles(x86)} }
    $RegBase = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64'); $RegPrefix = ''
    $Reg32Root = 'SOFTWARE\WOW6432Node'; $Reg64Root = 'SOFTWARE'
    if(-not [Environment]::Is64BitOperatingSystem){ $Reg32Root = 'SOFTWARE' }
}
$Dir64   = Join-Path $PF64 'TactriFree'
$Dir86   = Join-Path $PF86 'TactriFree'
foreach($d in $Dir64,$Dir86){ if(-not [IO.Path]::IsPathRooted($d) -or (Split-Path $d -Leaf) -ne 'TactriFree'){ throw "Unexpected install folder '$d'" } }
$State   = Join-Path $Dir64 'install-state.json'
$LogDir  = Join-Path $Dir64 'logs'
$LogFile = Join-Path $LogDir 'setup.log'
$PackFiles = @('installer.cmd', 'Uninstall TactriFree.cmd', 'TactriFree-Setup.ps1', 'README.txt', 'LICENSE', 'x86\tactrifree32.dll', 'x64\tactrifree64.dll',
               'bridge\glu32.dll', 'bridge\tactrifree-bridge.ini', 'driver\tactrifree_winusb.inf', 'driver\tactrifree_winusb.cat')
$J2534Key  = 'PassThruSupport.04.04\TactriFree'
$UninstKey = $RegPrefix + 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\TactriFree'

# ---------------------------------------------------------------- helpers
$script:log = New-Object System.Collections.Generic.List[string]
$script:log.Add(('{0:yyyy-MM-dd HH:mm:ss} ----------------------------------------' -f (Get-Date)))
function Say($m){ $l = "{0:HH:mm:ss} {1}" -f (Get-Date), $m; Write-Host $m; $script:log.Add($l)
    try { Add-Content -LiteralPath $TempLog -Value $l -Encoding UTF8 } catch {} }
function Step($m){ $script:curStep = $m; Say ''; Say "== $m" }
function Do-It([string]$what, [scriptblock]$action){ if($Plan){ Say "   [plan] $what" } else { Say "   $what"; & $action } }
function Save-Log(){ if($Plan){ return }; try { New-Item -ItemType Directory -Force $LogDir | Out-Null
    Add-Content -LiteralPath $LogFile -Value $script:log -Encoding UTF8 } catch {} }
function Make-LogDir(){                       # the one folder programs may write to: the driver and the EcuFlash bridge log there
    New-Item -ItemType Directory -Force $LogDir | Out-Null
    # Users (S-1-5-32-545) may create and change files in it; the folders with the DLLs keep their protection
    $o = (& (Join-Path $env:SystemRoot 'System32\icacls.exe') $LogDir /grant '*S-1-5-32-545:(OI)(CI)(M)' 2>&1 | Out-String)
    if($LASTEXITCODE -ne 0){ Say ("   NOTE: programs could not be allowed to write there, their logs go to %TEMP%: " + ($o.Trim() -replace "`r?`n",' | ')) }
    $old = Join-Path $Dir64 'setup.log'         # up to 1.6 the setup log was here: keep its history in the new place
    if(Test-Path -LiteralPath $old){
        if(Test-Path -LiteralPath $LogFile){ Add-Content -LiteralPath $LogFile -Value ([IO.File]::ReadAllLines($old)) -Encoding UTF8; Remove-Item -LiteralPath $old -Force }
        else { Move-Item -LiteralPath $old $LogFile } } }
function Copy-Package($to){                   # the files of this package, nothing else that may lie next to them (a zip unpacked into Downloads)
    foreach($f in $PackFiles){ $src = Join-Path $Here $f; if(-not (Test-Path -LiteralPath $src)){ continue }
        $dst = Join-Path $to $f; New-Item -ItemType Directory -Force (Split-Path $dst -Parent) | Out-Null
        Copy-Item -LiteralPath $src $dst -Force } }
function Is-OurDriver($p){ if(-not (Test-Path -LiteralPath $p)){ return $false }   # a copy of tactrifree32.dll (any version)
    return [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($p)).Contains('TactriFree driver ') }
function Evo-Backups($d){                    # EvoScan's own op20pt32.dll, renamed by setup: newest first (a date in the name = made later)
    return @(Get-ChildItem -LiteralPath $d -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^op20pt32\.dll\.tactrix(-\d{8}-\d{6})?$' } |
             Sort-Object Name -Descending | ForEach-Object { $_.FullName }) }
function File-Hash($p){ return [BitConverter]::ToString([Security.Cryptography.SHA1]::Create().ComputeHash([IO.File]::ReadAllBytes($p))) }
function Evo-Restore($d, $dll){               # put the newest backup back; other backups go only if they are the same file
    $b = @(Evo-Backups $d); if(-not $b.Count){ return }
    $newest = $b[0]; $h = File-Hash $newest
    Do-It "EvoScan ($d): rename $(Split-Path $newest -Leaf) back to op20pt32.dll (EvoScan's original)" { Move-Item -LiteralPath $newest $dll }
    foreach($old in @($b | Select-Object -Skip 1)){
        if((File-Hash $old) -eq $h){ Do-It "EvoScan ($d): delete $(Split-Path $old -Leaf) (same file)" { Remove-Item -LiteralPath $old -Force } }
        else { Say "   EvoScan ($d): $(Split-Path $old -Leaf) kept (an older, different copy)" } } }
function Find-EvoScan(){                      # every EvoScan program folder (holds EvoScan*.exe): default folders + shortcuts
    $c = @()
    foreach($b in @((Join-Path $PF86 'EvoScan'), (Join-Path $PF64 'EvoScan')) | Select-Object -Unique){
        if(Test-Path -LiteralPath $b){ $c += $b; $c += @(Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) } }
    if(-not $Sandbox){                        # EvoScan's shortcuts are MSI-advertised: their working folder is the program folder
        try { $sh = New-Object -ComObject WScript.Shell
              $where = @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
                         (Join-Path $env:PUBLIC 'Desktop'), [Environment]::GetFolderPath('Desktop'))
              foreach($l in @(Get-ChildItem -LiteralPath $where -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'evo ?scan' })){
                  $k = $sh.CreateShortcut($l.FullName); $c += $k.WorkingDirectory
                  if($k.TargetPath){ $c += (Split-Path $k.TargetPath -Parent) } } } catch {} }
    $r = @(); foreach($d in $c){ if(-not $d){ continue }; $d = $d.TrimEnd('\')
        if((Test-Path -LiteralPath $d) -and @(Get-ChildItem -LiteralPath $d -Filter 'evoscan*.exe' -ErrorAction SilentlyContinue).Count -and
           -not ($r | Where-Object { $_ -ieq $d })){ $r += $d } }
    return $r }
function Is-Bridge($p){ if(-not (Test-Path -LiteralPath $p)){ return $false }
    return [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($p)).Contains('TactriFree EcuFlash bridge') }
function Reg-Set($path, $values){             # $values: ordered hashtable name -> string | int
    $k = $RegBase.CreateSubKey($path)
    foreach($n in $values.Keys){ $v = $values[$n]
        if($v -is [int]){ $k.SetValue($n, $v, 'DWord') } else { $k.SetValue($n, [string]$v, 'String') } }
    $k.Close() }
function Reg-Delete($path){ if($RegBase.OpenSubKey($path)){ $RegBase.DeleteSubKeyTree($path, $false) } }
function J2534-Values($name, $dll){
    $v = [ordered]@{ Name=$name; Vendor='TactriFree'; ConfigApplication=''; FunctionLibrary=$dll; DeviceId=0;
        CAN=1; ISO9141=1; ISO9141_CH1=1; ISO9141_CH2=1; ISO9141_CH3=1; ISO14230=1; ISO14230_CH1=1; ISO14230_CH2=1;
        ISO14230_CH3=0; ISO15765=1; J1850PWM=0; J1850VPW=0 }   # the cable has no third ISO14230 channel
    return $v }
function Cable-Status(){                      # @{present; service; guids} for the J2534-mode cable (CC4D / CC4C&MI_00)
    $r = @{ present=$false; service=''; guids=@(); instance='' }
    $dev = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_0403&PID_CC4D\*' -or $_.InstanceId -like 'USB\VID_0403&PID_CC4C&MI_00\*' } |
        Sort-Object { -not $_.Present }, { -not ($_.Status -eq 'OK') } | Select-Object -First 1   # a plugged-in cable before a stale entry
    if(-not $dev){ return $r }
    $r.instance = $dev.InstanceId; $r.present = ($dev.Status -eq 'OK' -or $dev.Present)
    try { $r.service = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName DEVPKEY_Device_Service).Data } catch {}
    try { $p = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dev.InstanceId)\Device Parameters" -ErrorAction Stop
          $g = @(); if($p.DeviceInterfaceGUIDs){ $g += $p.DeviceInterfaceGUIDs }; if($p.DeviceInterfaceGUID){ $g += $p.DeviceInterfaceGUID }
          $r.guids = $g } catch {}
    return $r }
function Find-EcuFlash(){
    if($EcuFlashDir){ return $EcuFlashDir }
    if($Sandbox){ return (Join-Path $SandboxRoot 'EcuFlash') }
    foreach($root in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'){
        foreach($k in (Get-ChildItem $root -ErrorAction SilentlyContinue)){
            $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if($p.DisplayName -like 'EcuFlash*'){
                foreach($cand in @($p.InstallLocation, ($(if($p.UninstallString){ Split-Path ($p.UninstallString.Trim('"')) -Parent })))){
                    if($cand -and (Test-Path -LiteralPath (Join-Path $cand 'ecuflash.exe'))){ return $cand } } } } }
    $def = Join-Path ${env:ProgramFiles(x86)} 'OpenECU\EcuFlash'
    if(Test-Path -LiteralPath (Join-Path $def 'ecuflash.exe')){ return $def }
    return '' }
function EcuFlash-Icons($ef){                 # EcuFlash icons that open another copy of it: text for each
    $r = @(); $good = $ef.TrimEnd('\')
    if($Sandbox){ $where = @((Join-Path $SandboxRoot 'Desktop')) }
    else { $where = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:PUBLIC 'Desktop'), (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
                      (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'), (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar')) }
    try { $sh = New-Object -ComObject WScript.Shell } catch { return $r }
    foreach($w in $where){ if(-not $w -or -not (Test-Path -LiteralPath $w)){ continue }
        $deep = $w -notmatch '\\Desktop$'        # the desktop can hold whole folder trees: only its own icons
        foreach($l in @(Get-ChildItem -LiteralPath $w -Filter '*.lnk' -Recurse:$deep -ErrorAction SilentlyContinue)){
            try { $t = [string]$sh.CreateShortcut($l.FullName).TargetPath } catch { continue }
            if(-not $t -or (Split-Path $t -Leaf) -ine 'ecuflash.exe'){ continue }
            $td = Split-Path $t -Parent
            if($td -ine $good -and -not (Is-Bridge (Join-Path $td 'glu32.dll'))){ $r += "the icon `"$($l.FullName)`" opens $t" } }
        # the program itself copied there instead of a shortcut (not the EcuFlash installer, ecuflash_1444870_win.exe)
        foreach($x in @(Get-ChildItem -LiteralPath $w -Filter 'ecuflash*.exe' -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^ecuflash( - .*| \(\d+\))?\.exe$' })){
            if(-not (Is-Bridge (Join-Path $w 'glu32.dll'))){ $r += "`"$($x.FullName)`" is a copy of the program, not a shortcut" } } }
    return $r }
function Inf-Version($inf){                  # DriverVer = mm/dd/yyyy,a.b.c.d  ->  [version]
    $m = Select-String -LiteralPath $inf -Pattern 'DriverVer\s*=\s*[^,]*,\s*([0-9.]+)' | Select-Object -First 1
    if($m){ return [version]$m.Matches[0].Groups[1].Value }; return [version]'0.0' }
function Driver-Packages(){                   # every package in the driver store: @{pub; orig; prov; signer; ver}
    # XML output (Windows 11 / newer Windows 10), else the text output. Its labels are in the Windows language, so the text is
    # read by the order and the form of the values: oemN.inf starts a package, then original name, provider, ..., version, signer
    $ErrorActionPreference = 'Continue'; $r = @(); $x = ''
    try { $x = (& pnputil.exe /enum-drivers /format xml 2>&1 | Out-String) } catch {}
    if($x.TrimStart().StartsWith('<?xml')){
        foreach($d in @(([xml]$x).PnpUtil.Driver)){ if(-not $d){ continue }
            $v = [version]'0.0'; if("$($d.DriverVersion)" -match '([0-9]+(\.[0-9]+){1,3})\s*$'){ $v = [version]$Matches[1] }
            $r += [pscustomobject]@{ pub="$($d.DriverName)"; orig="$($d.OriginalName)"; prov="$($d.ProviderName)"; signer="$($d.SignerName)"; ver=$v } }
        return $r }
    $cur = $null; $next = ''
    foreach($line in (& pnputil.exe /enum-drivers)){
        if($line -notmatch '^[^:\uFF1A]+[:\uFF1A]\s*(.*)$'){ continue }; $val = $Matches[1].Trim()
        if($val -match '^oem\d+\.inf$'){ if($cur){ $r += [pscustomobject]$cur }
            $cur = [ordered]@{ pub=$val; orig=''; prov=''; signer=''; ver=[version]'0.0' }; $next = 'orig' }
        elseif(-not $cur){ continue }
        elseif($next -eq 'orig'){ $cur.orig = $val; $next = 'prov' }
        elseif($next -eq 'prov'){ $cur.prov = $val; $next = 'ver' }
        elseif($next -eq 'ver' -and $val -match '^\d+\D\d+\D\d+\D?\s+([0-9]+(\.[0-9]+){1,3})$'){ $cur.ver = [version]$Matches[1]; $next = 'signer' }
        elseif($next -eq 'signer'){ $cur.signer = $val; $next = '' } }
    if($cur){ $r += [pscustomobject]$cur }
    return $r }
function Our-Packages(){                      # every TactriFree WinUSB package in the driver store: @{pub; ver}
    return @(Driver-Packages | Where-Object { $_.orig -ieq 'tactrifree_winusb.inf' }) }
function Package-Catalog($pub){               # the catalog Windows keeps for an installed driver package oemN.inf ('' if not found)
    $c = Join-Path $env:SystemRoot ('System32\CatRoot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}\' + [IO.Path]::GetFileNameWithoutExtension($pub) + '.cat')
    if(Test-Path -LiteralPath $c){ return $c }
    try { $k = @((Get-ItemProperty ('HKLM:\SYSTEM\DriverDatabase\DriverInfFiles\' + $pub) -ErrorAction Stop).'(default)')[0]
          $f = Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot "System32\DriverStore\FileRepository\$k") -Filter '*.cat' -ErrorAction Stop | Select-Object -First 1
          if($f){ return $f.FullName } } catch {}
    return '' }
function Catalog-Signer($pub){                # thumbprint of the certificate that signed that package ('' if not readable)
    $c = Package-Catalog $pub; if(-not $c){ return '' }
    $s = Get-AuthenticodeSignature -LiteralPath $c
    if($s.SignerCertificate){ return $s.SignerCertificate.Thumbprint }; return '' }
function Tactrix-Items(){                     # the original Tactrix drivers on this PC: @{kind; id; text; ...}
    $r = @()
    if(-not $Sandbox){
        foreach($p in @(Driver-Packages | Where-Object { $_.orig -ine 'tactrifree_winusb.inf' -and
                        ($_.orig -ieq 'openport2.inf' -or ($_.prov + ' ' + $_.signer) -match 'Tactrix') })){
            $what = if($p.orig -ieq 'openport2.inf'){ 'OpenPort 2.0 driver (openport.sys)' }
                    elseif($p.orig -match '^ftdi'){ 'OpenPort 1.3 driver (FTDI; blocks Windows Memory integrity)' } else { 'driver' }
            $r += [pscustomobject]@{ kind='package'; id=$p.pub; text="Tactrix $what - driver package $($p.pub) ($($p.orig) v$($p.ver))" } }
        $sk = 'HKLM:\SYSTEM\CurrentControlSet\Services\openport'
        if(Test-Path $sk){ $ip = [string](Get-ItemProperty $sk -ErrorAction SilentlyContinue).ImagePath
            if($ip -match 'openport\.sys'){ $r += [pscustomobject]@{ kind='service'; id='openport'; text='Tactrix kernel driver service "openport" (openport.sys)' } } }
        foreach($store in 'TrustedPublisher','Root'){
            foreach($c in @(Get-ChildItem "Cert:\LocalMachine\$store" -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like 'CN=Tactrix*' })){
                $r += [pscustomobject]@{ kind='cert'; id=$c.PSPath; text="certificate '$($c.Subject.Split(',')[0])' in $store (lets Tactrix drivers install without asking)" } } }
    }
    foreach($root in @($Reg32Root, $Reg64Root) | Select-Object -Unique){
        $pk = $RegBase.OpenSubKey($root + '\PassThruSupport.04.04'); if(-not $pk){ continue }
        foreach($n in $pk.GetSubKeyNames()){
            if($n -like 'TactriFree*'){ continue }   # ours (incl. old test entries named "... for Tactrix ...")
            $k = $pk.OpenSubKey($n); if(-not $k){ continue }
            $nm = [string]$k.GetValue('Name'); $vd = [string]$k.GetValue('Vendor'); $fl = [string]$k.GetValue('FunctionLibrary'); $k.Close()
            if($vd -match 'Tactrix' -or $n -match '^Tactrix' -or $nm -match '^Tactrix'){
                $r += [pscustomobject]@{ kind='j2534'; id=($root + '\PassThruSupport.04.04\' + $n); dll=$fl
                    text="J2534 entry '$n' for $(if($root -match 'WOW6432Node'){'32'}else{'64'})-bit programs$(if($fl){" ($fl)"})" } } }
        $pk.Close() }
    return $r }
function Read-State(){ if(-not (Test-Path -LiteralPath $State)){ return $null }
    try { return (Get-Content -LiteralPath $State -Raw | ConvertFrom-Json) }
    catch { Say "   the install record is damaged and is ignored ($State)"; return $null } }   # it used to stop install AND uninstall
function Save-State(){ if($Plan){ return }                 # install record; written after step 3 too (partial installs)
    New-Item -ItemType Directory -Force $Dir64 | Out-Null; ($script:st | ConvertTo-Json) | Set-Content -Path $State -Encoding UTF8 }

# P/Invoke for the forced driver update (same call Zadig/libwdi use; must run in 64-bit PowerShell on 64-bit Windows)
$newdev = @'
using System; using System.Runtime.InteropServices;
public static class TfNewDev {
  [DllImport("newdev.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern bool UpdateDriverForPlugAndPlayDevicesW(IntPtr hwnd, string hwid, string inf, uint flags, out bool reboot);
  // the error is read right here: read later from PowerShell it can already be overwritten by PowerShell's own calls
  // (it then showed as 0: "binding failed, error 0x00000000", ciper/tactrifree#1)
  public static bool Bind(string hwid, string inf, uint flags, out bool reboot, out int err){
    bool ok = UpdateDriverForPlugAndPlayDevicesW(IntPtr.Zero, hwid, inf, flags, out reboot);
    err = ok ? 0 : Marshal.GetLastWin32Error(); return ok; }
}
'@

# ---------------------------------------------------------------- preconditions
Say "TactriFree $Version setup  ($(if($Uninstall){'uninstall'}else{'install'})$(if($Plan){', PLAN ONLY - nothing is changed'})$(if($Sandbox){', SANDBOX '+$SandboxRoot}))"
if(-not $Sandbox -and -not $Plan){
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if(-not $admin){ throw 'Run as Administrator (right-click > Run as administrator, or use "installer.cmd").' }
    if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){
        throw 'Run from 64-bit PowerShell (the .cmd launchers do this).' }
}
if(Get-Process ecuflash -ErrorAction SilentlyContinue){ throw 'Close EcuFlash first.' }
foreach($pn in 'FastECU','tcuflash'){ if(Get-Process $pn -ErrorAction SilentlyContinue){ throw "Close $pn first." } }
if(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'evoscan*' }){ throw 'Close EvoScan first.' }
if(Get-Process javaw -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'RomRaider' }){ throw 'Close RomRaider first.' }

# ================================================================= UNINSTALL
if($Uninstall){
    $st = Read-State
    if(-not $st){ Say "No install record ($State): removing only what is recognisably TactriFree's." }
    Step 'EcuFlash bridge'
    $ef = if($st -and $st.bridgeDir){ $st.bridgeDir } else { Find-EcuFlash }
    if($ef -and (Is-Bridge (Join-Path $ef 'glu32.dll'))){
        Do-It "remove $ef\glu32.dll (the bridge)" { Remove-Item -LiteralPath (Join-Path $ef 'glu32.dll') -Force }
        if($st -and $st.bridgeIniInstalled){ Do-It "remove $ef\tactrifree-bridge.ini" { Remove-Item -LiteralPath (Join-Path $ef 'tactrifree-bridge.ini') -Force -ErrorAction SilentlyContinue } }
    } else { Say '   no bridge found - nothing to do' }
    Step 'EvoScan'
    $evo = @(); if($st -and $st.evoscanDirs){ $evo += @($st.evoscanDirs) }
    foreach($d in @(Find-EvoScan)){ if(-not ($evo | Where-Object { $_ -ieq $d })){ $evo += $d } }
    $any = $false
    foreach($d in $evo){ $dll = Join-Path $d 'op20pt32.dll'
        try {
        if(Is-OurDriver $dll){ $any = $true
            Do-It "EvoScan ($d): delete op20pt32.dll (TactriFree's copy)" { Remove-Item -LiteralPath $dll -Force }
            Evo-Restore $d $dll }
        elseif(@(Evo-Backups $d).Count -and -not (Test-Path -LiteralPath $dll)){ $any = $true; Evo-Restore $d $dll }
        } catch { $any = $true; Say "   NOT done: $($_.Exception.Message)"
            $script:notDone += "EvoScan ($d) still has TactriFree's op20pt32.dll: close every program that may be using it, then run `"Uninstall TactriFree.cmd`" from the package folder" } }
    if(-not $any){ Say '   no TactriFree copy in an EvoScan folder - nothing to do' }
    Step 'USB driver'
    # the recorded package and any other TactriFree package (left by a reinstall or an interrupted install)
    $pk = @(); if(-not $Sandbox){ $pk = @(Our-Packages | ForEach-Object { $_.pub }) }
    if($st -and $st.driverInf -and $pk -notcontains $st.driverInf){ $pk += $st.driverInf }
    if($pk){ foreach($p in $pk){
        Do-It "remove driver package $p (the cable returns to the next best driver after a replug)" {
            $o = & pnputil.exe /delete-driver $p /uninstall /force 2>&1; Say ("   pnputil: " + (($o | Out-String).Trim() -replace "`r?`n",' | ')) } } }
    else { Say '   no TactriFree driver package installed - left as it is' }
    # the recorded certificate AND any other TactriFree signing certificate (e.g. left by an interrupted install).
    # Sandbox: only its own recorded certificate, and never one that is also in the machine stores - Cert:\CurrentUser\Root,
    # \TrustedPublisher and \CA also SHOW the LocalMachine certificates, and run as Administrator a removal there deletes the
    # machine copy (a sandbox test removed a real installation's certificates this way)
    $machine = @(); if($Sandbox){ $machine = @(Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\LocalMachine\CA -ErrorAction SilentlyContinue | ForEach-Object { $_.Thumbprint }) }
    $isOurs = { param($c) if($Sandbox){ $st -and $st.certThumbprint -and $c.Thumbprint -eq $st.certThumbprint -and $machine -notcontains $c.Thumbprint }
                          else { ($st -and $st.certThumbprint -and $c.Thumbprint -eq $st.certThumbprint) -or $c.Subject -like 'CN=TactriFree local driver signing*' } }
    foreach($store in 'Root','TrustedPublisher'){
        $sp = if($Sandbox){ "Cert:\CurrentUser\$store" } else { "Cert:\LocalMachine\$store" }
        foreach($c in @(Get-ChildItem $sp -ErrorAction SilentlyContinue | Where-Object { & $isOurs $_ })){
            Do-It "remove the local TactriFree signing certificate $($c.Thumbprint.Substring(0,8)) from $store" { Remove-Item $c.PSPath -Force } } }
    # Windows keeps a cached copy of the (public) certificate in the user's Intermediate store when it checks the signature
    foreach($c in @(Get-ChildItem Cert:\CurrentUser\CA -ErrorAction SilentlyContinue | Where-Object { & $isOurs $_ })){
        Do-It "remove the cached copy of TactriFree certificate $($c.Thumbprint.Substring(0,8)) from your Intermediate store" { Remove-Item $c.PSPath -Force } }
    Step 'J2534 registry entries'
    foreach($rk in ($Reg32Root + '\' + $J2534Key), ($Reg64Root + '\' + $J2534Key)){
        if($RegBase.OpenSubKey($rk)){ Do-It "delete HKLM\$rk" { Reg-Delete $rk } } }
    Step 'Files'
    foreach($f in (Join-Path $Dir86 'tactrifree32.dll'), (Join-Path $Dir64 'tactrifree64.dll')){
        if(Test-Path $f){ Do-It "delete $f" { Remove-Item -LiteralPath $f -Force } } }
    Do-It "delete the Settings > Apps entry" { Reg-Delete $UninstKey }
    if(-not $Plan){
        Remove-Item -LiteralPath $State -Force -ErrorAction SilentlyContinue
        if($Sandbox){ foreach($d in $Dir86, $Dir64){ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
        else {
            # this script may be running from <ProgramFiles>\TactriFree\setup: remove both folders a few seconds after it exits
            $cmd = "/c timeout /t 4 /nobreak >nul & rmdir /s /q `"$Dir64`" & rmdir /s /q `"$Dir86`""
            # started in the Windows folder: a working folder inside TactriFree's would block its own removal
            Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList $cmd -WindowStyle Hidden -WorkingDirectory $env:SystemRoot }
    }
    if($st -and @($st.tactrixRemoved).Count){ Say ''; Say 'The original Tactrix drivers removed at install are not restored: reinstall EcuFlash (with its driver option) to get them back.' }
    Say ''; if($Plan){ Say 'Plan complete - nothing was changed.'; exit 0 }; Say 'TactriFree removed. Unplug and replug the cable.'
    foreach($m in $script:notDone){ Say ''; Say "ATTENTION: $m." }
    if(-not $NoPause -and -not $Sandbox){ Read-Host 'Press Enter to close' | Out-Null }
    exit 0
}

# ================================================================= INSTALL
foreach($f in 'x86\tactrifree32.dll','x64\tactrifree64.dll','bridge\glu32.dll','bridge\tactrifree-bridge.ini','driver\tactrifree_winusb.inf','driver\tactrifree_winusb.cat'){
    if(-not (Test-Path -LiteralPath (Join-Path $Here $f))){ throw "Package file missing: $f (run this from the TactriFree package folder)." } }
$st = [ordered]@{ version=$Version; installed=(Get-Date).ToString('s'); sandbox=$Sandbox; files=@(); bridgeDir=''; bridgeIniInstalled=$false;
                  driverInf=''; certThumbprint=''; driverNote=''; tactrixRemoved=@(); evoscanDirs=@() }
$prev = Read-State; if($prev){ foreach($k in 'driverInf','certThumbprint','bridgeDir','bridgeIniInstalled','tactrixRemoved','evoscanDirs'){ if($prev.$k){ $st[$k] = $prev.$k } } }

Step '1. Driver files'
Do-It "copy tactrifree32.dll -> $Dir86" { New-Item -ItemType Directory -Force $Dir86 | Out-Null; Copy-Item -LiteralPath (Join-Path $Here 'x86\tactrifree32.dll') $Dir86 -Force }
Do-It "copy tactrifree64.dll -> $Dir64" { New-Item -ItemType Directory -Force $Dir64 | Out-Null; Copy-Item -LiteralPath (Join-Path $Here 'x64\tactrifree64.dll') $Dir64 -Force }
Do-It "copy this setup (for uninstall) -> $Dir64\setup" {
    $sd = Join-Path $Dir64 'setup'
    if((Resolve-Path -LiteralPath $Here).Path.TrimEnd('\') -ne $sd.TrimEnd('\')){
        New-Item -ItemType Directory -Force $sd | Out-Null
        Copy-Package $sd } }
Do-It "log folder $LogDir (setup, driver and EcuFlash bridge)" { try { Make-LogDir } catch { Say "   NOTE: not made, the logs go to %TEMP%: $($_.Exception.Message)" } }
$st.files = @((Join-Path $Dir86 'tactrifree32.dll'), (Join-Path $Dir64 'tactrifree64.dll'))

Step '2. J2534 registry entries'
foreach($root in @($Reg32Root, $Reg64Root) | Select-Object -Unique){
    $pk = $RegBase.OpenSubKey($root + '\PassThruSupport.04.04'); if(-not $pk){ continue }
    foreach($n in $pk.GetSubKeyNames()){
        if($n -eq 'TactriFree'){ continue }
        $k = $pk.OpenSubKey($n); if(-not $k){ continue }       # key gone between listing and opening
        $nm = [string]$k.GetValue('Name'); $fl = [string]$k.GetValue('FunctionLibrary'); $k.Close()
        if(($n + ' ' + $nm) -match 'OpenPort|Tactrix' -and $fl -and -not (Test-Path -LiteralPath $fl)){
            Do-It "remove broken J2534 entry '$n' (its DLL $fl does not exist)" { Reg-Delete ($root + '\PassThruSupport.04.04\' + $n) } } }
    $pk.Close() }
$k32 = $Reg32Root + '\' + $J2534Key; $k64 = $Reg64Root + '\' + $J2534Key
Do-It "HKLM\$k32  -> tactrifree32.dll (32-bit programs)" { Reg-Set $k32 (J2534-Values 'TactriFree J2534 for OpenPort 2.0' (Join-Path $Dir86 'tactrifree32.dll')) }
if([Environment]::Is64BitOperatingSystem -or $Sandbox){
    Do-It "HKLM\$k64  -> tactrifree64.dll (64-bit programs)" { Reg-Set $k64 (J2534-Values 'TactriFree J2534 for OpenPort 2.0 (64-bit)' (Join-Path $Dir64 'tactrifree64.dll')) } }

Step '3. USB driver (WinUSB)'
$cs = if($Sandbox){ @{ present=$false; service=''; guids=@() } } else { Cable-Status }
$hasEf = @($cs.guids | Where-Object { $_ -ieq $GuidEf }).Count -gt 0
Say ("   cable: " + $(if($cs.instance){ "$($cs.instance), driver service '$($cs.service)', interface IDs $(($cs.guids) -join ' ')" } else { 'not seen on this PC yet' }))
$newVer = Inf-Version (Join-Path $Here 'driver\tactrifree_winusb.inf')
$ours = if($Sandbox){ @() } else { @(Our-Packages) }
$curInf = ''; if($cs.instance){ try { $curInf = [string](Get-PnpDeviceProperty -InstanceId $cs.instance -KeyName DEVPKEY_Device_DriverInfPath).Data } catch {} }
$curOurs = @($ours | Where-Object { $_.pub -ieq $curInf }) | Select-Object -First 1
$older = @($ours | Where-Object { $_.ver -lt $newVer })
$current = @($ours | Where-Object { $_.ver -ge $newVer })
if($ours){ Say ("   TactriFree driver packages in Windows: " + (($ours | ForEach-Object { "$($_.pub) v$($_.ver)" }) -join ', ') + "; this setup has v$newVer") }
$upgrade = $older.Count -gt 0 -and (($curOurs -and $curOurs.ver -lt $newVer) -or (-not $curOurs -and -not $current -and -not (($cs.service -ieq 'WinUSB') -and $hasEf)))
if($SkipDriver){ Say '   skipped (-SkipDriver)'; $st.driverNote = 'skipped' }
elseif($curOurs -and $curOurs.ver -ge $newVer -and -not $RebindDriver){
    Say "   the cable already uses TactriFree's driver package v$($curOurs.ver) - up to date"
    $st.driverNote = 'TactriFree package current' }
elseif(-not $upgrade -and ($cs.service -ieq 'WinUSB') -and $hasEf -and -not $RebindDriver){
    Say '   already on WinUSB with the interface ID EcuFlash needs - kept as it is (-RebindDriver to replace it with TactriFree''s package)'
    $st.driverNote = 'existing WinUSB binding kept' }
else {
    if($upgrade){ Say ("   replacing the older TactriFree driver package (" + (($older | ForEach-Object { "$($_.pub) v$($_.ver)" }) -join ', ') + ") with v$newVer" +
                      $(if($cs.instance -and $cs.present){ '; the cable is plugged in: it disconnects for a moment while it is re-bound' } else { '' })) }
    $script:inUseInf = ''
    $work = Join-Path ([IO.Path]::GetTempPath()) ('tactrifree-driver-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
    # try/finally: if anything below fails, the temporary folder still goes and what WAS done (certificate, driver
    # package) is recorded, so -Uninstall can remove it
    try {
    Do-It "prepare the driver package in $work" { New-Item -ItemType Directory -Force $work | Out-Null
        Copy-Item -LiteralPath (Join-Path $Here 'driver\tactrifree_winusb.inf'), (Join-Path $Here 'driver\tactrifree_winusb.cat') $work }
    $certStore = if($Sandbox){ 'Cert:\CurrentUser\My' } else { 'Cert:\LocalMachine\My' }
    $script:cert = $null
    Do-It "create a signing certificate for this PC only and sign the catalog with it" {
        $script:cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=TactriFree local driver signing ($env:COMPUTERNAME)" `
            -CertStoreLocation $certStore -KeyExportPolicy NonExportable -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 `
            -NotAfter (Get-Date).AddYears(30)
        $sig = Set-AuthenticodeSignature -FilePath (Join-Path $work 'tactrifree_winusb.cat') -Certificate $script:cert -HashAlgorithm SHA256
        if($sig.Status -ne 'Valid' -and $sig.Status -ne 'UnknownError'){ throw "catalog signing failed: $($sig.Status) $($sig.StatusMessage)" }
        $st.certThumbprint = $script:cert.Thumbprint
        $pub = Join-Path $work 'tactrifree-local.cer'; Export-Certificate -Cert $script:cert -FilePath $pub | Out-Null
        foreach($store in 'Root','TrustedPublisher'){
            $sp = if($Sandbox){ "Cert:\CurrentUser\$store" } else { "Cert:\LocalMachine\$store" }
            if($Sandbox -and $store -eq 'Root'){ Say '   (sandbox: not adding to Root - Windows would ask)'; continue }
            Import-Certificate -FilePath $pub -CertStoreLocation $sp | Out-Null; Say "   trusted on this PC: $store" }
        Remove-Item $script:cert.PSPath -DeleteKey -Force       # private key gone: the certificate can never sign again
        Say "   private key deleted (certificate $($script:cert.Thumbprint))"
        if(-not $Sandbox){ $chk = Get-AuthenticodeSignature (Join-Path $work 'tactrifree_winusb.cat')
            if($chk.Status -ne 'Valid'){ throw "catalog signature not valid after trusting the certificate: $($chk.Status) $($chk.StatusMessage)" }
            Say '   catalog signature: Valid' } }
    if($Sandbox){ Say '   (sandbox: driver package not installed)' }
    else {
        Do-It "add the driver package to Windows (pnputil /add-driver)" {
            $o = (& pnputil.exe /add-driver (Join-Path $work 'tactrifree_winusb.inf') 2>&1 | Out-String)
            Say ("   pnputil: " + ($o.Trim() -replace "`r?`n",' | '))
            $m = [regex]::Match($o, 'oem\d+\.inf'); if(-not $m.Success){ throw 'pnputil did not add the package (see above).' }
            $st.driverInf = $m.Value
            # for a package identical to one it already has, Windows answers "already exists" and keeps ITS copy, signed at
            # an earlier install: the certificate just made then signs nothing, and the earlier one may no longer be
            # trusted. That copy is removed and the package added again, so the cable gets the package signed just now.
            $signer = Catalog-Signer $st.driverInf
            if($signer -and $signer -ne $script:cert.Thumbprint){
                Say "   Windows kept its earlier copy $($st.driverInf) (signed at an earlier install by certificate $($signer.Substring(0,8))) - replace it with the package signed just now"
                $r = (& pnputil.exe /delete-driver $st.driverInf /uninstall /force 2>&1 | Out-String); Say ("   pnputil: " + ($r.Trim() -replace "`r?`n",' | '))
                $o = (& pnputil.exe /add-driver (Join-Path $work 'tactrifree_winusb.inf') 2>&1 | Out-String)
                Say ("   pnputil: " + ($o.Trim() -replace "`r?`n",' | '))
                $m = [regex]::Match($o, 'oem\d+\.inf'); if(-not $m.Success){ throw 'pnputil did not add the package (see above).' }
                $st.driverInf = $m.Value
                $signer = Catalog-Signer $st.driverInf
                if($signer -and $signer -ne $script:cert.Thumbprint){
                    throw "Windows still uses its earlier copy of the driver package ($($st.driverInf), signed by certificate $signer); uninstall TactriFree, then run setup again" } } }
        Do-It "bind the cable to it (forced, like Zadig's Replace Driver)" {
            Add-Type -TypeDefinition $newdev
            $reboot = $false
            $ok = $false; [int]$err = 0
            foreach($id in $HwIds){                 # whichever form of the cable is plugged in
                $ok = [TfNewDev]::Bind($id, (Join-Path $work 'tactrifree_winusb.inf'), 1, [ref]$reboot, [ref]$err)
                if($ok -or $err -ne 0xE000020B){ break } }
            $script:inUseInf = $st.driverInf                 # the package the cable is (or will be) on
            if($ok){ Say "   cable bound to WinUSB$(if($reboot){' (Windows asks for a restart)'})"; $st.driverNote = 'TactriFree package bound' }
            elseif($err -eq 0xE000020B){ Say '   cable not plugged in: the package is installed and Windows will use it when the cable is plugged in'
                                         $st.driverNote = 'staged (cable absent)' }
            else {
                # Windows reported a failure (seen as error 0 when setup runs again over an installed TactriFree, reported by
                # aalesv in ciper/tactrifree#1). What counts is where the cable is now: on WinUSB with a TactriFree driver
                # package it is ready, whatever the call returned; anything else stops setup with the details.
                $now = Cable-Status; $nowInf = ''
                if($now.instance){ try { $nowInf = [string](Get-PnpDeviceProperty -InstanceId $now.instance -KeyName DEVPKEY_Device_DriverInfPath).Data } catch {} }
                # only a package of THIS version counts: an older one is removed right below
                $nowOurs = $nowInf -and @(Our-Packages | Where-Object { $_.pub -ieq $nowInf -and $_.ver -ge $newVer }).Count -gt 0
                if($now.present -and $now.service -ieq 'WinUSB' -and $nowOurs){
                    $script:inUseInf = $nowInf; $st.driverInf = $nowInf   # record the package actually in use (uninstall removes it)
                    Say ("   Windows reported error 0x{0:X8} for the bind, but the cable is on WinUSB with TactriFree's driver package {1} - OK" -f $err, $nowInf)
                    $st.driverNote = 'TactriFree package in use (bind reported error 0x{0:X8})' -f $err }
                elseif(-not $now.present){
                    Say ("   bind reported error 0x{0:X8} and the cable is not plugged in: the package is installed and Windows will use it when the cable is plugged in" -f $err)
                    $st.driverNote = 'staged (cable absent)' }
                else { throw ("binding failed, error 0x{0:X8}; the cable is on driver service '{1}', INF '{2}'" -f $err, $now.service, $nowInf) } } }
        # every other TactriFree package goes, same version included (a re-run with -RebindDriver or a reinstall used to
        # leave the previous one behind, unrecorded); never the one the cable is on now
        # (listed again: the package list may have changed above)
        $stale = @($(if($Plan){ $ours } else { Our-Packages }) | Where-Object { $_.pub -ine $st.driverInf -and $_.pub -ine $script:inUseInf })
        foreach($o in $stale){
            Do-It "remove the previous TactriFree driver package $($o.pub) v$($o.ver)" {
                $r = (& pnputil.exe /delete-driver $o.pub /uninstall /force 2>&1 | Out-String); Say ("   pnputil: " + ($r.Trim() -replace "`r?`n",' | ')) } }
        # signing certificates: keep every one that signs a TactriFree package still in Windows (the new one, or an
        # earlier one the cable stays on), remove the other TactriFree ones. Nothing is removed if a signer can't be read.
        if($Plan){ Say '   [plan] remove TactriFree signing certificates that sign none of the TactriFree driver packages left in Windows' }
        else {
            $keep = @(); $known = $true
            foreach($p in @(Our-Packages)){ $t = Catalog-Signer $p.pub; if($t){ $keep += $t } else { $known = $false } }
            if(-not $known){ Say '   the signer of a TactriFree driver package could not be read - earlier signing certificates kept' }
            else {
                foreach($store in 'Root','TrustedPublisher'){
                    foreach($c in @(Get-ChildItem "Cert:\LocalMachine\$store" | Where-Object { $_.Subject -like 'CN=TactriFree local driver signing*' -and $keep -notcontains $_.Thumbprint })){
                        Do-It "remove the unused TactriFree signing certificate $($c.Thumbprint.Substring(0,8)) from $store" { Remove-Item $c.PSPath -Force } } } } }
    }
    } finally {
        if(-not $Plan){ Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue; Save-State } }
}

Step '4. Original Tactrix drivers'
$tx = @(Tactrix-Items)
if(-not $tx){ Say '   none found' }
elseif($SkipDriver){ Say '   found, but kept (-SkipDriver: the cable may still be using them)' }
else {
    Say '   found on this PC (not needed by TactriFree; reinstalling EcuFlash with its driver option puts them back):'
    foreach($i in $tx){ Say "    - $($i.text)" }
    # removed without asking (user decision 2026-12-03); every removal is shown and logged
    $yes = -not $Plan
    if($Plan){ Say '   [plan] removes them' } else { Say '   removing them:' }
    if($yes){
        $st.tactrixRemoved = @($st.tactrixRemoved)
        $order = @{ package=0; service=1; j2534=2; cert=3 }
        foreach($i in @($tx | Sort-Object { $order[$_.kind] })){
            try {
                switch($i.kind){
                    'package' {     # /uninstall: devices still using it (e.g. an unplugged cable's old entry) drop it; no /force
                        $o = (& pnputil.exe /delete-driver $i.id /uninstall 2>&1 | Out-String).Trim()
                        $gone = -not @(Driver-Packages | Where-Object { $_.pub -ieq $i.id })
                        Say ("   $(if($gone){'removed'}else{'NOT removed'}): $($i.text)$(if(-not $gone){' - pnputil: ' + ($o -replace "`r?`n",' | ')})") }
                    'service' {
                        $o = (& sc.exe delete openport 2>&1 | Out-String).Trim(); Say "   service openport: $($o -replace "`r?`n",' | ')"
                        $sys = Join-Path $env:SystemRoot 'System32\drivers\openport.sys'
                        if(Test-Path $sys){ Remove-Item -LiteralPath $sys -Force -ErrorAction SilentlyContinue
                            Say "   $(if(Test-Path $sys){'NOT removed (in use until a restart)'}else{'removed'}): $sys" }
                        else { Say "   $sys already removed by Windows with the driver package" } }
                    'j2534' {
                        Reg-Delete $i.id; Say "   removed: $($i.text)"
                        $others = @($tx | Where-Object { $_.kind -eq 'j2534' -and $_.id -ne $i.id -and $_.dll -ieq $i.dll -and $RegBase.OpenSubKey($_.id) })
                        if($i.dll -and (Split-Path $i.dll -Leaf) -match '^op20pt' -and -not $others){
                            if(Test-Path -LiteralPath $i.dll){ Remove-Item -LiteralPath $i.dll -Force -ErrorAction SilentlyContinue
                                Say "   $(if(Test-Path -LiteralPath $i.dll){'NOT removed (in use)'}else{'removed'}): $($i.dll)" }
                            else { Say "   $($i.dll) already removed by Windows with the driver package" } } }
                    'cert' { Remove-Item $i.id -Force; Say "   removed: $($i.text)" }
                }
                # recorded only when it really went ("NOT removed" items used to be recorded too)
                $done = switch($i.kind){
                    'package' { -not @(Driver-Packages | Where-Object { $_.pub -ieq $i.id }) }
                    'service' { -not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\openport') }
                    'j2534'   { -not $RegBase.OpenSubKey($i.id) }
                    'cert'    { -not (Test-Path $i.id) }
                    default   { $false } }
                if($done){ $st.tactrixRemoved += $i.text }
            } catch { Say "   NOT removed: $($i.text) - $($_.Exception.Message)" }
        }
    }
}

Step '5. EcuFlash bridge'
$ef = Find-EcuFlash
if($SkipBridge){ Say '   skipped (-SkipBridge)' }
elseif(-not $ef -or -not (Test-Path -LiteralPath (Join-Path $ef 'ecuflash.exe'))){ Say '   EcuFlash not found - skipped (run again with -EcuFlashDir <folder> after installing it)' }
else {
    $dst = Join-Path $ef 'glu32.dll'
    if((Test-Path -LiteralPath $dst) -and -not (Is-Bridge $dst)){ Say "   $dst exists and is NOT the TactriFree bridge - not touching it (bridge skipped)" }
    else {
        Do-It "copy glu32.dll (bridge) -> $ef" { Copy-Item -LiteralPath (Join-Path $Here 'bridge\glu32.dll') $dst -Force }
        $st.bridgeDir = $ef
        if(-not (Test-Path -LiteralPath (Join-Path $ef 'tactrifree-bridge.ini'))){
            Do-It "copy tactrifree-bridge.ini -> $ef" { Copy-Item -LiteralPath (Join-Path $Here 'bridge\tactrifree-bridge.ini') $ef }
            $st.bridgeIniInstalled = $true }
        else { Say '   existing tactrifree-bridge.ini kept (your settings)' }
        $icons = @(EcuFlash-Icons $ef)
        if($icons.Count){
            foreach($i in $icons){ Say "   WARNING: $i" }
            Say '   That copy has no TactriFree bridge beside it, so it does not see the cable (its vehicle list may be empty too).'
            $script:notDone += "an EcuFlash icon opens a copy of EcuFlash without the TactriFree bridge (see step 5): delete that icon, open $ef, right-click ecuflash.exe > Send to > Desktop (create shortcut)" } } }

Step '6. EvoScan'
$evo = @(Find-EvoScan)
if(-not $evo){ Say '   EvoScan not found - nothing to do' }
foreach($d in $evo){
    $dll = Join-Path $d 'op20pt32.dll'; $bak = Join-Path $d 'op20pt32.dll.tactrix'; $script:evoMoved = ''
    Say "   EvoScan found: $d"
    try {
    if((Test-Path -LiteralPath $dll) -and -not (Is-OurDriver $dll)){
        if(-not (Test-Path -LiteralPath $bak)){
            Do-It "rename its op20pt32.dll (the original Tactrix driver) -> op20pt32.dll.tactrix" { Move-Item -LiteralPath $dll $bak; $script:evoMoved = $bak } }
        else { $b2 = $bak + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')   # an earlier backup exists: keep both
            Do-It "rename its op20pt32.dll (a Tactrix driver) -> $(Split-Path $b2 -Leaf) (the earlier op20pt32.dll.tactrix is kept)" { Move-Item -LiteralPath $dll $b2; $script:evoMoved = $b2 } } }
    elseif(Is-OurDriver $dll){ Say '   its op20pt32.dll is already TactriFree - replaced with this version' }
    Do-It "copy tactrifree32.dll -> $dll (EvoScan loads its driver by this file name)" { Copy-Item -LiteralPath (Join-Path $Here 'x86\tactrifree32.dll') $dll -Force }
    if(-not ($st.evoscanDirs | Where-Object { $_ -ieq $d })){ $st.evoscanDirs = @($st.evoscanDirs) + $d } 
    } catch {
        Say "   NOT done: $($_.Exception.Message)"
        if($script:evoMoved -and -not (Test-Path -LiteralPath $dll)){ Move-Item -LiteralPath $script:evoMoved $dll; Say "   put its own op20pt32.dll back" }
        $script:notDone += "EvoScan ($d) does not use TactriFree yet: close every program that may be using its op20pt32.dll, then run setup again" } }

Step '7. Settings > Apps entry'
$setupCopy = Join-Path $Dir64 'setup\TactriFree-Setup.ps1'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
Do-It "register 'TactriFree' for uninstall" {
    Reg-Set $UninstKey ([ordered]@{ DisplayName='TactriFree'; DisplayVersion=$Version; Publisher='TactriFree (open source)';
        InstallLocation=$Dir64; NoModify=1; NoRepair=1;
        UninstallString="`"$psExe`" -NoProfile -ExecutionPolicy Bypass -File `"$setupCopy`" -Uninstall" }) }

Save-State
Say ''
if($Plan){ Say 'Plan complete - nothing was changed. Run without -Plan (as Administrator) to install.'; exit 0 }
Say 'TactriFree installed.'
Say ' - FastECU / RomRaider / other J2534 programs: choose "TactriFree J2534 for OpenPort 2.0".'
Say ' - EcuFlash: start it as usual.'
if($evo){ Say ' - EvoScan: choose the OpenPort 2.0 cable (its op20pt32.dll is now TactriFree).' }
Say " - Logs (driver, EcuFlash bridge, setup): $LogDir (a program that cannot write there logs to %TEMP%)"
foreach($m in $script:notDone){ Say ''; Say "ATTENTION: $m." }
Save-Log
if(-not $NoPause -and -not $Sandbox -and -not $Plan){ Read-Host 'Press Enter to close' | Out-Null }
