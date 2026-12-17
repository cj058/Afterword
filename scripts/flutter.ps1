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
# 只传递公开的服务地址。邀请码与账号凭据不属于构建参数。
$apiConfig = Join-Path $projectRoot '.tools/afterword-api.txt'
$apiArgs = @()
if (Test-Path -LiteralPath $apiConfig) {
    $origin = (Get-Content -LiteralPath $apiConfig -Raw).Trim()
    if ($origin -notmatch '^https://[a-z0-9.-]+(:[0-9]+)?$') {
        throw 'Afterword 服务地址必须是 HTTPS 源地址。'
    }
    $apiArgs = @("--dart-define=AFTERWORD_API=$origin")
}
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
        'apk' { Invoke-Flutter (@('build','apk','--debug') + $apiArgs) }
        'run' {
            if ($Device) { Invoke-Flutter (@('run','-d',$Device) + $apiArgs) }
            else { Invoke-Flutter (@('run') + $apiArgs) }
        }
        'verify' {
            Invoke-Flutter @('pub','get','--enforce-lockfile')
            Invoke-Flutter @('analyze')
            Invoke-Flutter @('test','--reporter','expanded')
        }
    }
} finally { Pop-Location }
