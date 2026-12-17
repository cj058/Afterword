param([switch]$WithFlutter)
$ErrorActionPreference = 'Stop'
function New-TestHeaders {
    $body = @{name=[guid]::NewGuid().ToString();password=[guid]::NewGuid().ToString()} | ConvertTo-Json
    Invoke-RestMethod "$url/api/auth/register" -Method Post -ContentType application/json -Body $body | Out-Null
    $login = Invoke-RestMethod "$url/api/auth/login" -Method Post -ContentType application/json -Body $body
    @{Authorization="Bearer $($login.accessToken)"}
}
function Write-ItemEvent($route,$entityId,$payload,$version=0,$headers=$a,$code=200) {
    $body=@{id=[guid]::NewGuid();entityId=$entityId;payload=$payload;baseVersion=$version} | ConvertTo-Json -Depth 6
    $result=Invoke-WebRequest "$url/api/$route" -Method Post -ContentType application/json -Body $body -Headers $headers -SkipHttpErrorCheck
    if ($result.StatusCode -ne $code -or ($code -eq 200 -and ($result.Content | ConvertFrom-Json).status -ne 'accepted')) {throw "$route $($result.Content)"}
}
function Read-Items($route) { Invoke-RestMethod "$url/api/$route" -Headers $a }
function Assert-Result($ok, $name) {
    if (!$ok) { throw $name }
    Write-Output "PASS $name"
}
$secret = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
$folder = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
New-Item -ItemType Directory $folder | Out-Null
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$listener.Start()
$url = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
$listener.Stop()
$info = [Diagnostics.ProcessStartInfo]::new('dotnet')
$info.WorkingDirectory = $folder
$info.ArgumentList.Add((Join-Path $PSScriptRoot 'Afterword.Api/bin/Debug/net10.0/Afterword.Api.dll'))
$info.Environment['ASPNETCORE_URLS'] = $url
$info.Environment['DOTNET_ENVIRONMENT'] = 'Development'
$info.Environment['LocalSqlite'] = 'true'
$info.Environment['ConnectionStrings__Afterword'] = 'Data Source=test.db'
$info.Environment['Auth__Key'] = [Convert]::ToBase64String($secret)
$info.Environment['Logging__LogLevel__Default'] = 'Warning'
$pair = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(12))
$info.Environment['TestPairHash'] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($pair)))
$server = [Diagnostics.Process]::Start($info)
try {
    for ($i=0;$i -lt 50;$i++) {
        if ($server.HasExited) { throw 'Server exited' }
        try { Invoke-RestMethod "$url/health/ready" -TimeoutSec 2 | Out-Null; break }
        catch { Start-Sleep -Milliseconds 200 }
    }
    Assert-Result ($i -lt 50) 'ready'
    function Test-DeviceLogin($device, $code) {
        $body = @{name='admin';password='';deviceKey=$device;pairCode=$code} | ConvertTo-Json
        (Invoke-WebRequest "$url/api/auth/login" -Method Post -ContentType application/json -Body $body -SkipHttpErrorCheck).StatusCode
    }
    $device=[Convert]::ToHexString($secret)
    Assert-Result ((Test-DeviceLogin $device '') -eq 401) 'unbound denied'
    Assert-Result ((Test-DeviceLogin $device $pair) -eq 200) 'admin bind'
    Assert-Result ((Test-DeviceLogin $device '') -eq 200) 'silent session'
    Assert-Result ((Test-DeviceLogin ('a'*64) $pair) -eq 401) 'pair code consumed'
    if ($WithFlutter) {
        $root = Split-Path $PSScriptRoot -Parent
        Push-Location (Join-Path $root mobile)
        try {
            & (Join-Path $root .tools/flutter/bin/flutter.bat) test --no-pub "--dart-define=TEST_API=$url" test/cloud_test.dart
            if ($LASTEXITCODE) { throw "Flutter integration failed" }
        } finally { Pop-Location }
    }
    $a = New-TestHeaders
    $b = New-TestHeaders
    $api = "$url/api/sync"
    Assert-Result ((Invoke-WebRequest "$api/pull" -SkipHttpErrorCheck).StatusCode -eq 401) 'anonymous'
    $record = @{id=[guid]::NewGuid();entity='word';entityId='p1';payload=@{meaning='reading';sentenceId='s1'};baseVersion=0}
    function Send-Record {
        Invoke-RestMethod "$api/push" -Headers $a -Method Post -ContentType application/json -Body (ConvertTo-Json -InputObject @($record) -Compress)
    }
    Assert-Result ((Send-Record).status -eq 'accepted') 'accepted'
    Assert-Result ((Send-Record).status -eq 'duplicate') 'retry'
    $record.payload.meaning='edited'
    Assert-Result ((Send-Record).status -eq 'id_reused') 'changed duplicate'
    $record.id=[guid]::NewGuid()
    Assert-Result ((Send-Record).status -eq 'conflict') 'stale version'
    $record.baseVersion=1
    Assert-Result ((Send-Record).version -eq 2) 'update'
    $page = Invoke-RestMethod "$api/pull?limit=1" -Headers $a
    Assert-Result ($page.hasMore -and $page.nextCursor -eq 1) 'first page'
    $next = Invoke-RestMethod "$api/pull?cursor=1" -Headers $a
    Assert-Result (!$next.hasMore -and $next.items[0].payload.meaning -eq 'edited') 'next page'
    Assert-Result ((Invoke-RestMethod "$api/pull" -Headers $b).items.Count -eq 0) 'isolation'
    Write-ItemEvent plans p1 @{title='book';kind='reading';week='2026-12-14';repeatDays=@(1,3);target=20}
    $week=Read-Items 'week?week=2026-12-21'
    Assert-Result ($week.tasks.Count -eq 2) 'recurring tasks'
    $id='p1:2026-12-21'
    Write-ItemEvent occurrences/status $id @{status='skipped'} 0 $b 422
    Write-ItemEvent occurrences/status $id @{status='skipped'}
    Write-ItemEvent occurrences/status $id @{status='pending'} 1
    Write-ItemEvent occurrences $id @{title='updated';target=15} 2
    Write-ItemEvent occurrences/reschedule $id @{week='2026-12-28';date='2026-12-29'} 3
    Assert-Result ((Read-Items 'week?week=2026-12-21').tasks.Count -eq 1) 'moved task'
    $activity=@{title='updated';kind='reading';occurrenceId=$id;occurredAt='2026-12-29T08:00:00+08:00';minutes=30;finish=$true}
    Write-ItemEvent activities a1 $activity
    $activity.minutes=15
    Write-ItemEvent activities a1 $activity 1
    $week=Read-Items 'week?week=2026-12-28'
    Assert-Result ($week.minutes -eq 15 -and $week.completed -eq 1 -and $week.tasks.Count -eq 3) 'completion and correction'
    Write-ItemEvent reviews r1 @{word='p1';rating=2;reviewedAt='2026-12-15T08:00:00Z'}
    Assert-Result ((Read-Items 'words?id=p1').intervalDays -eq 3) 'review schedule'
    Write-ItemEvent progress article @{positionMs=1000}
    Write-ItemEvent progress article @{positionMs=400} 1
    Assert-Result ((Read-Items progress).furthestMs -eq 1000) 'playback'
    $batch=@(@{id=[guid]::NewGuid();entity='word';entityId='rollback';payload=@{sentenceId='s1'};baseVersion=0},@{id=[guid]::NewGuid();entity='review';entityId='bad';payload=@{rating=9};baseVersion=0}) | ConvertTo-Json -Depth 6
    $response=Invoke-WebRequest "$api/push" -Headers $a -Method Post -ContentType application/json -Body $batch -SkipHttpErrorCheck
    Assert-Result ($response.StatusCode -eq 422 -and (Read-Items 'words?id=rollback').Count -eq 0) 'atomic validation'
    Invoke-RestMethod "$url/api/auth/logout" -Method Post -Headers $a | Out-Null
    Assert-Result ((Invoke-WebRequest "$api/pull" -Headers $a -SkipHttpErrorCheck).StatusCode -eq 401) 'logout'
} finally {
    if (!$server.HasExited) { $server.Kill(); $server.WaitForExit() }
    $server.Dispose()
    foreach ($file in 'test.db','test.db-shm','test.db-wal') {
        $path = Join-Path $folder $file
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
    [IO.Directory]::Delete($folder)
}
