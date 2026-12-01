<#
    Illumina privileged update bootstrap - Windows

    Installed by install-windows.ps1 in an administrator-owned directory and
    invoked only by the "Illumina Software Update" scheduled task. The runtime
    account may request an update, but cannot change this script or its work
    directory. The bootstrap downloads the requested latest release itself from
    the fixed private repository; it never executes a script or ZIP supplied
    through the user-writable request queue.
#>
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ReleaseRepo = "nickng70/Illumina-Releases"
$AssetName = "illumina-win-x64.zip"
$InstallDir = "C:\Program Files\Illumina"
$MachineDir = "C:\ProgramData\Illumina"
$QueueDir = Join-Path $MachineDir "UpdateQueue"
$RequestPath = Join-Path $QueueDir "request.json"
$StatusPath = Join-Path $QueueDir "status.json"
$LogFile = Join-Path $QueueDir "illumina-update.log"
$WorkDir = ""

function Log([string]$Message) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

function Write-Status([string]$RequestId, [string]$Stage, [string]$Message) {
    $status = [PSCustomObject]@{
        RequestId = $RequestId
        Stage = $Stage
        Message = $Message
        UpdatedAt = (Get-Date).ToString("o")
    }
    $temp = "$StatusPath.tmp"
    ($status | ConvertTo-Json -Compress) | Set-Content $temp -Encoding UTF8
    Move-Item $temp $StatusPath -Force
}

$requestId = ""
try {
    if (-not (Test-Path $RequestPath)) { exit 0 }
    $request = Get-Content $RequestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $requestId = [string]$request.Id
    $newVersion = [string]$request.Version
    $waitPid = [int]$request.ProcessId
    if ($requestId -notmatch '^[0-9a-fA-F-]{32,36}$') { throw "The update request ID is invalid." }
    if ($newVersion -notmatch '^[0-9A-Za-z._-]{1,40}$') { throw "The requested version is invalid." }
    if ($waitPid -le 0) { throw "The application process ID is invalid." }

    Write-Status $requestId "download" "Downloading and validating the Illumina release."
    Log "=== Privileged update request $requestId for $newVersion started ==="
    Remove-Item $RequestPath -Force

    $tokenPath = Join-Path $MachineDir "github-token"
    if (-not (Test-Path $tokenPath)) { throw "The machine's GitHub update token is missing." }
    $token = (Get-Content $tokenPath -Raw -Encoding UTF8).Trim()
    if (-not $token) { throw "The machine's GitHub update token is empty." }
    $headers = @{ Authorization = "Bearer $token"; Accept = "application/vnd.github+json" }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$ReleaseRepo/releases/latest" -Headers $headers
    $latestVersion = [string]$release.tag_name
    if ($latestVersion -ne $newVersion) {
        throw "The latest release changed from $newVersion to $latestVersion. Run Check for Updates again."
    }
    $asset = $release.assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1
    if (-not $asset) { throw "The latest release does not contain $AssetName." }

    $WorkDir = Join-Path $MachineDir ("updater\work-" + $requestId)
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    $zipPath = Join-Path $WorkDir $AssetName
    Invoke-WebRequest -Uri $asset.url -Headers @{ Authorization = "Bearer $token"; Accept = "application/octet-stream" } `
        -OutFile $zipPath -UseBasicParsing
    $zipInfo = Get-Item $zipPath
    if ($asset.size -gt 0 -and $zipInfo.Length -ne $asset.size) {
        throw "The downloaded release size does not match the release manifest."
    }
    if ([string]$asset.digest -match '^sha256:([0-9a-fA-F]{64})$') {
        $expectedHash = $Matches[1]
        $actualHash = (Get-FileHash $zipPath -Algorithm SHA256).Hash
        if ($actualHash -ne $expectedHash) { throw "The downloaded release failed its SHA-256 integrity check." }
        Log "Release SHA-256 verified."
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $entry = $zip.Entries | Where-Object {
            $name = $_.FullName.Replace('\', '/').Trim('/')
            $name -eq "update-windows.ps1" -or $name.EndsWith("/update-windows.ps1")
        } | Select-Object -First 1
        if (-not $entry) { throw "The downloaded release does not contain update-windows.ps1." }
        $updaterPath = Join-Path $WorkDir "update-windows.ps1"
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $updaterPath, $true)
    } finally {
        $zip.Dispose()
    }

    Log "Release downloaded and validated; starting the packaged updater."
    $powerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    & $powerShell -NoProfile -ExecutionPolicy Bypass -File $updaterPath `
        -Zip $zipPath -InstallDir $InstallDir -WaitPid $waitPid `
        -NewVersion $newVersion -MachineDir $MachineDir -LogFile $LogFile `
        -StatusFile $StatusPath -RequestId $requestId -BackendTaskName "Illumina Backend"
    if ($LASTEXITCODE -ne 0) { throw "The packaged updater exited with code $LASTEXITCODE." }
    Log "=== Privileged update request $requestId completed ==="
}
catch {
    Log "UPDATE BOOTSTRAP FAILED: $_"
    if ($requestId) {
        try {
            $existingStatus = if (Test-Path $StatusPath) { Get-Content $StatusPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
            if (-not $existingStatus -or $existingStatus.RequestId -ne $requestId -or $existingStatus.Stage -ne "failed") {
                Write-Status $requestId "failed" $_.Exception.Message
            }
        } catch { }
    }
    exit 1
}
finally {
    Remove-Item $RequestPath -Force -ErrorAction SilentlyContinue
    if ($WorkDir) { Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue }
}
