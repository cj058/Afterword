param(
    [ValidateSet('doctor','get','test','analyze','run','apk','verify')]
    [string]$Action = 'verify',
    [string]$Device = ''
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$flutter = Join-Path $projectRoot '.tools/flutter/bin/flutter.bat'
if (!(Test-Path -LiteralPath $flutter)) {
    $found = Get-Command flutter -ErrorAction SilentlyContinue
    if (!$found) { throw '请先安装 Flutter 3.50.1，或把 SDK 放到 .tools/flutter。详见 README。' }
    $flutter = $found.Source
}
$env:PUB_CACHE = Join-Path $projectRoot '.tools/pub-cache'
$env:GRADLE_USER_HOME = Join-Path $projectRoot '.tools/gradle'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$localSdk = Join-Path $projectRoot '.tools/android-sdk'
if (Test-Path -LiteralPath $localSdk) { $env:ANDROID_HOME = $localSdk }
Push-Location (Join-Path $projectRoot 'mobile')
try {
    function Invoke-Flutter([string[]]$FlutterArgs) {
        & $flutter @FlutterArgs
        if ($LASTEXITCODE -ne 0) { throw "flutter $FlutterArgs 失败，退出码 $LASTEXITCODE" }
    }
    switch ($Action) {
        'doctor' { Invoke-Flutter @('doctor','-v') }
        'get' { Invoke-Flutter @('pub','get','--enforce-lockfile') }
        'test' { Invoke-Flutter @('test','--reporter','expanded') }
        'analyze' { Invoke-Flutter @('analyze') }
        'apk' { Invoke-Flutter @('build','apk','--debug') }
        'run' {
            if ($Device) { Invoke-Flutter @('run','-d',$Device) }
            else { Invoke-Flutter @('run') }
        }
        'verify' {
            Invoke-Flutter @('pub','get','--enforce-lockfile')
            Invoke-Flutter @('analyze')
            Invoke-Flutter @('test','--reporter','expanded')
        }
    }
} finally { Pop-Location }
