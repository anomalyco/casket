param([string]$Casket, [string]$Fixture)
$ErrorActionPreference = 'Stop'
$Casket = (Resolve-Path $Casket).Path
$Fixture = (Resolve-Path $Fixture).Path
$base = Join-Path $env:TEMP ("casket " + [char]955 + " " + [guid]::NewGuid().ToString("N").Substring(0,8))
$src = Join-Path $base 'input tree'
$hidden = Join-Path $base 'sibling.txt'
$env:CASKET_HOST_LEAK = "must not inherit"
$utf8 = New-Object System.Text.UTF8Encoding $false
function Check($ok, $why) { if (!$ok) { throw $why } }
function Save($action, $name) {
    $file = Join-Path $base "$name.json"
    [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $action -Depth 8 -Compress), $utf8)
    return $file
}
function Run($action, $name, $want) {
    $file = Save $action $name
    $dest = Join-Path $base $name
    $global:LASTEXITCODE = 0
    & $Casket run $file $dest
    Check ($LASTEXITCODE -eq $want) "$name expected $want, got $LASTEXITCODE"
    Check ((Test-Path $dest) -eq ($want -eq 0)) "$name handoff"
}
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$port = $listener.LocalEndpoint.Port
$udp = [Net.Sockets.UdpClient]::new([Net.IPEndPoint]::new([Net.IPAddress]::Loopback,$port))
try {
    New-Item -ItemType Directory -Path $src -Force | Out-Null
    [IO.File]::WriteAllText($hidden,'hidden')
    [IO.File]::WriteAllText("$src\source.txt",'original')
    (Get-Item "$src\source.txt").IsReadOnly = $true
    $action = @{
        roots=@(
            @{kind='read';name='tool';source=$Fixture},
            @{kind='read';name='src';source=$src},
            @{kind='copy';name='work';source='src'},
            @{kind='empty';name='tmp'},
            @{kind='output';name='out'},
            @{kind='output';name='dev'}
        )
        argv=@(
            @{root='tool'}, @{text='literal $HOME "quoted" \'}, @{text=''}, @{text=[string][char]955},
            @{root='src';suffix='source.txt'}, @{root='src';suffix='write.txt'},
            @{text=$hidden}, @{root='out';suffix='a'}, @{root='dev';suffix='b';text='--header='},
            @{root='tmp';suffix='scratch'}, @{text=[string]$port}
        )
        cwd=@{root='work'}
        env=@(@{name='TEMP';value=@{root='tmp'}},@{name='SystemRoot';value=@{text=$env:SystemRoot}})
        network='off'
    }
    Run $action 'result' 0
    Check ((Get-Content "$base\result\out\a") -eq 'one') 'first output'
    Check ((Get-Content "$base\result\dev\b") -eq 'two') 'second output'
    Check ((Get-Content "$src\source.txt") -eq 'original') 'host source modified'
    Check (!(Test-Path "$src\write.txt")) 'host read tree modified'
    Check (!$listener.Pending() -and $udp.Available -eq 0) 'host networking reachable'
    Write-Output 'PASS: files, network, arguments, environment and output handoff'
    # Negative cases cannot publish even an empty tree. Exercise the same
    # versionless JSON as the POSIX frontend.
    $originalArgv = $action.argv
    $originalEnv = $action.env
    $originalRoots = $action.roots
    $action.network = 'on'
    Run $action 'online' 125
    $action.network = 'host'
    Run $action 'host-network' 125
    $action.network = 'off'
    $action.env = @(@{name='TEMP';value=@{text='a'}},@{name='temp';value=@{text='b'}})
    Run $action 'duplicate-env' 125
    $action.env = $originalEnv
    $action.roots = $originalRoots + @(@{kind='output';name='OUT'})
    Run $action 'duplicate-root' 125
    $action.roots = $originalRoots
    $action.roots[4].at = "$base\final"
    Run $action 'exact' 125
    Check (!(Test-Path "$base\final")) 'exact target was touched'
    $action.roots[4].Remove('at')
    foreach ($bad in '..\hidden','..\..\other','a:b','NUL.txt','file.','/absolute','CON','C:\Windows','\\server\share') {
        $action.argv = @(@{root='tool'},@{root='work';suffix=$bad})
        Run $action 'invalid' 125
    }
    $action.argv = @(@{root='src';suffix='absent.exe'})
    Run $action 'missing' 125
    $action.argv = $originalArgv
    foreach ($badSource in '\\server\share\a.exe','//server/share/a.exe','/??/UNC/server/share/a.exe','\??\C:\Windows\System32\cmd.exe','\\?\C:\Windows\System32\cmd.exe') {
        $action.roots = @(@{kind='read';name='tool';source=$badSource}) + $originalRoots[1..($originalRoots.Count - 1)]
        Run $action 'invalid-source' 125
    }
    $action.roots = $originalRoots
    foreach ($badDest in '\\server\share\out','/??/UNC/server/share/out') {
        $global:LASTEXITCODE = 0
        & $Casket run "$base\result.json" $badDest
        Check ($LASTEXITCODE -eq 125) "invalid destination accepted: $badDest"
    }
    $target = New-Item -ItemType Directory -Path "$base\host"
    $junction = New-Item -ItemType Junction -Path "$src\junction" -Target $target.FullName
    try { Run $action 'junction' 125 } finally { [IO.Directory]::Delete($junction.FullName) }
    $inside = "$src\result"
    $global:LASTEXITCODE = 0
    & $Casket run "$base\result.json" $inside
    Check ($LASTEXITCODE -eq 125 -and !(Test-Path $inside)) 'staging inside source'
    $old = Get-Content "$base\result\out\a"
    $global:LASTEXITCODE = 0
    & $Casket run "$base\result.json" "$base\result"
    Check ($LASTEXITCODE -eq 125 -and (Get-Content "$base\result\out\a") -eq $old) 'destination replaced'
    Write-Output 'PASS: rejected paths, junctions, policy and output collisions'
    # Every scratch directory and AppContainer must be independent.
    $runs = @()
    foreach ($name in 'left','right') {
        $action.argv = @(@{root='tool'}, @{text='race'}, @{root='out';suffix='id'}, @{root='dev';suffix='id'}, @{text=$name})
        $file = Save $action $name
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = $Casket
        $start.Arguments = "run `"$file`" `"$base\raced`""
        $start.RedirectStandardOutput = $true
        $start.UseShellExecute = $false
        $runs += [Diagnostics.Process]::Start($start)
    }
    foreach ($p in $runs) { Check $p.WaitForExit(15000) 'concurrent handoff timeout' }
    $codes = @($runs | ForEach-Object { $_.ExitCode } | Sort-Object)
    Check (($codes -join ',') -eq '0,125') "race exit codes $codes"
    $winner = if ($runs[0].ExitCode -eq 0) { 'left' } else { 'right' }
    foreach ($name in 'out','dev') { Check ((Get-Content "$base\raced\$name\id") -eq $winner) 'mixed outputs' }
    Write-Output 'PASS: no-replace race, both outputs from one attempt'
    $action.argv = @(@{root='tool'},@{text='hold'},@{root='out';suffix='pid'})
    $file = Save $action 'interrupt'
    $global:LASTEXITCODE = 0
    & $Fixture cancel $Casket $file "$base\interrupt"
    Check ($LASTEXITCODE -eq 0 -and !(Test-Path "$base\interrupt")) 'CTRL_BREAK cleanup'
    Write-Output 'PASS: cancellation stops child before returning'
    foreach ($mode in 'success','fail','hold') {
        $action.argv = @(@{root='tool'},@{text=$mode},@{root='out';suffix='pid'})
        $file = Save $action $mode
        $dest = Join-Path $base $mode
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = $Casket
        $start.Arguments = "run `"$file`" `"$dest`""
        $start.RedirectStandardOutput = $true
        $start.UseShellExecute = $false
        $process = [Diagnostics.Process]::Start($start)
        $read = $process.StandardOutput.ReadLineAsync()
        if (!$read.Wait(10000)) { $process.Kill(); throw 'worker startup timed out' }
        $line = $read.Result
        Check ($line -match '^pid=(\d+)$') "worker failed: $line"
        $worker = [int]$Matches[1]
        if ($mode -eq 'hold') {
            Check (!(Test-Path $dest)) "premature output handoff"
            $process.Kill()
        }
        Check $process.WaitForExit(10000) 'supervisor timeout'
        if ($mode -eq 'success') { Check ($process.ExitCode -eq 0) 'success failed' }
        if ($mode -eq 'fail') { Check ($process.ExitCode -eq 127) 'wrong failure code' }
        Check ((Test-Path $dest) -eq ($mode -eq 'success')) "incorrect $mode handoff"
        $remaining = Get-Process -Id $worker -ErrorAction SilentlyContinue
        if ($remaining) { Check $remaining.WaitForExit(3000) 'surviving child' }
        if ($mode -ne 'hold') {
            Check (!(Get-ChildItem $base -Directory -Filter "$mode.casket-*")) "staging leaked: $mode"
        }
        Write-Output "PASS: $mode cleanup"
    }
    $global:LASTEXITCODE = 0
} finally {
    $listener.Stop()
    $udp.Dispose()
    Remove-Item -Recurse -Force $base -ErrorAction SilentlyContinue
}
