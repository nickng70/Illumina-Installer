<#
    Illumina AVA PC Installer - Windows 10/11 (v1.0)
    - Friendly administrator check; nothing changes before it passes
    - Provisions media engines from the internet: LibreOffice (slides),
      FFmpeg (broadcast), and Chrome itself if missing (winget)
    - Quick survey (Right Display / Drive sync / primary + secondary display
      language); ENTER takes the suggestion. Streaming/CG, smart-plug
      automation and Novastar brightness are NOT asked here - they are
      usually not set up yet on install day, and the factory defaults
      already cover them. Rotating "Did you know?" tips during the
      downloads point the user at Menu->Settings for those
    - Stamps the machine-store Kestrel HTTPS block into the per-machine
      overrides layer (AppData/AppSettingsOverrides.json) - the factory
      appsettings.json is never touched
    - Updates preserve machine state: AppData (settings + secrets),
      MediaContent, SlideContent, Recordings and operator-managed lists.
      Caption customizations migrate to AppData overrides; factory captions
      and the Bible/hymn corpus refresh from the new build
    - Creates + trusts a private 100-year machine certificate and asserts
      the private-key ACL via the key FILE's ACL (works on Windows
      PowerShell 5.1, prevents ERR_CONNECTION_CLOSED)
    - Binding contract per AGENTS.md: HTTPS localhost-only + HTTP on all
      interfaces for congregation phones; one PROGRAM firewall rule for
      Illumina.exe covers every port the app binds. The congregation QR
      address is AUTO-DETECTED by the app at runtime (RJ45 Ethernet first,
      then Wi-Fi) - no IP is stamped here anymore, so a DHCP reassignment
      never breaks the QR code; Settings can pin it
    - Clean [1]/[2] AVA PC account menu; surgical process handling
    - Content folders permission-locked and hidden quietly
    - Redacted stage/warning/error logs under ProgramData (never a raw transcript)
    - Simplified, bulletproof desktop shortcuts (Native Chrome portal +
      Backend manager with friendly UI prompts)
    - Human-facing labels use "Display" and "Sabbath"; internal config keys
      keep their legacy names for backwards compatibility
#>
# The LocalAccounts module is 64-bit on supported Windows 10/11 systems. A
# 32-bit elevated shell keeps its elevation when it hands off through Sysnative.
if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    $powerShell64 = Join-Path $env:SystemRoot "Sysnative\WindowsPowerShell\v1.0\powershell.exe"
    if ((Test-Path $powerShell64) -and $PSCommandPath) {
        Write-Host "Illumina setup is switching to 64-bit Windows PowerShell..." -ForegroundColor Cyan
        & $powerShell64 -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @args
        exit $LASTEXITCODE
    }
}
$ErrorActionPreference = "Stop"

# ----------------------------- CONFIG ---------------------------------------
$GitHubOwner = "nickng70"
$GitHubRepo  = "Illumina-Releases"
$AssetName   = "illumina-win-x64.zip"
$InstallDir  = "C:\Program Files\Illumina"
$MachineDir  = "C:\ProgramData\Illumina"   # update-surviving machine store
$PortalUrl   = "https://localhost"
$TokenFile   = "$MachineDir\github-token"
$SofficePath = "C:\Program Files\LibreOffice\program\soffice.exe"
$FfmpegPath  = "C:\ffmpeg\ffmpeg.exe"
$CftVersion  = "157.0.8103.38"
$CftUrl      = "https://storage.googleapis.com/chrome-for-testing-public/$CftVersion/win64/chrome-win64.zip"
$CftSha256   = "ae0deef27d449e1d7529df7705d609bab102de48464da13567ed3dd2ee1a0586"
$BroadcastChromePath = "$InstallDir\browser\chrome.exe"
$UpdateTaskName = "Illumina Software Update"
$BackendTaskName = "Illumina Backend"
$PortalTaskName = "Illumina Portal"
$UpdateBootstrapUrl = "https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/update-windows-bootstrap.ps1"
$AccountPictureUrl = "https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/assets/ava-account.png"
# ----------------------------------------------------------------------------

$PreserveItems = @("AppData", "MediaContent", "SlideContent", "Recordings")
$StageDir = ""
$RollbackDir = ""
$OldAtRollback = $false
$NewAtInstall = $false
$PreviousSessionStopped = $false
$HadPreviousInstallation = $false
$SetupCompleted = $false
$PreviousVersion = ""
$VersionStamped = $false
$MovedItems = New-Object System.Collections.Generic.List[string]

# Structured file logging deliberately avoids Start-Transcript: setup asks for
# GitHub tokens and Windows passwords, and a raw console transcript could retain
# those answers. Only explicit stage/warning/error messages reach this file.
$script:InstallLog = Join-Path $MachineDir ("logs\install-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
$script:InstallLogInitialized = $false
function Write-InstallLog([string]$Level, [string]$Message) {
    try {
        New-Item -ItemType Directory -Path (Split-Path $script:InstallLog) -Force | Out-Null
        if (-not $script:InstallLogInitialized) {
            Get-ChildItem (Split-Path $script:InstallLog) -Filter "install-*.log" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -Skip 10 |
                Remove-Item -Force -ErrorAction SilentlyContinue
            $script:InstallLogInitialized = $true
        }
        Add-Content -Path $script:InstallLog -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') [$Level] $Message" -Encoding UTF8
    } catch { }
}
function Log($m) {
    Write-InstallLog "INFO" $m
    Write-Host "`n==> $m" -ForegroundColor Green
}
function Install-Warning($m) {
    Write-InstallLog "WARNING" $m
    Write-Warning $m
}
function Move-MachineState([string]$SourceRoot, [string]$DestinationRoot, [bool]$Track) {
    foreach ($item in $PreserveItems) {
        $source = Join-Path $SourceRoot $item
        if (-not (Test-Path $source)) { continue }
        $destination = Join-Path $DestinationRoot $item
        if (Test-Path $destination) { Remove-Item $destination -Recurse -Force }
        Move-Item $source $destination -Force
        if ($Track) { $MovedItems.Add($item) }
    }
}
function Restore-MovedState([string]$SourceRoot, [string]$DestinationRoot) {
    foreach ($item in $MovedItems) {
        $source = Join-Path $SourceRoot $item
        if (-not (Test-Path $source)) { continue }
        $destination = Join-Path $DestinationRoot $item
        if (Test-Path $destination) { Remove-Item $destination -Recurse -Force }
        Move-Item $source $destination -Force
    }
}
function Restart-PreviousInstallation {
    $task = Get-ScheduledTask -TaskName $BackendTaskName -ErrorAction SilentlyContinue
    if (-not $task) { return $false }
    Start-ScheduledTask -TaskName $BackendTaskName -ErrorAction Stop
    $deadline = (Get-Date).AddSeconds(40)
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-WebRequest -Uri $PortalUrl -UseBasicParsing -TimeoutSec 2
            if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 400) { return $true }
        } catch { }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Invoke-InstallRecovery($Failure) {
    Write-InstallLog "ERROR" "$($Failure.Exception.GetType().FullName): $($Failure.Exception.Message)"
    if ($Failure.ScriptStackTrace) { Write-InstallLog "ERROR" $Failure.ScriptStackTrace }
    $recoveryMessage = "Illumina setup could not finish. "
    try {
        if ($OldAtRollback) {
            Get-Process -Name Illumina -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            $stateSource = if ($NewAtInstall) { $InstallDir } else { $StageDir }
            Restore-MovedState $stateSource $RollbackDir
            if ($NewAtInstall) {
                $failedDir = Join-Path (Split-Path $InstallDir -Parent) ("Illumina.failed-" + [Guid]::NewGuid().ToString("N"))
                Move-Item $InstallDir $failedDir -Force
                $NewAtInstall = $false
                Write-InstallLog "ERROR" "Failed new installation retained at $failedDir"
            }
            Move-Item $RollbackDir $InstallDir -Force
            $OldAtRollback = $false
        } elseif (-not $NewAtInstall -and $StageDir -and $HadPreviousInstallation) {
            Restore-MovedState $StageDir $InstallDir
        }
        if ($VersionStamped) {
            $versionPath = Join-Path $MachineDir "current-version"
            if ($PreviousVersion) { Set-Content $versionPath $PreviousVersion -Encoding UTF8 }
            else { Remove-Item $versionPath -Force -ErrorAction SilentlyContinue }
            $VersionStamped = $false
        }
        if ($HadPreviousInstallation) {
            $restarted = if ($PreviousSessionStopped) { Restart-PreviousInstallation } else { $true }
            $recoveryMessage += if ($restarted) {
                "Your previous installation was restored and restarted successfully. You can continue using Illumina and retry setup later."
            } else {
                "Your previous installation and church content were restored. Open 'Illumina Portal' to resume; if it does not respond, use 'Restart Illumina (only if frozen)'."
            }
        } else {
            $recoveryMessage += "No previous installation was replaced. Review the installer log and retry setup."
        }
    } catch {
        Write-InstallLog "ERROR" "AUTOMATIC RECOVERY FAILED: $($_.Exception.Message)"
        $recoveryMessage = "Illumina setup could not finish, and automatic recovery needs attention. Contact your Illumina support person before replacing or deleting any files."
    }
    Write-Host "`n$recoveryMessage" -ForegroundColor Yellow
    Write-Host "Installer log: $script:InstallLog" -ForegroundColor Cyan
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            "$recoveryMessage`n`nInstaller log:`n$script:InstallLog",
            "Illumina setup recovery",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    } catch { }
}
trap {
    if ($SetupCompleted) {
        Write-InstallLog "ERROR" "Post-install step failed: $($_.Exception.Message)"
        exit 1
    }
    Invoke-InstallRecovery $_
    exit 1
}

# Rotating "Did you know?" tips, shown before each long download/install so
# the wait doubles as a tour of what Menu->Settings can do later.
$script:TipIndex = 0
$Tips = @(
    @("Members can follow the service on their phones - the Congregation QR",
      "overlay appears on the wall displays at your cue. Nothing to set up:",
      "it always uses this PC's live network address."),
    @("Ready to stream or record? Settings -> Displays wakes up the CG",
      "overlay and the Broadcast Encoder whenever you are - no reinstall."),
    @("Settings -> Device Setup can power LED walls on and off on a schedule",
      "with Tapo smart plugs (via Home Assistant) - the rack switches itself",
      "off after the service."),
    @("Have a Novastar video controller? Settings -> Device Setup adds",
      "day/evening brightness schedules and cabinet health monitoring -",
      "no more climbing into the rack."),
    @("Illumina speaks five languages - English, Chinese (Simplified and",
      "Traditional), Indonesian and Malay - each with its own hymn corpus",
      "and display fonts. See Settings -> Appearance."),
    @("Hymns can display top-and-bottom or side-by-side, per screen, and the",
      "Edit Hymns page proofreads every layout while you type."),
    @("A pulpit tablet becomes the speaker's console at /tablet - slide",
      "advance, laser pointer and ink annotations included."),
    @("PTZ cameras can be driven from the portal with named presets tied to",
      "broadcast scenes - one tap frames the shot."),
    @("Menu -> Check for Updates brings new features and fresh hymn/Bible",
      "content to this PC with one tap - library updates need no restart."),
    @("Capture devices (cameras, switchers) can join any broadcast scene -",
      "add them in Settings whenever your hardware arrives.")
)
function Show-Tip {
    $t = $Tips[$script:TipIndex % $Tips.Count]; $script:TipIndex++
    Write-Host ""
    Write-Host "  --------------------------------------------" -ForegroundColor DarkCyan
    Write-Host "  DID YOU KNOW?" -ForegroundColor Cyan
    foreach ($line in $t) { Write-Host "  $line" -ForegroundColor Gray }
    Write-Host "  --------------------------------------------" -ForegroundColor DarkCyan
    Write-Host ""
}

function Resolve-Chrome {
    foreach ($c in @("C:\Program Files\Google\Chrome\Application\chrome.exe",
                     "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
                     "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")) { if (Test-Path $c) { return $c } }
    $ap = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe" -ErrorAction SilentlyContinue
    if ($ap -and $ap.'(default)' -and (Test-Path $ap.'(default)')) { return $ap.'(default)' }
    return $null
}

# ---------------- [0/9] Administrator check ---------------------------------
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host ""
    Write-Host "  Illumina setup needs administrator rights for this one run - it installs" -ForegroundColor Yellow
    Write-Host "  program files and opens a network port, which Windows only allows an" -ForegroundColor Yellow
    Write-Host "  elevated session to do." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Please close this window, open PowerShell again with" -ForegroundColor Yellow
    Write-Host "  right-click > 'Run as administrator', and paste the same command." -ForegroundColor Yellow
    Write-Host "  Nothing on this PC has been changed yet." -ForegroundColor Yellow
    exit 1
}

$requiredCommands = @(
    "Get-CimInstance", "Get-LocalUser", "New-LocalUser", "Set-LocalUser",
    "Get-LocalGroupMember", "Remove-LocalGroupMember", "Get-ScheduledTask", "Start-ScheduledTask",
    "New-ScheduledTaskAction", "New-ScheduledTaskPrincipal", "New-ScheduledTaskSettingsSet",
    "New-ScheduledTaskTrigger", "New-ScheduledTask", "Register-ScheduledTask", "Unregister-ScheduledTask"
)
# ScheduledTasks is a module of PowerShell functions, not cmdlets. Restricting
# Get-Command by type falsely rejects a healthy 64-bit Windows installation.
$missingCommands = @($requiredCommands | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missingCommands.Count -gt 0) {
    $missingText = $missingCommands -join ", "
    $architectureHint = if ([Environment]::Is64BitOperatingSystem) {
        "Your PowerShell session is already 64-bit. Repair or enable the Windows PowerShell modules containing these commands, then run setup again."
    } else {
        "Illumina requires a supported 64-bit Windows 10/11 installation."
    }
    $capabilityMessage = "Illumina setup could not find these required Windows commands: $missingText. $architectureHint Your existing Illumina installation has not been stopped or changed."
    Write-InstallLog "ERROR" "Missing required PowerShell commands: $missingText"
    Write-Host "`n$capabilityMessage" -ForegroundColor Yellow
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($capabilityMessage, "Illumina setup requirement missing", "OK", "Warning") | Out-Null
    } catch { }
    exit 1
}

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "   Illumina AVA PC Installer - Windows (v1.0)     " -ForegroundColor Cyan
Write-Host "   Guided setup for a safe, self-starting AVA PC  " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Welcome! In the next few minutes this PC will become your" -ForegroundColor White
Write-Host "  church's presentation hub - displays, hymns, streaming and all." -ForegroundColor White
Write-Host "  Here is what we will do together:" -ForegroundColor White
Write-Host "   1. Fetch the latest Illumina release and its media engines," -ForegroundColor White
Write-Host "   2. Set up secure local HTTPS with a private certificate, and" -ForegroundColor White
Write-Host "   3. Match the software to your church with a few quick questions." -ForegroundColor White
Write-Host "  Sit back - most of it is automatic, everything can be adjusted" -ForegroundColor White
Write-Host "  later in Menu->Settings, and we will share a few tips while" -ForegroundColor White
Write-Host "  the downloads run." -ForegroundColor White

# ---------------- [1/9] GitHub token ----------------------------------------
Log "[1/9] Accessing GitHub Illumina repository..."
New-Item -ItemType Directory -Path $MachineDir -Force | Out-Null
if ($env:GITHUB_TOKEN) { $Token = $env:GITHUB_TOKEN; Log "Using the token from this session's environment." }
elseif (Test-Path $TokenFile) { $Token = (Get-Content $TokenFile -Raw).Trim(); Log "Reusing the token stored on this machine." }
else {
    Write-Host "  Illumina's release packages live in a private repository, so we need"
    Write-Host "  a read-only GitHub token once; it is then stored securely on this PC."
    $Token = Read-Host "  Paste your GitHub read-only token"
    if (-not $Token) { throw "A token is required to download Illumina. Please re-run with a token." }
    Set-Content -Path $TokenFile -Value $Token
    icacls $TokenFile /inheritance:r /grant:r "SYSTEM:F" "Administrators:F" | Out-Null
    Log "Token stored securely (administrators only)."
}
$Api = @{ Authorization = "Bearer $Token"; Accept = "application/vnd.github+json" }

# ---------------- [2/9] Latest release asset --------------------------------
Log "[2/9] Downloading the latest Illumina release..."
Show-Tip
try { $Release = Invoke-RestMethod -Uri "https://api.github.com/repos/$GitHubOwner/$GitHubRepo/releases/latest" -Headers $Api }
catch { throw "Could not reach the release repository. Check the token and internet connection. $_" }
$Asset = $Release.assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1
if (-not $Asset) { throw "Asset '$AssetName' not found in release $($Release.tag_name)." }
$Zip = Join-Path $env:TEMP $AssetName
Invoke-WebRequest -Uri $Asset.url -Headers @{ Authorization = "Bearer $Token"; Accept = "application/octet-stream" } -OutFile $Zip
Log "Release $($Release.tag_name) downloaded."
$StageDir = Join-Path (Split-Path $InstallDir -Parent) ("Illumina.stage-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $StageDir -Force | Out-Null
Expand-Archive -Path $Zip -DestinationPath $StageDir -Force
if (-not (Test-Path (Join-Path $StageDir "Illumina.exe"))) { throw "The downloaded release has no Illumina.exe. The current installation is unchanged." }
if (-not (Test-Path (Join-Path $StageDir "wwwroot"))) { throw "The downloaded release has no wwwroot folder. The current installation is unchanged." }
Remove-Item $Zip -Force
Log "Release extracted and validated; the current installation will remain running until the file swap."

# ---------------- [3/9] Media engines & browser -----------------------------
Log "[3/9] Provisioning media engines and the display browser..."
Write-Host "  Illumina relies on three companions: LibreOffice (converts slide"
Write-Host "  decks), FFmpeg (remuxes the broadcast feed), and Chrome (renders every"
Write-Host "  display). Anything missing will be installed now."

if (Test-Path $SofficePath) { Log "LibreOffice already present." }
else {
    Log "Installing LibreOffice..."
    Show-Tip
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id TheDocumentFoundation.LibreOffice -e --accept-source-agreements --accept-package-agreements --silent | Out-Null
        if (Test-Path $SofficePath) { Log "LibreOffice installed." } else { Install-Warning "  LibreOffice install could not be verified - install it manually if slides must convert." }
    } else { Install-Warning "  winget not available on this PC - please install LibreOffice manually after setup." }
}

if (Test-Path $FfmpegPath) { Log "FFmpeg already present." }
else {
    Log "Installing FFmpeg..."
    Show-Tip
    $ffmpegZip = "$env:TEMP\ffmpeg-release.zip"; $ffmpegOut = "$env:TEMP\ffmpeg-extract"
    try {
        New-Item -ItemType Directory -Path "C:\ffmpeg" -Force | Out-Null
        Invoke-WebRequest -Uri "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip" -OutFile $ffmpegZip -UseBasicParsing
        Unblock-File -Path $ffmpegZip
        Expand-Archive -Path $ffmpegZip -DestinationPath $ffmpegOut -Force
        $found = Get-ChildItem $ffmpegOut -Recurse -Filter "ffmpeg.exe" | Select-Object -First 1
        if ($found) { Move-Item $found.FullName $FfmpegPath -Force; Log "FFmpeg installed to C:\ffmpeg." }
    } catch { Install-Warning "  FFmpeg download failed - place ffmpeg.exe in C:\ffmpeg manually if broadcasting is needed." }
    finally { Remove-Item $ffmpegZip, $ffmpegOut -Recurse -Force -ErrorAction SilentlyContinue }
}

$ChromeExe = Resolve-Chrome
if (-not $ChromeExe) {
    Log "Chrome not found - installing it..."
    Show-Tip
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id Google.Chrome -e --accept-source-agreements --accept-package-agreements --silent | Out-Null
        $ChromeExe = Resolve-Chrome
    }
}
if ($ChromeExe) { Log "Chrome ready at $ChromeExe" } else { Install-Warning "  Chrome could not be installed - the portal will fall back to the default browser." }

# ---------------- [4/9] Confirm recovery safeguards -------------------------
$HadPreviousInstallation = Test-Path (Join-Path $InstallDir "Illumina.exe")
Log "[4/9] Recovery safeguards ready - the existing Illumina session remains available."

# ---------------- [5/9] AVA PC account & sign-in ----------------------------
Log "[5/9] Choosing the AVA PC account and sign-in behavior..."
Write-Host ""

$interactiveUser = $env:USERNAME
try {
    $csUser = (Get-CimInstance Win32_ComputerSystem).UserName
    if ($csUser) { $interactiveUser = ($csUser -split '\\')[-1] }
} catch { }
$adminNames = @(Get-LocalGroupMember -Group "S-1-5-32-544" -ErrorAction SilentlyContinue | ForEach-Object { ($_.Name -split '\\')[-1] })
$currentUserIsAdmin = ($adminNames -contains $interactiveUser)

$runtimeUserFile = "$MachineDir\runtime-user"
$previousRuntimeUser = ""
if (Test-Path $runtimeUserFile) {
    $previousRuntimeUser = (Get-Content $runtimeUserFile -Raw).Trim()
} elseif (Test-Path "C:\Users\avauser\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\Illumina Backend AutoStart.lnk") {
    $previousRuntimeUser = "avauser"
} elseif (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\Illumina Backend AutoStart.lnk") {
    $previousRuntimeUser = $interactiveUser
}

# Fresh defaults depend on actual application/display state, not installer
# markers. Older uninstallers removed AppData but left runtime-user and
# current-version behind; those markers contain no display choices to preserve.
# An installed app or real overrides still protects repairs and account changes.
$isFreshInstall = -not ((Test-Path "$InstallDir\Illumina.exe") -or
    (Test-Path "$InstallDir\AppData\AppSettingsOverrides.json"))

$updateExistingSetup = $false
if ((Test-Path "$InstallDir\Illumina.exe") -and $previousRuntimeUser) {
    Write-Host "  An existing Illumina installation was detected (runtime account: $previousRuntimeUser)." -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  [1] Update / repair this installation (keep its account and sign-in behavior)"
    Write-Host "  [2] Change the installation type"
    $repairMode = Read-Host "`n  Select setup action (press ENTER for 1)"
    $updateExistingSetup = ($repairMode -ne '2')
}

if ($updateExistingSetup) {
    $useAvaUser = ($previousRuntimeUser -eq 'avauser')
    Log "Updating the existing installation; runtime account '$previousRuntimeUser' and sign-in behavior are preserved."
} else {
    Write-Host "  How will this computer be used?"
    Write-Host ""
    Write-Host "  [1] Church AVA PC - dedicated account (Recommended for permanent installations)"
    Write-Host "      Creates the standard Windows account 'avauser' (shown as 'AVA PC'),"
    Write-Host "      signs it in automatically, and opens Illumina Portal at sign-in."
    Write-Host "      A separate account keeps AV operation away from administrator/personal"
    Write-Host "      files and browser sessions, reduces accidental system changes, and"
    Write-Host "      ensures automatic sign-in exposes only the standard AV workspace."
    Write-Host ""
    Write-Host "  [2] Try or test Illumina - use $interactiveUser"
    Write-Host "      Uses your current Windows account. No new account is created, and"
    Write-Host "      automatic sign-in stays off unless you explicitly enable it."
    Write-Host ""
    Write-Host "  This choice concerns the Windows sign-in account. Illumina itself has no login."

    if (-not $currentUserIsAdmin) {
        Write-Host ""
        Write-Host "  (Your current account is already a Standard user, which is suitable for Option 2.)" -ForegroundColor Cyan
    }
    do {
        $mode = Read-Host "`n  Type 1 or 2, then press ENTER"
    } while ($mode -notmatch '^[12]$')
    $useAvaUser = ($mode -eq '1')
}

$Winlogon = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
$wl       = Get-ItemProperty $Winlogon -ErrorAction SilentlyContinue
$autoOnNow   = ($wl.AutoAdminLogon -eq "1")
$autoUserNow = $wl.DefaultUserName

function Test-AvaPasswordComplexity([string]$Password) {
    if ($Password.Length -lt 6) { return $false }
    $categories = 0
    if ($Password -match '[a-z]') { $categories++ }
    if ($Password -match '[A-Z]') { $categories++ }
    if ($Password -match '[0-9]') { $categories++ }
    if ($Password -match '[^A-Za-z0-9]') { $categories++ }
    if ($categories -lt 3) { return $false }
    foreach ($reserved in @('avauser', 'ava')) {
        if ($Password.IndexOf($reserved, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $false }
    }
    return $true
}
function Read-NewPassword([string]$what, [switch]$RequireComplexity) {
    while ($true) {
        $p1 = Read-Host $what
        if (-not $p1) {
            if ($RequireComplexity) {
                Write-Host "  A password is required for the dedicated AVA PC account." -ForegroundColor Yellow
                continue
            }
            return $null
        }
        if ($RequireComplexity -and -not (Test-AvaPasswordComplexity $p1)) {
            Write-Host "  Windows would reject that password. Use at least 6 characters and any 3 of:" -ForegroundColor Yellow
            Write-Host "  uppercase letters, lowercase letters, numbers, and symbols; do not include 'avauser' or 'ava'."
            continue
        }
        $p2 = Read-Host "  Type it once more to confirm"
        if ($p1 -ne $p2) {
            Write-Host "  The passwords did not match. Please try again." -ForegroundColor Yellow
            continue
        }
        return $p1
    }
}
function Set-AutoLogin([string]$user, [string]$pass) {
    Set-ItemProperty $Winlogon "AutoAdminLogon"    "1"               -Type String
    Set-ItemProperty $Winlogon "DefaultUserName"   $user             -Type String
    Set-ItemProperty $Winlogon "DefaultPassword"   $pass             -Type String
    Set-ItemProperty $Winlogon "DefaultDomainName" $env:COMPUTERNAME -Type String
}
function Clear-AutoLogin {
    Set-ItemProperty $Winlogon "AutoAdminLogon"  "0" -Type String
    Set-ItemProperty $Winlogon "DefaultPassword" ""  -Type String
}
function Set-AvaAccountPicture([string]$Sid, [string]$SourcePath) {
    Add-Type -AssemblyName System.Drawing
    $source = [System.Drawing.Image]::FromFile($SourcePath)
    try {
        $pictureDir = Join-Path $env:PUBLIC "AccountPictures\$Sid"
        New-Item -ItemType Directory -Path $pictureDir -Force | Out-Null
        $pictureSetId = [Guid]::NewGuid().ToString("N")
        $pictures = @{}
        foreach ($size in @(32, 40, 48, 64, 96, 192, 208, 240, 448)) {
            $bitmap = [System.Drawing.Bitmap]::new($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            try {
                $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
                try {
                    $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
                    $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
                    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
                    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                    $graphics.Clear([System.Drawing.Color]::Transparent)
                    $graphics.DrawImage($source, [System.Drawing.Rectangle]::new(0, 0, $size, $size),
                        0, 0, $source.Width, $source.Height, [System.Drawing.GraphicsUnit]::Pixel)
                } finally {
                    $graphics.Dispose()
                }
                $path = Join-Path $pictureDir "$pictureSetId-Image$size.png"
                $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
                $pictures["Image$size"] = $path
            } finally {
                $bitmap.Dispose()
            }
        }

        # LocalAccounts has no picture cmdlet; this is the per-SID store that
        # Windows itself populates when an account picture is chosen in Settings.
        $pictureKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users\$Sid"
        New-Item -Path $pictureKey -Force | Out-Null
        foreach ($entry in $pictures.GetEnumerator()) {
            New-ItemProperty -Path $pictureKey -Name $entry.Key -Value $entry.Value -PropertyType String -Force | Out-Null
        }
    } finally {
        $source.Dispose()
    }
}

$autoLoginOn = $false
if ($useAvaUser) {
    $HumanUser = "avauser"
    $existing  = Get-LocalUser -Name $HumanUser -ErrorAction SilentlyContinue
    $reusable = $autoOnNow -and ($autoUserNow -eq $HumanUser) -and $wl.DefaultPassword
    if ($reusable) {
        $PlainPass = $wl.DefaultPassword
        Log "Reusing avauser's existing password (re-install detected)."
    } else {
        $PlainPass = Read-NewPassword "  Set the password for the AVA PC account ('avauser') - used for maintenance logins (typed twice to avoid typos)" -RequireComplexity
        if (-not $PlainPass) { throw "A new AVA PC account needs a password. Please re-run and provide one." }
    }
    $Sec = ConvertTo-SecureString $PlainPass -AsPlainText -Force
    try {
        if (-not $existing) {
            New-LocalUser -Name $HumanUser -FullName "AVA PC" -Password $Sec -PasswordNeverExpires | Out-Null
            Log "Created dedicated account 'avauser' (its sign-in tile reads 'AVA PC')."
        } else {
            Set-LocalUser -Name $HumanUser -Password $Sec -PasswordNeverExpires $true
            Log "Refreshed the existing AVA PC account 'avauser'."
        }
    } catch {
        throw "Windows could not create or update the 'avauser' account with that password. Check this PC's local password policy and try a stronger password. Details: $($_.Exception.Message)"
    }
    $isAdminGrp = Get-LocalGroupMember -Group "S-1-5-32-544" -Member $HumanUser -ErrorAction SilentlyContinue
    if ($isAdminGrp) {
        Remove-LocalGroupMember -Group "S-1-5-32-544" -Member $HumanUser
        Log "Confirmed 'avauser' is a standard user (the AVA PC account must not be an admin)."
    } else { Log "Confirmed 'avauser' is a standard user." }
    Set-AutoLogin $HumanUser $PlainPass
    $autoLoginOn = $true
    Log "Auto sign-in configured for avauser - it activates at the next restart."
}
else {
    if ($updateExistingSetup) {
        $HumanUser = $previousRuntimeUser
        $autoLoginOn = ($autoOnNow -and ($autoUserNow -eq $HumanUser))
        if (-not $autoLoginOn) { Clear-AutoLogin }
        Log "Existing sign-in behavior for $HumanUser is unchanged."
    } else {
        $HumanUser = $interactiveUser
        if ($currentUserIsAdmin) {
            Write-Host ""
            Write-Host "  NOTICE: continuing with an ADMINISTRATOR account ('$HumanUser')." -ForegroundColor Yellow
            Write-Host "  Anyone using this PC can delete or modify Illumina, change firewall rules,"
            Write-Host "  and install software without a password prompt. Supported for testing and"
            Write-Host "  special cases; not recommended for a church deployment."
        }
        Write-Host ""
        Write-Host "  Auto sign-in lets the PC boot straight into Illumina without having to login."
        Write-Host "  Choose No if this is your own laptop or to disable Auto sign-in."
        if ($autoOnNow) { Write-Host "  (Auto sign-in is currently enabled for '$autoUserNow'.)" }
        $want = Read-Host "  Enable auto sign-in for $HumanUser on this PC? [y/N] (ENTER = No)"
        if ($want -match '^[yY]') {
            $PlainPass = Read-NewPassword "  Windows password for $HumanUser, stored for auto sign-in (must be exact)"
            Set-AutoLogin $HumanUser $PlainPass
            $autoLoginOn = $true
            Log "Auto sign-in enabled for $HumanUser - it activates at the next restart."
        } else {
            Clear-AutoLogin
            Log "Auto sign-in left OFF (and any previous configuration cleared) - the PC keeps its normal logon screen."
        }
    }
}
Set-Content $runtimeUserFile $HumanUser

# The app runs as $HumanUser and reads the GitHub token for in-app update
# checks - grant that account read access (the token was locked to
# SYSTEM/Administrators when it was stored, before the account was chosen).
if (Test-Path $TokenFile) {
    icacls $TokenFile /grant "${HumanUser}:R" | Out-Null
    Log "Granted read access to the GitHub token for $HumanUser (in-app update checks)."
}

# Moving a downloaded executable out of an administrator's temp directory can
# retain an ACL that excludes the AVA runtime account. Grant only the required
# read/execute right on this one file, including on repairs where FFmpeg was
# already present. The generated backend script repeats this launch check as
# the real limited runtime account on every start.
if (Test-Path $FfmpegPath) {
    Unblock-File -Path $FfmpegPath
    icacls $FfmpegPath /grant "${HumanUser}:(RX)" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Install-Warning "  Could not grant $HumanUser permission to execute FFmpeg. Recording and device detection may be unavailable."
    } else {
        try {
            $ffmpegOutput = & $FfmpegPath -version 2>&1
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg -version returned exit code $LASTEXITCODE." }
            $ffmpegVersion = $ffmpegOutput | Select-Object -First 1
            Log "FFmpeg is unblocked, executable by $HumanUser, and passed its launch check."
        } catch {
            Install-Warning "  The initial FFmpeg setup check did not complete: $($_.Exception.Message) Illumina setup will continue, and the runtime account will retry automatically at startup. If that check also fails, review C:\ffmpeg\ffmpeg.exe in Windows Security or other security software."
        }
    }
}

# ---------------- [6/9] App files + content folders -------------------------
Log "[6/9] Installing Illumina and preparing its content folders..."
Show-Tip

# Merges a preserved localization file into the newly-installed copy (see the
# restore step below for the why). Church customizations win per key; strings
# newly added by a release survive.
function Merge-PreservedJson([string]$ShippedPath, [string]$PreservedPath) {
    if (-not (Test-Path $PreservedPath)) { return }
    if (-not (Test-Path $ShippedPath)) {
        New-Item -ItemType Directory -Path (Split-Path $ShippedPath) -Force | Out-Null
        Copy-Item $PreservedPath $ShippedPath -Force
        return
    }
    $shipped   = Get-Content $ShippedPath   -Raw -Encoding UTF8
    $preserved = Get-Content $PreservedPath -Raw -Encoding UTF8
    try {
        # Decide object-vs-array from the raw TEXT, never from ConvertFrom-
        # Json's return type: PS 5.1 unrolls JSON arrays into the pipeline
        # (a 1-element array becomes a scalar), which silently corrupts the
        # merged file.
        if ($shipped.TrimStart().StartsWith('{') -and $preserved.TrimStart().StartsWith('{')) {
            $shippedObj   = $shipped   | ConvertFrom-Json
            $preservedObj = $preserved | ConvertFrom-Json
            foreach ($prop in $preservedObj.PSObject.Properties) {
                $shippedObj | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value -Force
            }
            ($shippedObj | ConvertTo-Json -Depth 20) | Set-Content $ShippedPath -Encoding UTF8
        } else {
            Copy-Item $PreservedPath $ShippedPath -Force
        }
    } catch {
        Copy-Item $PreservedPath $ShippedPath -Force
    }
}

# Converts a legacy fixed-key catalog into delta-only machine overrides. Values
# matching the newly shipped factory caption need no override; existing AppData
# overrides (already restored) win over imported legacy values.
function ConvertTo-LocalizationOverride([string]$ShippedPath, [string]$PreservedPath, [string]$OverridePath) {
    try {
        $shippedObj = Get-Content $ShippedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $preservedObj = Get-Content $PreservedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $overrideObj = if (Test-Path $OverridePath) {
            Get-Content $OverridePath -Raw -Encoding UTF8 | ConvertFrom-Json
        } else { [PSCustomObject]@{} }
        $legacyApplicationPaths = @("Application Paths")
        foreach ($prop in $preservedObj.PSObject.Properties) {
            $factoryProp = $shippedObj.PSObject.Properties[$prop.Name]
            $matchesFactory = $null -ne $factoryProp -and [string]$factoryProp.Value -eq [string]$prop.Value
            $isKnownLegacyFactory = $prop.Name -eq "Settings.Tab.ApplicationPaths" -and $legacyApplicationPaths -contains [string]$prop.Value
            $alreadyOverridden = $null -ne $overrideObj.PSObject.Properties[$prop.Name]
            if (-not $matchesFactory -and -not $isKnownLegacyFactory -and -not $alreadyOverridden) {
                $overrideObj | Add-Member -NotePropertyName $prop.Name -NotePropertyValue $prop.Value -Force
            }
        }
        if ($overrideObj.PSObject.Properties.Count -gt 0) {
            New-Item -ItemType Directory -Path (Split-Path $OverridePath) -Force | Out-Null
            $temp = "$OverridePath.tmp"
            ($overrideObj | ConvertTo-Json -Depth 20) | Set-Content $temp -Encoding UTF8
            Move-Item $temp $OverridePath -Force
        }
    } catch {
        Log "Could not migrate legacy localization file '$PreservedPath': $_"
    }
}

# The release has already been extracted and validated. Only now pause the old
# session and move machine state into the staged build. The previous application
# remains at RollbackDir until every later setup step succeeds.
Log "Pausing Illumina for the validated file swap..."
Get-Process -Name Illumina -ErrorAction SilentlyContinue | Stop-Process -Force
Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*IlluminaKiosk*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 2
Get-ChildItem "C:\Users\*\AppData\Local\Temp\IlluminaKiosk" -Directory -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
$PreviousSessionStopped = $HadPreviousInstallation

Move-MachineState $InstallDir $StageDir $true
$legacyUrlPresets = "$InstallDir\Data\ServiceLibrary\StreamingUrlPresets.json"
$migratedUrlPresets = "$StageDir\AppData\StreamingUrlPresets.json"
if ((Test-Path $legacyUrlPresets) -and -not (Test-Path $migratedUrlPresets)) {
    New-Item -ItemType Directory -Path "$StageDir\AppData" -Force | Out-Null
    Copy-Item $legacyUrlPresets $migratedUrlPresets -Force
}
$oldLocalization = "$InstallDir\Data\Localization"
if (Test-Path $oldLocalization) {
    # Fixed-key caption catalogs become delta-only AppData overrides so future
    # factory renames reach uncustomized installations. Ordered list files keep
    # their whole-list preservation; newly shipped factory keys always survive.
    Get-ChildItem $oldLocalization -Recurse -Filter *.json | ForEach-Object {
        $rel = $_.FullName.Substring($oldLocalization.Length + 1)
        $shippedPath = Join-Path "$StageDir\Data\Localization" $rel
        if ($rel -like "OperatorUiStrings\*" -or $rel -like "DisplayStrings\*") {
            ConvertTo-LocalizationOverride $shippedPath $_.FullName (Join-Path "$StageDir\AppData\Localization" $rel)
        } else {
            Merge-PreservedJson $shippedPath $_.FullName
        }
    }
}
if (Test-Path $InstallDir) {
    $RollbackDir = Join-Path (Split-Path $InstallDir -Parent) ("Illumina.rollback-" + [Guid]::NewGuid().ToString("N"))
    Move-Item $InstallDir $RollbackDir -Force
    $OldAtRollback = $true
}
Move-Item $StageDir $InstallDir -Force
$NewAtInstall = $true
New-Item -ItemType Directory -Path "$InstallDir\Data" -Force | Out-Null
Log "Machine state preserved; new build installed and previous build retained for automatic rollback."

foreach ($w in @("SlideContent", "MediaContent", "AppData", "Recordings")) {
    $p = Join-Path $InstallDir $w
    New-Item -ItemType Directory -Path $p -Force | Out-Null
    icacls $p /grant "${HumanUser}:(OI)(CI)M" | Out-Null
}
icacls "$InstallDir\Data" /inheritance:r /grant:r "SYSTEM:(OI)(CI)F" "Administrators:(OI)(CI)F" "${HumanUser}:(OI)(CI)RX" | Out-Null
attrib +s +h "$InstallDir\Data" | Out-Null
Log "Content folders prepared with this machine's recommended permissions."
$versionPath = Join-Path $MachineDir "current-version"
if (Test-Path $versionPath) { $PreviousVersion = (Get-Content $versionPath -Raw -Encoding UTF8).Trim() }
Set-Content $versionPath $Release.tag_name -Encoding UTF8
$VersionStamped = $true

# Program + Aux use Illumina's managed Chrome for Testing runtime. The pinned
# hash prevents a corrupted download; explicit installer runs control upgrades.
$currentCftVersion = if (Test-Path "$InstallDir\browser\version.txt") { Get-Content "$InstallDir\browser\version.txt" -Raw } else { "" }
if ($currentCftVersion.Trim() -ne $CftVersion) {
    Log "Installing the managed Broadcast browser ($CftVersion)..."
    $cftStage = Join-Path $env:TEMP ("illumina-cft-" + [Guid]::NewGuid().ToString("N"))
    try {
        New-Item -ItemType Directory -Path $cftStage -Force | Out-Null
        $cftZip = Join-Path $cftStage "browser.zip"
        Invoke-WebRequest -Uri $CftUrl -OutFile $cftZip
        $actualHash = (Get-FileHash $cftZip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -ne $CftSha256) { throw "Broadcast browser SHA-256 mismatch ($actualHash)." }
        Expand-Archive -Path $cftZip -DestinationPath "$cftStage\unpacked" -Force
        if (Test-Path "$InstallDir\browser") { Remove-Item "$InstallDir\browser" -Recurse -Force }
        Move-Item "$cftStage\unpacked\chrome-win64" "$InstallDir\browser" -Force
        Set-Content "$InstallDir\browser\version.txt" $CftVersion
    } catch {
        Install-Warning "  The managed Broadcast browser could not be downloaded/verified; normal Chrome will be used instead. $_"
    } finally {
        Remove-Item $cftStage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if (Test-Path $BroadcastChromePath) { Log "Broadcast browser ready at $BroadcastChromePath" }

# ---------------- [7/9] Survey + certificate + machine config ---------------
Log "[7/9] Site survey, HTTPS certificate, and machine settings..."
Write-Host ""
$LangCodes = @("", "English", "ChineseSimplified", "ChineseTraditional", "Indonesian", "Malay")
$LangNames = @("", "English", "Simplified Chinese", "Traditional Chinese", "Bahasa Indonesia", "Bahasa Melayu")
$overridesPath = "$InstallDir\AppData\AppSettingsOverrides.json"
$existingOverrides = $null
if (Test-Path $overridesPath) { try { $existingOverrides = Get-Content $overridesPath -Raw | ConvertFrom-Json } catch { } }
$existingLoc = $existingOverrides.Localization

if ($updateExistingSetup) {
    Log "Keeping the existing display, Drive sync, and language settings."
    $rightWallOn = ($existingOverrides.Kiosk.RightWallEnabled -eq $true)
    $prayerId = [string]$existingOverrides.SlideLibrary.GoogleDrive.PrayerFolderId
    $annId = [string]$existingOverrides.SlideLibrary.GoogleDrive.AnnouncementsFolderId
    $syncOn = (-not [string]::IsNullOrWhiteSpace($prayerId) -and -not [string]::IsNullOrWhiteSpace($annId))
} else {
    Write-Host "  Every church is wired differently, so we ask a few quick questions."
    Write-Host "  ENTER accepts the suggested default for each, and everything here can"
    Write-Host "  be changed later in Menu->Settings. Streaming, smart plugs and LED"
    Write-Host "  brightness are not asked here - they are usually not wired up yet on"
    Write-Host "  install day, and Settings switches them on whenever you are ready."
    $rightWall = Read-Host "  [1/4] Do you have a RIGHT Display (in addition to the Left Display)? [y/N] (ENTER = No)"
    $sync      = Read-Host "  [2/4] Retrieve Prayer/Announcement slides from Google Drive? [y/N] (ENTER = No)"
    $rightWallOn = ($rightWall -match '^[yY]')
    $syncOn      = ($sync -match '^[yY]')
    $prayerId = ""; $annId = ""
    if ($syncOn) {
        $prayerId = Read-Host "       Prayer slides folder ID (Google Drive)"
        $annId    = Read-Host "       Announcements slides folder ID (Google Drive)"
        if (-not $prayerId -or -not $annId) {
            $syncOn = $false
            Log "A folder ID was left empty, so Drive sync stays OFF on this machine."
        }
    }
}

# Existing choices become the defaults for a changed installation; a repair
# skips the questionnaire entirely and retains the resolved values.
$primaryDefault = 1; $secondaryDefault = 2
if ($existingLoc -and $existingLoc.PrimaryLanguage) {
    $idx = [Array]::IndexOf($LangCodes, [string]$existingLoc.PrimaryLanguage)
    if ($idx -gt 0) { $primaryDefault = $idx }
}
if ($existingLoc -and $existingLoc.SelectedSecondaryLanguage) {
    $idx = [Array]::IndexOf($LangCodes, [string]$existingLoc.SelectedSecondaryLanguage)
    if ($idx -gt 0) { $secondaryDefault = $idx }
}

function Read-Language([string]$role, [int]$default) {
    Write-Host ""
    Write-Host "  [$role] Choose the $role display language:"
    Write-Host "        [1] English   [2] Simplified Chinese   [3] Traditional Chinese"
    Write-Host "        [4] Bahasa Indonesia   [5] Bahasa Melayu"
    $sel = Read-Host "  Press ENTER for $default ($($LangNames[$default]))"
    if ($sel -notmatch '^[1-5]$') { $sel = "$default" }
    return [int]$sel
}
$primaryIdx = $primaryDefault
$secondaryIdx = $secondaryDefault
if (-not $updateExistingSetup) {
    $primaryIdx = Read-Language "3/4 - PRIMARY" $primaryDefault
    $secondaryIdx = Read-Language "4/4 - SECONDARY" $secondaryDefault
    while ($secondaryIdx -eq $primaryIdx) {
        Write-Host "  Secondary cannot be the same as primary ($($LangNames[$primaryIdx])) - please pick a different one." -ForegroundColor Yellow
        $secondaryIdx = Read-Language "4/4 - SECONDARY" $secondaryDefault
    }
}
$primaryLang   = $LangCodes[$primaryIdx]
$secondaryLang = $LangCodes[$secondaryIdx]
Log "Survey recorded - Right Display: $rightWallOn | Drive sync: $syncOn | Languages: $($LangNames[$primaryIdx]) + $($LangNames[$secondaryIdx])"

$keyJson  = "$MachineDir\key.json"
if ($syncOn) {
    if (Test-Path $keyJson) { Log "Reusing the Google Drive key already stored on this machine." }
    else {
        try {
            Log "Fetching the Drive key from the private repository (secrets/drive-key.json)..."
            Invoke-WebRequest -Uri "https://api.github.com/repos/$GitHubOwner/$GitHubRepo/contents/secrets/drive-key.json" `
                -Headers @{ Authorization = "Bearer $Token"; Accept = "application/vnd.github.raw" } -OutFile $keyJson
        } catch {
            Log "Repository download unavailable - a local copy works just as well."
            $src = Read-Host "  Path to a local key.json (USB/share/laptop), or blank to skip sync"
            if ($src -and (Test-Path $src)) { Copy-Item $src $keyJson -Force }
        }
    }
    if (Test-Path $keyJson) {
        icacls $keyJson /inheritance:r /grant:r "SYSTEM:F" "Administrators:F" "${HumanUser}:R" | Out-Null
    } else { $syncOn = $false; Log "No Drive key available, so Drive sync stays OFF on this machine." }
}

Write-Host ""
Write-Host "  Illumina serves its portal over HTTPS on this PC only. We create a private"
Write-Host "  100-year certificate and trust it machine-wide, so browsers show a clean"
Write-Host "  padlock with no warnings - no internet certificate needed."
$cert = Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -match "Illumina (Kiosk|AVA PC) HTTPS" -and $_.NotAfter -gt (Get-Date).AddMonths(1) } |
        Select-Object -First 1
if (-not $cert) {
    $cert = New-SelfSignedCertificate -DnsName "localhost" -CertStoreLocation "Cert:\LocalMachine\My" `
            -FriendlyName "Illumina AVA PC HTTPS" -NotAfter (Get-Date).AddYears(100)
    Export-Certificate -Cert $cert -FilePath "$MachineDir\illumina.cer" -Force | Out-Null
    Import-Certificate -FilePath "$MachineDir\illumina.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Log "Certificate created and trusted for this machine."
} else { Log "Reusing this machine's existing HTTPS certificate." }

try {
    $rsa        = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
    $uniqueName = $rsa.Key.UniqueName
    $keyFile    = @(
        (Join-Path $env:ProgramData "Microsoft\Crypto\Keys\$uniqueName"),
        (Join-Path $env:ProgramData "Microsoft\Crypto\SystemKeys\$uniqueName")
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($keyFile) {
        icacls $keyFile /grant "*S-1-5-32-545:(R)" | Out-Null
        Log "Certificate private key readable by local users (key-file ACL asserted)."
    } else {
        Install-Warning "  Private key file for '$uniqueName' not found in the machine key store - if the portal shows ERR_CONNECTION_CLOSED, grant 'Users' Read on it manually."
    }
} catch {
    Install-Warning "  Could not adjust the certificate key ACL: $_"
}

if (Test-Path $overridesPath) { $obj = Get-Content $overridesPath -Raw | ConvertFrom-Json }
else { $obj = [PSCustomObject]@{} }

# Display languages chosen in the survey (Localization:PrimaryLanguage /
# SelectedSecondaryLanguage - the app's new-shape keys).
if ($obj.PSObject.Properties.Name -notcontains "Localization") { $obj | Add-Member -NotePropertyName "Localization" -NotePropertyValue ([PSCustomObject]@{}) }
$loc = $obj.Localization
$loc | Add-Member -NotePropertyName "PrimaryLanguage"           -NotePropertyValue $primaryLang   -Force
$loc | Add-Member -NotePropertyName "SelectedSecondaryLanguage" -NotePropertyValue $secondaryLang -Force

# The factory appsettings.json ships no Kestrel block (it must be OS-neutral),
# so the HTTPS certificate wiring lives here in the machine's overrides layer.
$kestrel = [PSCustomObject]@{
    Certificates = [PSCustomObject]@{
        Default = [PSCustomObject]@{
            Subject      = "localhost"
            Store        = "My"
            Location     = "LocalMachine"
            AllowInvalid = $true
        }
    }
}
$obj | Add-Member -NotePropertyName "Kestrel" -Force -NotePropertyValue $kestrel
$obj | Add-Member -NotePropertyName "Urls" -Force -NotePropertyValue "https://localhost;http://0.0.0.0:80"

if ($obj.PSObject.Properties.Name -notcontains "Kiosk") { $obj | Add-Member -NotePropertyName "Kiosk" -NotePropertyValue ([PSCustomObject]@{}) }
$k = $obj.Kiosk
$k | Add-Member -NotePropertyName "BaseUrl"          -NotePropertyValue $PortalUrl   -Force
$k | Add-Member -NotePropertyName "Enabled"          -NotePropertyValue $true         -Force
$k | Add-Member -NotePropertyName "RightWallEnabled" -NotePropertyValue $rightWallOn -Force
$existingBroadcastPath = [string]$k.BroadcastChromePath
if (($k.PSObject.Properties.Name -notcontains "BroadcastChromePath" -or [string]::IsNullOrWhiteSpace($existingBroadcastPath) -or $existingBroadcastPath.StartsWith("/")) -and (Test-Path $BroadcastChromePath)) {
    $k | Add-Member -NotePropertyName "BroadcastChromePath" -NotePropertyValue $BroadcastChromePath -Force
}
if ($isFreshInstall) {
    # Fresh installs start with readable operator previews and no physical CG
    # or Broadcast resource usage. Their dependent choices are staged while
    # disabled, so first enable is useful without overwriting later choices.
    $k | Add-Member -NotePropertyName "OperatorPortalPercentage" -NotePropertyValue 75 -Force
    $k | Add-Member -NotePropertyName "LeftConfidenceMonitorEnabled" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "LeftConfidenceMonitorAlwaysOnTop" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "RightConfidenceMonitorEnabled" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "RightConfidenceMonitorAlwaysOnTop" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "CgEnabled" -NotePropertyValue $false -Force
    $k | Add-Member -NotePropertyName "CgHideFromTaskbar" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "CgConfidenceMonitorEnabled" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "CgConfidenceMonitorAlwaysOnTop" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "ProgramEnabled" -NotePropertyValue $false -Force
    $k | Add-Member -NotePropertyName "ProgramConfidenceMonitorEnabled" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "ProgramConfidenceMonitorAlwaysOnTop" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "AuxHallEnabled" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "ProgramHideFromTaskbar" -NotePropertyValue $true -Force
    $k | Add-Member -NotePropertyName "TwitchConfidenceMonitorEnabled" -NotePropertyValue $false -Force
    Log "Fresh display defaults applied: portal 75%; CG off with hiding + CM staged; Broadcast off with CM/Aux Hall/encoder-hiding staged."
}
# Update / repair deliberately leaves every existing display and Broadcast
# choice untouched; only the installer survey's Right Wall value round-trips.

$sofficeResolved = if (Test-Path $SofficePath) { $SofficePath } else { "" }
$ffmpegResolved  = if (Test-Path $FfmpegPath)  { $FfmpegPath }  else { "" }
if ($obj.PSObject.Properties.Name -notcontains "SlideLibrary") { $obj | Add-Member -NotePropertyName "SlideLibrary" -NotePropertyValue ([PSCustomObject]@{}) }
$sl = $obj.SlideLibrary
$sl | Add-Member -NotePropertyName "LibreOfficePath" -NotePropertyValue $sofficeResolved -Force
if ($sl.PSObject.Properties.Name -notcontains "GoogleDrive") { $sl | Add-Member -NotePropertyName "GoogleDrive" -NotePropertyValue ([PSCustomObject]@{}) }
$gd = $sl.GoogleDrive
if ($syncOn) {
    $gd | Add-Member -NotePropertyName "ServiceAccountKeyPath" -NotePropertyValue $keyJson  -Force
    $gd | Add-Member -NotePropertyName "PrayerFolderId"        -NotePropertyValue $prayerId -Force
    $gd | Add-Member -NotePropertyName "AnnouncementsFolderId" -NotePropertyValue $annId    -Force
    Log "Drive sync configured for this machine."
} else {
    $gd | Add-Member -NotePropertyName "ServiceAccountKeyPath" -NotePropertyValue "" -Force
    $gd | Add-Member -NotePropertyName "PrayerFolderId"        -NotePropertyValue "" -Force
    $gd | Add-Member -NotePropertyName "AnnouncementsFolderId" -NotePropertyValue "" -Force
    Log "Drive sync left OFF on this machine."
}
if ($obj.PSObject.Properties.Name -notcontains "Broadcast") { $obj | Add-Member -NotePropertyName "Broadcast" -NotePropertyValue ([PSCustomObject]@{}) }
$obj.Broadcast | Add-Member -NotePropertyName "FFmpegPath" -NotePropertyValue $ffmpegResolved -Force

# HomeAssistant/Novastar are likewise left to Settings -> Device Setup:
# untouched here so existing machine choices survive a re-install.

# No CongregationView:BaseUrl stamping here anymore: the app auto-detects the
# physical LAN address at runtime (CongregationViewUrlService), so a DHCP
# reassignment can never strand the congregation QR on a stale IP. Settings ->
# Application Paths remains the pin-down override for dual-LAN machines.

Log "Dependency paths stamped: LibreOffice='$sofficeResolved' FFmpeg='$ffmpegResolved'"
$obj | ConvertTo-Json -Depth 10 | Set-Content $overridesPath -Encoding UTF8

# ---------------- [8/9] Helpers + shortcuts ---------------------------------
Log "[8/9] Writing the everyday shortcuts..."
$AppExe = "$InstallDir\Illumina.exe"

# The Backend Manager: the logon task and emergency Restart shortcut run this
# exact script. Startup diagnostics are best-effort and never block the app.
$backendScript = @'
param([switch]$Silent)
$ErrorActionPreference = "Stop"
$app = "__APP__"
$ffmpeg = "__FFMPEG__"
$startupLog = Join-Path (Split-Path $app) "AppData\logs\backend-startup.log"
try { New-Item -ItemType Directory -Path (Split-Path $startupLog) -Force | Out-Null } catch { }
function Write-StartupLog([string]$Message) {
    try { Add-Content -Path $startupLog -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') $Message" -Encoding UTF8 } catch { }
}
$startupFailureRecorded = $false
function Write-StartupFailure([int]$ExitCode, [string]$Message) {
    if ($script:startupFailureRecorded) { return }
    $script:startupFailureRecorded = $true
    try {
        $recoveryDir = Join-Path (Split-Path $app) "AppData\StartupRecovery"
        New-Item -ItemType Directory -Path $recoveryDir -Force | Out-Null
        $marker = Join-Path $recoveryDir "pending-startup-failure.json"
        if (Test-Path $marker) {
            $existing = Get-Content $marker -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($existing.ExitCode -eq $ExitCode -and $existing.DetectedAtUtc -and
                [DateTimeOffset]$existing.DetectedAtUtc -gt [DateTimeOffset]::UtcNow.AddHours(-24)) { return }
        }
        $incident = [PSCustomObject]@{
            CrashId = [Guid]::NewGuid().ToString("D")
            DetectedAtUtc = [DateTimeOffset]::UtcNow.ToString("o")
            ExitCode = $ExitCode
            Message = $Message
            SendAttempts = 0
            LastSendAttemptUtc = $null
        }
        $temp = "$marker.tmp"
        $incident | ConvertTo-Json -Depth 4 | Set-Content $temp -Encoding UTF8
        Move-Item $temp $marker -Force
        Write-StartupLog "Startup failure saved for the next successful launch (crash $($incident.CrashId))."
    } catch {
        Write-StartupLog "WARNING: Could not save the startup recovery marker: $($_.Exception.Message)"
    }
}

try {
    Write-StartupLog "Backend start requested$(if ($Silent) { ' by the logon/update task' } else { ' by the recovery shortcut' })."
    Get-Process -Name Illumina -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    $process = Start-Process -FilePath $app -WorkingDirectory (Split-Path $app) -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 2
    if ($process.HasExited) {
        Write-StartupFailure $process.ExitCode "Illumina.exe exited within two seconds of launch."
        throw "Illumina.exe exited during startup with code $($process.ExitCode)."
    }
    Write-StartupLog "Illumina.exe started successfully (PID $($process.Id))."

    # Run as the real AVA account so an FFmpeg ACL/security failure is visible
    # in the same log rather than surfacing later as a camera-detection error.
    if ($ffmpeg) {
        try {
            $ffmpegVersion = & $ffmpeg -version | Select-Object -First 1
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg -version returned exit code $LASTEXITCODE." }
            Write-StartupLog "FFmpeg launch check passed: $ffmpegVersion"
        } catch {
            Write-StartupLog "WARNING: FFmpeg launch check failed: $($_.Exception.Message) Check its execute ACL and Windows security software; Illumina will continue starting."
        }
    }
} catch {
    Write-StartupFailure -1 $_.Exception.Message
    Write-StartupLog "ERROR: Backend start failed: $($_.Exception.Message)"
    if (-not $Silent) {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            "Illumina could not start.$([Environment]::NewLine)$([Environment]::NewLine)$($_.Exception.Message)$([Environment]::NewLine)$([Environment]::NewLine)Please check $startupLog",
            "Illumina startup problem",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
    throw
}

if (-not $Silent) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
        "The Illumina backend is now running in the background.`n`nPlease double-click the 'Illumina Portal' shortcut on your desktop to open the control panel.",
        "Illumina AVA PC",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information
    ) | Out-Null
}
'@
$backendScript = $backendScript -replace '__APP__', $AppExe
$backendScript = $backendScript -replace '__FFMPEG__', $ffmpegResolved
Set-Content "$InstallDir\start-backend.ps1" $backendScript

# The application stays unprivileged. Only this fixed, administrator-owned
# bootstrap runs as SYSTEM; it downloads the trusted release itself and uses a
# separate interactive, limited task to restart the backend as the AVA account.
Log "Provisioning secure one-tap software updates..."
$updaterDir = Join-Path $MachineDir "updater"
$queueDir = Join-Path $MachineDir "UpdateQueue"
New-Item -ItemType Directory -Path $updaterDir, $queueDir -Force | Out-Null
$bootstrapPath = Join-Path $updaterDir "update-windows-bootstrap.ps1"
$localBootstrap = Join-Path $PSScriptRoot "update-windows-bootstrap.ps1"
if (Test-Path $localBootstrap) {
    Copy-Item $localBootstrap $bootstrapPath -Force
} else {
    Invoke-WebRequest -Uri $UpdateBootstrapUrl -OutFile $bootstrapPath -UseBasicParsing
}
Unblock-File $bootstrapPath -ErrorAction SilentlyContinue
icacls $updaterDir /inheritance:r /grant:r "SYSTEM:(OI)(CI)F" "Administrators:(OI)(CI)F" "${HumanUser}:(OI)(CI)RX" | Out-Null
icacls $queueDir /inheritance:r /grant:r "SYSTEM:(OI)(CI)F" "Administrators:(OI)(CI)F" "${HumanUser}:(OI)(CI)M" | Out-Null

$PsExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$updateAction = New-ScheduledTaskAction -Execute $PsExe `
    -Argument "-ExecutionPolicy Bypass -WindowStyle Hidden -File `"$bootstrapPath`""
$updatePrincipal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$updateSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 1)
New-ScheduledTask -Action $updateAction -Principal $updatePrincipal -Settings $updateSettings `
    -Description "Downloads and installs the trusted Illumina release requested by the operator." |
    Register-ScheduledTask -TaskName $UpdateTaskName -Force | Out-Null

$portalTarget = if ($ChromeExe) { $ChromeExe } else { "$env:SystemRoot\explorer.exe" }
$portalArguments = if ($ChromeExe) { "--app=$PortalUrl" } else { $PortalUrl }
$backendAction = New-ScheduledTaskAction -Execute $PsExe `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstallDir\start-backend.ps1`" -Silent"
$backendPrincipal = New-ScheduledTaskPrincipal -UserId $HumanUser -LogonType Interactive -RunLevel Limited
$backendTrigger = New-ScheduledTaskTrigger -AtLogOn -User $HumanUser
$backendSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
New-ScheduledTask -Action $backendAction -Trigger $backendTrigger -Principal $backendPrincipal -Settings $backendSettings `
    -Description "Starts the Illumina backend as the ordinary interactive AVA account at sign-in and after updates." |
    Register-ScheduledTask -TaskName $BackendTaskName -Force | Out-Null

if ($useAvaUser) {
    $portalAction = New-ScheduledTaskAction -Execute $portalTarget -Argument $portalArguments
    $portalTrigger = New-ScheduledTaskTrigger -AtLogOn -User $HumanUser
    $portalSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    New-ScheduledTask -Action $portalAction -Trigger $portalTrigger -Principal $backendPrincipal -Settings $portalSettings `
        -Description "Opens Illumina Portal when the dedicated AVA account signs in." |
        Register-ScheduledTask -TaskName $PortalTaskName -Force | Out-Null
} else {
    Unregister-ScheduledTask -TaskName $PortalTaskName -Confirm:$false -ErrorAction SilentlyContinue
}

# Read + execute lets only the chosen runtime account trigger the fixed update
# task; it cannot change the task action or either administrator-owned script.
$runtimeSid = (New-Object System.Security.Principal.NTAccount($HumanUser)).Translate([System.Security.Principal.SecurityIdentifier]).Value
$scheduler = New-Object -ComObject Schedule.Service
$scheduler.Connect()
$registeredUpdateTask = $scheduler.GetFolder("\").GetTask($UpdateTaskName)
$taskSecurity = $registeredUpdateTask.GetSecurityDescriptor(0xF)
if ($taskSecurity -notmatch "\(A;;(GRGX|0x1200a9);;;$runtimeSid\)") {
    $registeredUpdateTask.SetSecurityDescriptor($taskSecurity + "(A;;GRGX;;;$runtimeSid)", 0)
}
Log "Secure update and automatic backend startup ready; $HumanUser can update without administrator credentials."

if ($useAvaUser) {
    try {
        $localAccountPicture = Join-Path $PSScriptRoot "assets\ava-account.png"
        $accountPicture = Join-Path $MachineDir "ava-account.png"
        if (Test-Path $localAccountPicture) {
            Copy-Item $localAccountPicture $accountPicture -Force
        } elseif (-not (Test-Path $accountPicture)) {
            Invoke-WebRequest -Uri $AccountPictureUrl -OutFile $accountPicture -UseBasicParsing
        }
        Set-AvaAccountPicture $runtimeSid $accountPicture
        Log "Branded AVA PC account picture applied."
    } catch {
        Install-Warning "  The AVA PC account picture could not be applied; setup will continue with the Windows default. $($_.Exception.Message)"
    }
}

# A new account has no initialized profile until its first sign-in. Public
# Desktop shortcuts work immediately for both AVA and maintenance accounts;
# native logon tasks replace the old profile-dependent Startup shortcuts.
$ShortcutDesktop = [Environment]::GetFolderPath("CommonDesktopDirectory")
New-Item -ItemType Directory -Path $ShortcutDesktop -Force | Out-Null
$CurrentUserDesktop = [Environment]::GetFolderPath("Desktop")
$CurrentUserStartup = [Environment]::GetFolderPath("Startup")
$runtimeProfileRoot = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$runtimeSid" -ErrorAction SilentlyContinue).ProfileImagePath
$LegacyRuntimeDesktop = if ($runtimeProfileRoot) { Join-Path $runtimeProfileRoot "Desktop" }
    elseif ($HumanUser -eq $env:USERNAME) { $CurrentUserDesktop } else { "C:\Users\$HumanUser\Desktop" }
$LegacyRuntimeStartup = if ($runtimeProfileRoot) { Join-Path $runtimeProfileRoot "AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup" }
    elseif ($HumanUser -eq $env:USERNAME) { $CurrentUserStartup } else { "C:\Users\$HumanUser\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup" }

# Clean up old shortcuts, including those left by profile-dependent installs.
$spots = @($ShortcutDesktop, [Environment]::GetFolderPath("CommonStartup"), $CurrentUserDesktop, $CurrentUserStartup,
    $LegacyRuntimeDesktop, $LegacyRuntimeStartup, "C:\Users\avauser\Desktop",
    "C:\Users\avauser\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup") | Select-Object -Unique
foreach ($spot in $spots) {
    if (Test-Path $spot) {
        Get-ChildItem $spot -Filter "Illumina*.lnk" -ErrorAction SilentlyContinue | Remove-Item -Force
        Get-ChildItem $spot -Filter "Restart*.lnk"  -ErrorAction SilentlyContinue | Remove-Item -Force
        Get-ChildItem $spot -Filter "⚠*.lnk"        -ErrorAction SilentlyContinue | Remove-Item -Force
    }
}

$Wsh = New-Object -ComObject WScript.Shell

# 1. The Portal Shortcut (Native Chrome app mode, or the default browser when
# Chrome is unavailable) - branded with the Illumina lampstand icon.
$portalShortcutPath = "$ShortcutDesktop\Illumina Portal.lnk"
$portal = $Wsh.CreateShortcut($portalShortcutPath)
$portal.TargetPath   = $portalTarget
$portal.Arguments    = $portalArguments
$portal.IconLocation = "$InstallDir\wwwroot\favicon.ico"
$portal.Save()

# 2. The Backend Restart Shortcut (Shows the friendly pop-up). The cautionary
# name keeps volunteers from clicking it casually - it is the recovery path
# only, never the everyday launch. (No ⚠ emoji: PowerShell 5.1 reads this
# BOM-less script as ANSI and mojibakes it - observed on a real install.)
$restartShortcutPath = "$ShortcutDesktop\Restart Illumina (only if frozen).lnk"
$restart = $Wsh.CreateShortcut($restartShortcutPath)
$restart.TargetPath   = $PsExe
$restart.Arguments    = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstallDir\start-backend.ps1`""
$restart.IconLocation = "shell32.dll,238" # Refresh/Restart icon
$restart.Save()

foreach ($shortcutPath in @($portalShortcutPath, $restartShortcutPath)) {
    if (-not (Test-Path $shortcutPath)) { throw "Illumina could not create the required shortcut '$shortcutPath'." }
}
$registeredBackendTask = Get-ScheduledTask -TaskName $BackendTaskName -ErrorAction SilentlyContinue
if (-not $registeredBackendTask -or $registeredBackendTask.Triggers.Count -eq 0 -or
    $registeredBackendTask.Actions[0].Execute -ne $PsExe -or
    $registeredBackendTask.Actions[0].Arguments -notlike "*$InstallDir\start-backend.ps1*" -or
    $registeredBackendTask.Principal.LogonType -ne "Interactive" -or
    $registeredBackendTask.Principal.RunLevel -ne "Limited") {
    throw "Illumina could not verify the automatic backend task's action, logon trigger, and limited interactive account."
}
if ($useAvaUser) {
    $registeredPortalTask = Get-ScheduledTask -TaskName $PortalTaskName -ErrorAction SilentlyContinue
    if (-not $registeredPortalTask -or $registeredPortalTask.Triggers.Count -eq 0 -or
        $registeredPortalTask.Actions[0].Execute -ne $portalTarget -or
        $registeredPortalTask.Principal.LogonType -ne "Interactive" -or
        $registeredPortalTask.Principal.RunLevel -ne "Limited") {
        throw "Illumina could not verify the automatic Portal task's action, logon trigger, and limited interactive account."
    }
}

Log "Portal and recovery shortcuts are on the Public Desktop; backend startup is ready for every $HumanUser sign-in."
if ($useAvaUser) { Log "The dedicated AVA account will also open Illumina Portal automatically at every sign-in." }

# ---------------- [9/9] Network, power, summary -----------------------------
Log "[9/9] Opening the network doors and keeping the PC awake..."
# One PROGRAM rule covers every port Illumina.exe binds: HTTP on the LAN for
# congregation phones + pulpit tablets, and the localhost-only HTTPS portal.
# A program rule can never go stale if ports change later. (The portal's HTTPS
# binding stays localhost-only by design - see AGENTS.md's binding contract.)
Remove-NetFirewallRule -DisplayName "Illumina Web App"      -ErrorAction SilentlyContinue
Remove-NetFirewallRule -DisplayName "Illumina Phones HTTP" -ErrorAction SilentlyContinue
Remove-NetFirewallRule -DisplayName "Illumina App"         -ErrorAction SilentlyContinue
$firewallRule = New-NetFirewallRule -DisplayName "Illumina App" -Direction Inbound -Program $AppExe -Protocol TCP -Action Allow -Profile Any -Enabled True
$firewallApp = $firewallRule | Get-NetFirewallApplicationFilter
$firewallPort = $firewallRule | Get-NetFirewallPortFilter
if ([string]$firewallRule.Enabled -ne "True" -or [string]$firewallRule.Action -ne "Allow" -or
    [string]$firewallRule.Direction -ne "Inbound" -or [string]$firewallRule.Profile -ne "Any" -or
    $firewallApp.Program -ne $AppExe -or [string]$firewallPort.Protocol -ne "TCP") {
    throw "Illumina could not verify its inbound firewall rule. Check Windows Firewall or third-party security software before using phones or tablets."
}
# Live Interpretation's HTTPS listener is covered by the Illumina.exe rule
# above. LiveKit's control API remains loopback-only; only its WebRTC media
# transports need inbound rules, scoped to the bundled executable itself.
$liveKitExe = Join-Path $InstallDir "Runtime\LiveKit\win-x64\livekit-server.exe"
Remove-NetFirewallRule -DisplayName "Illumina Interpretation TCP" -ErrorAction SilentlyContinue
Remove-NetFirewallRule -DisplayName "Illumina Interpretation UDP" -ErrorAction SilentlyContinue
if (Test-Path $liveKitExe) {
    New-NetFirewallRule -DisplayName "Illumina Interpretation TCP" -Direction Inbound -Program $liveKitExe -Protocol TCP -LocalPort 7881 -Action Allow -Profile Any -Enabled True | Out-Null
    New-NetFirewallRule -DisplayName "Illumina Interpretation UDP" -Direction Inbound -Program $liveKitExe -Protocol UDP -LocalPort 7882 -Action Allow -Profile Any -Enabled True | Out-Null
} else {
    Install-Warning "The bundled Live Interpretation engine is absent; ordinary Illumina functions remain available. Restore the current release before enabling interpretation."
}
powercfg /change standby-timeout-ac 0 | Out-Null
powercfg /change monitor-timeout-ac 0 | Out-Null
Log "Verified the firewall welcome for Illumina on Ethernet and Wi-Fi; sleep is disabled."

$portalOpened = $false
if (-not $useAvaUser) {
    Log "Starting Illumina for $HumanUser and checking the portal..."
    # The limited interactive task starts the backend at the signed-in user's
    # normal privilege level; invoking Illumina directly from this elevated
    # installer would incorrectly run it as administrator.
    Start-ScheduledTask -TaskName $BackendTaskName
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri $PortalUrl -UseBasicParsing -TimeoutSec 2
            if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 400) {
                $portalOpened = $true
                break
            }
        } catch { }
        Start-Sleep -Seconds 1
    }
    if ($portalOpened) {
        Start-Process explorer.exe -ArgumentList "`"$portalShortcutPath`""
        Log "Launch check passed - Illumina Portal is open at $PortalUrl."
    } else {
        Install-Warning "  Illumina did not answer at $PortalUrl. Open 'Illumina Portal' after checking AppData/logs."
    }
}

Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "   Congratulations - Illumina $($Release.tag_name) is ready!" -ForegroundColor Green
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "   AVA PC Account: $HumanUser$(if ($useAvaUser) { ' (dedicated standard account)' } else { ' (this PC''s existing account)' })"
Write-Host "   Auto sign-in  : $(if ($autoLoginOn) { 'configured' } else { 'off - normal logon screen' })"
Write-Host "   Right Display : $rightWallOn   Drive sync: $syncOn"
Write-Host "   Languages     : $($LangNames[$primaryIdx]) (primary) + $($LangNames[$secondaryIdx]) (secondary)"
Write-Host ""
Write-Host "  When you are ready for more, Menu->Settings grows with you:" -ForegroundColor Cyan
Write-Host "   - Displays       : CG overlay, Broadcast Encoder, confidence monitors" -ForegroundColor Gray
Write-Host "   - Device Setup   : Tapo smart plugs (power schedules), Novastar brightness" -ForegroundColor Gray
Write-Host "   - Appearance     : languages, hymn layouts, display fonts, themes" -ForegroundColor Gray
Write-Host "   - Check for Updates : one-tap software and hymn/Bible library updates" -ForegroundColor Gray
Write-Host ""
if ($useAvaUser) {
    Write-Host "  Next: restart this PC. Windows will sign into AVA PC and open" -ForegroundColor Yellow
    Write-Host "  Illumina Portal automatically. Your $interactiveUser account remains" -ForegroundColor White
    Write-Host "  available for maintenance; Illumina itself has no separate login." -ForegroundColor White
} else {
    if ($portalOpened) {
        Write-Host "  Illumina is running in your current account and the portal is now open." -ForegroundColor Yellow
    } else {
        Write-Host "  Illumina is installed; open 'Illumina Portal' from the Public Desktop." -ForegroundColor Yellow
    }
    Write-Host "  Next time, double-click 'Illumina Portal'. No separate login is needed." -ForegroundColor White
}
Log "Installer log saved at $script:InstallLog"
Write-Host ""
Add-Type -AssemblyName System.Windows.Forms
$completionText = if ($useAvaUser) {
    "Congratulations! Illumina $($Release.tag_name) is installed, and your dedicated AVA PC account is ready.`n`nSecure local HTTPS, automatic startup, your display and language preferences, and the Portal and recovery shortcuts are all set up.`n`nRestart now to sign into your AVA PC account and launch Illumina automatically. Your brand-new Illumina experience is just one restart away!"
} elseif ($portalOpened) {
    "Congratulations! Illumina $($Release.tag_name) is installed and running.`n`nSecure local HTTPS, automatic startup, your preferences, and the Portal and recovery shortcuts are ready.`n`nIllumina Portal is open now. You're all set - happy presenting!"
} else {
    "Congratulations! Illumina $($Release.tag_name) is installed, and your preferences and desktop shortcuts are ready.`n`nThe portal has not answered the automatic launch check yet. Open 'Illumina Portal' from the desktop; if it does not respond, use 'Restart Illumina (only if frozen)' and check AppData/logs.`n`nYour administrator account remains available for maintenance."
}
[System.Windows.Forms.MessageBox]::Show($completionText, "Welcome to Illumina!", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null

$SetupCompleted = $true
if ($RollbackDir -and (Test-Path $RollbackDir)) { Remove-Item $RollbackDir -Recurse -Force -ErrorAction SilentlyContinue }
if ($StageDir -and (Test-Path $StageDir)) { Remove-Item $StageDir -Recurse -Force -ErrorAction SilentlyContinue }

if ($useAvaUser) {
    $ans = Read-Host "  Restart now and open Illumina? [Y/n] (ENTER = Yes)"
    if ($ans -notmatch '^[nN]') { Restart-Computer }
}
