param(
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$ServerRoot = Split-Path -Parent $PSScriptRoot
$WorkspaceRoot = Split-Path -Parent $ServerRoot
$ProjectRoot = Split-Path -Parent $WorkspaceRoot
$ClientRelease = Join-Path $WorkspaceRoot 'client-implementation\smart_note_assistant\build\windows\x64\runner\Release'
$ClientExe = Join-Path $ClientRelease 'smart_note_assistant.exe'
$DockerDesktopExe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
$DjangoPython = Join-Path $env:LOCALAPPDATA 'smart-note-server-venv\Scripts\python.exe'
$SpringRoot = Join-Path $ServerRoot 'springboot-server'
$SpringWrapper = Join-Path $SpringRoot 'mvnw.cmd'
$ComposeFile = Join-Path $ServerRoot 'compose.yaml'
$LogRoot = Join-Path $env:LOCALAPPDATA 'SmartNoteAssistant\logs'
$Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$LauncherLog = Join-Path $LogRoot "launcher-$Timestamp.log"
$DjangoOut = Join-Path $LogRoot "django-$Timestamp.out.log"
$DjangoErr = Join-Path $LogRoot "django-$Timestamp.err.log"
$SpringOut = Join-Path $LogRoot "spring-$Timestamp.out.log"
$SpringErr = Join-Path $LogRoot "spring-$Timestamp.err.log"
$DatabaseUrl = 'postgresql://smartnote:smartnote-dev-only@127.0.0.1:5433/smartnote'
$Mutex = $null
$MutexOwned = $false

New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null
New-Item -ItemType File -Path $LauncherLog -Force | Out-Null

function Write-Log {
    param([string]$Message)

    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Write-Host $line
    Add-Content -LiteralPath $LauncherLog -Value $line -Encoding UTF8
}

function Test-TcpPort {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutMilliseconds = 1000
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $result = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $result.AsyncWaitHandle.WaitOne($TimeoutMilliseconds, $false)) {
            return $false
        }
        $client.EndConnect($result)
        return $true
    }
    catch {
        return $false
    }
    finally {
        $client.Close()
    }
}

function Test-DockerEngineReady {
    param([string]$DockerPath)

    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $DockerPath info *> $null
        return $LASTEXITCODE -eq 0
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
}

function Wait-ForTcpPort {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutSeconds,
        [string]$ServiceName
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-TcpPort -HostName $HostName -Port $Port) {
            return
        }
        Start-Sleep -Seconds 2
    }
    throw "$ServiceName did not open port $Port within $TimeoutSeconds seconds."
}

function Wait-ForHealth {
    param(
        [string]$Uri,
        [int]$TimeoutSeconds,
        [string]$ServiceName
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $response = Invoke-RestMethod -Uri $Uri -TimeoutSec 3
            if ($response.status -eq 'ok' -and $response.database -eq 'ok') {
                Write-Log "$ServiceName is healthy."
                return
            }
        }
        catch {
        }
        Start-Sleep -Seconds 2
    }
    throw "$ServiceName did not become healthy at $Uri within $TimeoutSeconds seconds."
}

function Invoke-LoggedCommand {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [string]$WorkingDirectory
    )

    Write-Log "Running $([IO.Path]::GetFileName($FilePath)) in $WorkingDirectory."
    Push-Location -LiteralPath $WorkingDirectory
    $previousErrorActionPreference = $ErrorActionPreference
    $exitCode = 1
    try {
        $ErrorActionPreference = 'Continue'
        & $FilePath @ArgumentList 2>&1 | ForEach-Object {
            $line = "$_"
            Write-Host $line
            Add-Content -LiteralPath $LauncherLog -Value $line -Encoding UTF8
        }
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
        Pop-Location
    }
    if ($exitCode -ne 0) {
        throw "$([IO.Path]::GetFileName($FilePath)) failed with exit code $exitCode. See $LauncherLog."
    }
}

function Start-HiddenProcess {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [string]$WorkingDirectory,
        [string]$StdOutPath,
        [string]$StdErrPath
    )

    $process = Start-Process `
        -FilePath $FilePath `
        -ArgumentList $ArgumentList `
        -WorkingDirectory $WorkingDirectory `
        -WindowStyle Hidden `
        -RedirectStandardOutput $StdOutPath `
        -RedirectStandardError $StdErrPath `
        -PassThru
    Write-Log "Started $([IO.Path]::GetFileName($FilePath)) (PID $($process.Id))."
}

function Ensure-Postgres {
    if (Test-TcpPort -HostName '127.0.0.1' -Port 5433) {
        Write-Log 'Port 5433 is already accepting connections; reusing it.'
        return
    }

    if ($CheckOnly) {
        throw 'PostgreSQL is not running on port 5433.'
    }

    $docker = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $docker) {
        throw 'Docker CLI was not found. Install and start Docker Desktop, then try again.'
    }

    if (-not (Test-DockerEngineReady -DockerPath $docker.Source)) {
        if (-not (Test-Path -LiteralPath $DockerDesktopExe -PathType Leaf)) {
            throw "Docker Desktop was not found at $DockerDesktopExe."
        }

        $dockerDesktopProcess = Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $dockerDesktopProcess) {
            Write-Log 'Docker Desktop is not running; starting it.'
            Start-Process -FilePath $DockerDesktopExe | Out-Null
        }
        else {
            Write-Log 'Docker Desktop is starting; waiting for its engine.'
        }

        $dockerDeadline = (Get-Date).AddSeconds(180)
        $dockerReady = $false
        while ((Get-Date) -lt $dockerDeadline) {
            if (Test-DockerEngineReady -DockerPath $docker.Source) {
                $dockerReady = $true
                break
            }
            Start-Sleep -Seconds 3
        }
        if (-not $dockerReady) {
            throw 'Docker Desktop did not become ready within 180 seconds.'
        }
        Write-Log 'Docker Desktop engine is ready.'
    }

    Write-Log 'Starting the PostgreSQL Compose service without removing its data volume.'
    Invoke-LoggedCommand `
        -FilePath $docker.Source `
        -ArgumentList @('compose', '-f', $ComposeFile, 'up', '-d', 'db') `
        -WorkingDirectory $ServerRoot
    Wait-ForTcpPort -HostName '127.0.0.1' -Port 5433 -TimeoutSeconds 90 -ServiceName 'PostgreSQL'
}

function Ensure-Django {
    $healthUri = 'http://127.0.0.1:8000/api/v1/health/'
    if (Test-TcpPort -HostName '127.0.0.1' -Port 8000) {
        Write-Log 'Port 8000 is already accepting connections; checking Django health.'
        Wait-ForHealth -Uri $healthUri -TimeoutSeconds 20 -ServiceName 'Django'
        return
    }

    if ($CheckOnly) {
        throw 'Django is not running on port 8000.'
    }
    if (-not (Test-Path -LiteralPath $DjangoPython -PathType Leaf)) {
        throw "Django virtual environment was not found at $DjangoPython. Follow the server README first-time setup instructions."
    }

    $env:DATABASE_URL = $DatabaseUrl
    $env:DJANGO_SECRET_KEY = 'development-only-key-do-not-use-outside-local-development'
    $env:DJANGO_DEBUG = '1'
    $env:DJANGO_ALLOWED_HOSTS = 'localhost,127.0.0.1,0.0.0.0,10.0.2.2,172.29.64.1'
    $env:PYTHONUNBUFFERED = '1'

    Invoke-LoggedCommand `
        -FilePath $DjangoPython `
        -ArgumentList @('manage.py', 'migrate', '--noinput') `
        -WorkingDirectory $ServerRoot

    Start-HiddenProcess `
        -FilePath $DjangoPython `
        -ArgumentList @('manage.py', 'runserver', '127.0.0.1:8000') `
        -WorkingDirectory $ServerRoot `
        -StdOutPath $DjangoOut `
        -StdErrPath $DjangoErr
    Wait-ForHealth -Uri $healthUri -TimeoutSeconds 90 -ServiceName 'Django'
}

function Ensure-Spring {
    $healthUri = 'http://127.0.0.1:8001/api/v1/health/'
    if (Test-TcpPort -HostName '127.0.0.1' -Port 8001) {
        Write-Log 'Port 8001 is already accepting connections; checking Spring Boot health.'
        Wait-ForHealth -Uri $healthUri -TimeoutSeconds 20 -ServiceName 'Spring Boot'
        return
    }

    if ($CheckOnly) {
        throw 'Spring Boot is not running on port 8001.'
    }
    if (-not (Test-Path -LiteralPath $SpringWrapper -PathType Leaf)) {
        throw "Maven Wrapper was not found at $SpringWrapper."
    }

    $java = Get-Command java -ErrorAction SilentlyContinue
    if (-not $java) {
        throw 'Java was not found on PATH. Install Java 21 and try again.'
    }
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $javaVersion = (& $java.Source -version 2>&1 | Out-String)
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($javaVersion -notmatch 'version "21(?:\.|")') {
        throw "Java 21 is required. Detected: $($javaVersion.Trim())"
    }
    if (-not $env:JAVA_HOME) {
        $env:JAVA_HOME = Split-Path -Parent (Split-Path -Parent $java.Source)
    }

    $env:SPRING_DATASOURCE_URL = 'jdbc:postgresql://127.0.0.1:5433/smartnote'
    $env:SPRING_DATASOURCE_USERNAME = 'smartnote'
    $env:SPRING_DATASOURCE_PASSWORD = 'smartnote-dev-only'
    $env:DJANGO_SECRET_KEY = 'development-only-key-do-not-use-outside-local-development'
    $env:SERVER_ADDRESS = '127.0.0.1'
    $env:PORT = '8001'

    Start-HiddenProcess `
        -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') `
        -ArgumentList @('/d', '/c', 'mvnw.cmd spring-boot:run') `
        -WorkingDirectory $SpringRoot `
        -StdOutPath $SpringOut `
        -StdErrPath $SpringErr
    Wait-ForHealth -Uri $healthUri -TimeoutSeconds 180 -ServiceName 'Spring Boot'
}

function Ensure-DesktopShortcut {
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if (-not $desktop) {
            return
        }
        $shortcutPath = Join-Path $desktop 'Smart Note Assistant.lnk'
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $powershellPath = Join-Path $PSHOME 'powershell.exe'
        $scriptPath = Join-Path $PSScriptRoot 'start-smart-note.ps1'
        $arguments = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""

        if (Test-Path -LiteralPath $shortcutPath) {
            $existingTarget = [string]$shortcut.TargetPath
            $isLauncherShortcut =
                ($existingTarget -ieq $powershellPath -and $shortcut.Arguments -like '*start-smart-note.ps1*') -or
                ($existingTarget.StartsWith($ProjectRoot, [StringComparison]::OrdinalIgnoreCase) -and
                    $existingTarget.EndsWith('.bat', [StringComparison]::OrdinalIgnoreCase))
            if (-not $isLauncherShortcut) {
                Write-Log "A different desktop shortcut already uses this name; leaving it unchanged."
                return
            }
        }

        if ($shortcut.TargetPath -ieq $powershellPath -and $shortcut.Arguments -eq $arguments) {
            return
        }

        $shortcut.TargetPath = $powershellPath
        $shortcut.Arguments = $arguments
        $shortcut.WorkingDirectory = $ProjectRoot
        $shortcut.IconLocation = "$ClientExe,0"
        $shortcut.Description = 'Start the local Smart Note Assistant system.'
        $shortcut.Save()
        Write-Log "Created or updated desktop shortcut: $shortcutPath"
    }
    catch {
        Write-Log "Could not create desktop shortcut: $($_.Exception.Message)"
    }
}

try {
    $Mutex = [System.Threading.Mutex]::new($false, 'Local\SmartNoteAssistantLauncher')
    $MutexOwned = $Mutex.WaitOne(0)
    if (-not $MutexOwned) {
        throw 'The launcher is already running.'
    }

    Write-Log 'Smart Note Assistant Windows launcher started.'
    if (-not (Test-Path -LiteralPath $ClientExe -PathType Leaf)) {
        throw "Windows Release client was not found at $ClientExe. Build the complete Windows Release bundle first."
    }
    if (
        -not (Test-Path -LiteralPath (Join-Path $ClientRelease 'flutter_windows.dll') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $ClientRelease 'data\flutter_assets') -PathType Container)
    ) {
        throw "Windows Release bundle at $ClientRelease is incomplete. Build or restore the complete Release bundle first."
    }
    if (-not (Test-Path -LiteralPath $ComposeFile -PathType Leaf)) {
        throw "Docker Compose file was not found at $ComposeFile."
    }

    if (-not $CheckOnly) {
        $otherClientProcess = Get-CimInstance Win32_Process -Filter "Name = 'smart_note_assistant.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -ine $ClientExe } |
            Select-Object -First 1
        if ($otherClientProcess) {
            throw "A client is already running from '$($otherClientProcess.ExecutablePath)' (PID $($otherClientProcess.ProcessId)). Close that client before starting the updated version; it was not stopped automatically."
        }
    }

    Ensure-Postgres
    Ensure-Django
    Ensure-Spring

    if ($CheckOnly) {
        Write-Log 'Check-only validation passed. No client was launched.'
        exit 0
    }

    $clientProcess = Get-CimInstance Win32_Process -Filter "Name = 'smart_note_assistant.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -ieq $ClientExe } |
        Select-Object -First 1
    if ($clientProcess) {
        Write-Log "The Windows client is already running (PID $($clientProcess.ProcessId)); reusing it."
    }
    else {
        Start-Process -FilePath $ClientExe -WorkingDirectory $ClientRelease | Out-Null
        Write-Log 'Launched the Windows Release client.'
    }

    Ensure-DesktopShortcut
    Write-Log "Startup complete. Logs: $LogRoot"
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    Write-Log "Review launcher and service logs in $LogRoot"
    exit 1
}
finally {
    if ($MutexOwned -and $Mutex) {
        $Mutex.ReleaseMutex()
    }
    if ($Mutex) {
        $Mutex.Dispose()
    }
}
