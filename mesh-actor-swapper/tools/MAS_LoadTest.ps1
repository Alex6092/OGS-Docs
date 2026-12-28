<#
.SYNOPSIS
  Mesh Actor Swapper - load test of a dedicated server, with your own game.

.DESCRIPTION
  Starts a dedicated server of your project and several real players on this computer, without any window.
  The players run by themselves through your level. The script then tells you whether the server keeps up,
  and writes the measures in a CSV file.

  Close your editor first. Each player is a complete game: count about 1.5 GB of memory for each of them.

.EXAMPLE
  .\MAS_LoadTest.ps1 -Project "D:\MyGame\MyGame.uproject" -Map "/Game/Maps/MyForest" -Players 4,8,16

.EXAMPLE
  .\MAS_LoadTest.ps1 -Project "D:\MyGame\MyGame.uproject" -Map "/Game/Maps/MyForest" -Players 16 -Iris
#>
param(
    [Parameter(Mandatory)][string]$Project,
    [Parameter(Mandatory)][string]$Map,
    # One test for each number: 4,8,16
    [string[]]$Players = @('4', '8'),
    # Seconds of measure, once all the players run.
    [int]$Duration = 30,
    # How far from their start the players run, in meters.
    [int]$Radius = 100,
    # The folder of the engine, for example "C:\Program Files\Epic Games\UE_5.5". Found from the project when it is empty.
    [string]$Engine = '',
    # Turns on Iris, the new replication system of Unreal Engine, for this test only.
    [switch]$Iris,
    # Stops when less memory than this is left, in GB.
    [int]$MinFreeGB = 3,
    [int]$Port = 7957,
    [string]$Out = ''
)
$ErrorActionPreference = 'Stop'

$Project = (Resolve-Path $Project).Path
if (-not $Engine) {
    $version = (Get-Content $Project -Raw | ConvertFrom-Json).EngineAssociation
    $installed = "HKLM:\SOFTWARE\EpicGames\Unreal Engine\$version"
    if (Test-Path $installed) { $Engine = (Get-ItemProperty $installed).InstalledDirectory }
}
$exe = Join-Path "$Engine" 'Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
if (-not (Test-Path $exe)) { throw 'The engine was not found. Give its folder with -Engine.' }

if (-not $Out) { $Out = Join-Path (Split-Path $Project) 'Saved\MAS_LoadTest' }
New-Item -ItemType Directory -Force $Out | Out-Null

# Python is not needed here, and its start-up scripts make many games wait for each other.
# NoTimeouts: many games that start together may need more than the 20 seconds that a server allows.
$common = @('-nullrhi', '-unattended', '-nosplash', '-nosound', '-DisablePython', '-NoTimeouts')
if ($Iris) {
    $common += '-EnablePlugins=Iris', '-UseIrisReplication=1',
        '-ini:Engine:[SystemSettings]:net.SubObjects.DefaultUseSubObjectReplicationList=1,[SystemSettings]:net.IsPushModelEnabled=1,[SystemSettings]:net.Iris.UseIrisReplication=1'
}

function Get-FreeGB { (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB }

# The log is still open in the game: it must be read without locking it.
function Read-Log([string]$Path) {
    if (-not (Test-Path $Path)) { return @() }
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { $reader = New-Object IO.StreamReader($stream); return $reader.ReadToEnd() -split "`r?`n" } finally { $stream.Close() }
}

function Test-Server([int]$Count) {
    $log = Join-Path $Out "server_$Count.log"
    if (Test-Path $log) { Remove-Item -LiteralPath $log }
    $started = New-Object System.Collections.ArrayList
    $clients = @{}
    $script:restarts = 0

    function Start-Player([int]$Number) {
        $client = Start-Process $exe -PassThru -WindowStyle Hidden -ArgumentList (@("`"$Project`"", "127.0.0.1:$Port", '-game', "`"-abslog=$(Join-Path $Out "player_$Number.log")`"",
            "`"-ExecCmds=t.MaxFPS 20,OGS.MAS.TestRun $Radius`"") + $common)
        [void]$started.Add($client)
        $clients[$Number] = $client
    }

    # Waits until the server sees this number of players. A game that stops while it starts is started again, twice at most.
    function Wait-Player([int]$Number) {
        $limit = (Get-Date).AddMinutes(5)
        while ($true) {
            foreach ($i in @($clients.Keys)) {
                if (-not $clients[$i].HasExited) { continue }
                if (++$script:restarts -gt 2) { throw "Several players stopped while starting: see the logs in $Out" }
                Write-Warning "Player $i stopped while starting: started again."
                Start-Player $i
            }
            $last = Read-Log $log | Select-String 'Stats: players=(\d+)' | Select-Object -Last 1
            if ($last -and [int]$last.Matches[0].Groups[1].Value -ge $Number) { return }
            if ($server.HasExited) { throw "The server stopped: see $log" }
            if ((Get-Date) -gt $limit) { throw "Player $Number did not join after 5 minutes: see the logs in $Out. Does your Player Controller have the component Mesh Actor Swapper?" }
            Start-Sleep 2
        }
    }

    try {
        # Unreal Engine refuses more than 16 players by default.
        $server = Start-Process $exe -PassThru -WindowStyle Hidden -ArgumentList (@("`"$Project`"", $Map, '-server', "-port=$Port", "`"-abslog=$log`"",
            "-ini:Game:[/Script/Engine.GameSession]:MaxPlayers=$($Count + 1)", '"-ExecCmds=OGS.MAS.Stats 1"') + $common)
        [void]$started.Add($server)
        $server.PriorityClass = 'High'

        $limit = (Get-Date).AddMinutes(5)
        while (-not (Read-Log $log | Select-String -SimpleMatch 'Engine is initialized' -Quiet)) {
            if ($server.HasExited) { throw "The server stopped while starting: see $log" }
            if ((Get-Date) -gt $limit) { throw "The server is not ready after 5 minutes: see $log" }
            Start-Sleep 2
        }

        foreach ($i in 1..$Count) {
            if ((Get-FreeGB) -lt $MinFreeGB) { throw "Not enough memory for $Count players on this computer: stopped at $($i - 1)." }
            Start-Player $i

            # The first one starts alone: at the very first launch, it prepares files that the others then only read.
            if ($i -eq 1) { Wait-Player 1 } else { Start-Sleep -Milliseconds 700 }
        }

        # Wait for everybody, then a few seconds more: the first ones must not be alone in the measure.
        Wait-Player $Count
        Start-Sleep 10
        $before = @(Read-Log $log | Select-String 'Stats: players=').Count
        Start-Sleep $Duration
        $lines = @(Read-Log $log | Select-String 'Stats: players=' | Select-Object -Skip $before | ForEach-Object { $_.Line })
    }
    finally {
        foreach ($process in $started) { if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } }
    }
    if (-not $lines.Count) { throw "Nothing was measured: see $log" }

    $value = {
        param($Name, [string]$Property = 'Average')
        $numbers = $lines | ForEach-Object { if ($_ -match "$Name=([\d.]+)") { [double]::Parse($matches[1], [Globalization.CultureInfo]::InvariantCulture) } }
        [math]::Round(($numbers | Measure-Object -Average -Maximum -Minimum).$Property, 1)
    }
    $busy = & $value 'busy_ms'; $frame = & $value 'frame_ms'; $swaps = & $value 'swaps_per_s'; $late = & $value 'late_per_s'
    [pscustomobject]@{
        Players      = & $value 'players' 'Minimum'
        Actors       = & $value 'actors'
        SwapsPerSec  = $swaps
        LatePerSec   = $late
        PluginMs     = & $value 'plugin_ms'
        ServerMs     = $busy
        FrameMs      = $frame
        Result       = if ($busy -gt $frame * 0.95) { 'SERVER LATE' } elseif ($late -gt $swaps * 0.05) { 'MESHES WAIT' } else { 'OK' }
    }
}

$results = foreach ($count in @($Players -split ',' | ForEach-Object { [int]$_ })) {
    Write-Host "$count players..."
    try { $result = Test-Server $count; $result } catch { Write-Warning $_.Exception.Message; break }
    Start-Sleep 5
}
if ($results) {
    $results | Format-Table -AutoSize
    $csv = Join-Path $Out ("results_{0:yyyyMMdd_HHmmss}.csv" -f (Get-Date))
    $results | Export-Csv $csv -NoTypeInformation -Encoding UTF8
    Write-Host "Saved in $csv"
    Write-Host 'OK: everything is swapped in time. MESHES WAIT: some objects become actors late. SERVER LATE: the server cannot keep its frame rate.'
}
