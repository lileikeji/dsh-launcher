$projectRoot = Split-Path -Parent $PSCommandPath
$port = 3081
$bindHost = '0.0.0.0'
$url = "http://127.0.0.1:$port"
$logDirectory = Join-Path $env:TEMP 'deepseek-harness'
$outLog = Join-Path $logDirectory 'dsh-web-3081.out.log'
$errLog = Join-Path $logDirectory 'dsh-web-3081.err.log'
$relayHost = $env:DSH_RELAY_HOST  # required: relay broker SSH host (set DSH_RELAY_HOST)
$relayUser = if ($env:DSH_RELAY_USER) { $env:DSH_RELAY_USER } else { 'root' }
$relayApi = $env:DSH_RELAY_API  # required: relay broker register endpoint
$relayKeyPath = $env:DSH_RELAY_KEY_PATH  # required: SSH private key for the relay user
$relayConfigPath = Join-Path $env:USERPROFILE '.dsh\dsh-public-relay.json'
$settingsPath = Join-Path $env:USERPROFILE '.dsh\settings.yaml'

try { $host.UI.RawUI.WindowTitle = 'DeepSeek Harness Launcher' } catch { }

function Write-Step([string]$msg) {
  Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg)
}

function Wait-Key {
  Write-Host "按任意键关闭窗口 ..."
  try { $null = $host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { }
}

function New-RelaySecret {
  $bytes = New-Object byte[] 32
  $generator = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
  return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
}

function Get-RelayConfig {
  if (Test-Path -LiteralPath $relayConfigPath) {
    return Get-Content -LiteralPath $relayConfigPath -Raw | ConvertFrom-Json
  }
  if ([string]::IsNullOrWhiteSpace($env:DSH_RELAY_JOIN_TOKEN)) {
    throw '本机尚未注册多机中继。请先用注册 token 运行 scripts\setup-dsh-public-relay.ps1。'
  }
  $config = [ordered]@{
    hostId = (New-RelaySecret).Substring(0, 32)
    deviceSecret = New-RelaySecret
    joinToken = $env:DSH_RELAY_JOIN_TOKEN
  }
  New-Item -ItemType Directory -Path (Split-Path -Parent $relayConfigPath) -Force | Out-Null
  $config | ConvertTo-Json | Set-Content -LiteralPath $relayConfigPath -Encoding utf8
  return [pscustomobject]$config
}

function Register-RelayHost($config) {
  $body = @{ hostId = $config.hostId; deviceSecret = $config.deviceSecret } | ConvertTo-Json -Compress
  $response = Invoke-RestMethod -Uri $relayApi -Method Post -Headers @{ Authorization = "Bearer $($config.joinToken)" } `
    -ContentType 'application/json' -Body $body -TimeoutSec 15
  if ($response.ok -ne $true -or $response.port -lt 1) {
    throw '多机中继未返回有效的分配端口。'
  }
  return $response
}

function Set-RelayPublicBase([string]$publicBaseUrl) {
  # 用 .NET 显式按 UTF-8 读写，避免 PowerShell 5.1 无 BOM 时按 GBK 误解码导致中文名损坏
  $enc = New-Object System.Text.UTF8Encoding($true)   # UTF-8 带 BOM
  if (-not (Test-Path -LiteralPath $settingsPath)) {
    [System.IO.File]::WriteAllText($settingsPath, "remote-web-ui:`r`n  publicBaseUrl: $publicBaseUrl`r`n  autoTunnel: false`r`n", $enc)
    return $true
  }
  $oldContent = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
  $lines = [System.IO.File]::ReadAllLines($settingsPath, [System.Text.Encoding]::UTF8)
  $out = New-Object System.Collections.Generic.List[string]
  $found = $false
  $i = 0
  while ($i -lt $lines.Count) {
    $line = $lines[$i]
    if ($line -match '^remote-web-ui:\s*$') {
      $found = $true
      $out.Add($line)
      $i++
      $inserted = $false
      # 只处理该块后续的缩进行，绝不触碰其它顶层的键（如 pet.name）
      while ($i -lt $lines.Count -and $lines[$i] -match '^  \S') {
        if ($lines[$i] -match '^  publicBaseUrl:') {
          $out.Add("  publicBaseUrl: $publicBaseUrl")
          $inserted = $true
        } else {
          $out.Add($lines[$i])
        }
        $i++
      }
      if (-not $inserted) { $out.Add("  publicBaseUrl: $publicBaseUrl") }
      continue
    }
    $out.Add($line)
    $i++
  }
  if (-not $found) {
    if ($out.Count -gt 0 -and $out[$out.Count - 1] -ne '') { $out.Add('') }
    $out.Add('remote-web-ui:')
    $out.Add("  publicBaseUrl: $publicBaseUrl")
    $out.Add('  autoTunnel: false')
  }
  $newContent = $out -join "`r`n"
  if ($newContent -ne $oldContent) {
    [System.IO.File]::WriteAllText($settingsPath, $newContent, $enc)
    return $true
  }
  return $false
}

function Test-DshServer {
  try {
    $page = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 2
    if ($page.StatusCode -ne 200) { return $false }
    $probe = '{"type":"client-request","rpcId":"startup-check","method":"llm.providers","payload":{}}'
    $response = Invoke-RestMethod -Uri "$url/api/llm.providers" -Method Post `
      -ContentType 'application/json' -Body $probe -TimeoutSec 3
    return $response.result.ok -eq $true
  } catch { return $false }
}

function Test-DshRelay([int]$relayPort) {
  $expected = "127.0.0.1:$relayPort`:127.0.0.1:$port"
  return @(Get-CimInstance Win32_Process -Filter "Name = 'ssh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*$expected*" }).Count -gt 0
}

function Stop-ObsoleteDshRelays([int]$relayPort) {
  Get-CimInstance Win32_Process -Filter "Name = 'ssh.exe'" -ErrorAction SilentlyContinue |
    Where-Object {
      $_.CommandLine -match '-R\s+127\.0\.0\.1:\d+:127\.0\.0\.1:3081' -and
      $_.CommandLine -notlike "*127.0.0.1:$relayPort`:127.0.0.1:$port*"
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
}

try {
  Write-Step "正在注册中继节点 ..."
  $relayConfig = Get-RelayConfig
  $registration = Register-RelayHost $relayConfig
  $relayPort = [int]$registration.port
  $publicBaseUrl = $registration.publicBaseUrl
  Write-Step ("中继注册成功：分配端口 {0}，公网地址 {1}" -f $relayPort, $publicBaseUrl)

  $settingsChanged = Set-RelayPublicBase $publicBaseUrl

  if ($settingsChanged -and (Test-DshServer)) {
    $listener = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) { Stop-Process -Id $listener.OwningProcess -Force }
  }

  if (-not (Test-DshServer)) {
    Write-Step "3081 端口服务未运行，正在启动（首次启动需安装依赖，可能需 1-2 分钟）..."
    $corepack = (Get-Command corepack.cmd -ErrorAction Stop).Source
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    $env:DSH_ALLOW_LAN = '1'
    Start-Process -FilePath $corepack `
      -ArgumentList @('pnpm', 'dsh', 'web', '--host', $bindHost, '--port', $port, '--trusted-host', (if ($env:DSH_TRUSTED_HOST) { $env:DSH_TRUSTED_HOST } else { 'localhost' })) `
      -WorkingDirectory $projectRoot `
      -RedirectStandardOutput $outLog `
      -RedirectStandardError $errLog `
      -WindowStyle Hidden

    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
      if (Test-DshServer) { break }
      Start-Sleep -Seconds 5
      Write-Step "  等待服务就绪 ..."
    }
  }

  if (Test-DshServer) {
    Write-Step "服务已就绪：$url"
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    Stop-ObsoleteDshRelays $relayPort
    if (-not (Test-DshRelay $relayPort)) {
      Write-Step "正在建立 SSH 反向隧道 ..."
      $ssh = (Get-Command ssh.exe -ErrorAction Stop).Source
      if (-not (Test-Path -LiteralPath $relayKeyPath)) { throw "SSH relay key was not found at $relayKeyPath" }
      Start-Process -FilePath $ssh `
        -ArgumentList @('-i', $relayKeyPath, '-N', '-T', '-o', 'BatchMode=yes', '-o', 'ExitOnForwardFailure=yes', '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3', '-o', 'StrictHostKeyChecking=accept-new', '-R', "127.0.0.1:$relayPort`:127.0.0.1:$port", "$relayUser@$relayHost") `
        -RedirectStandardOutput (Join-Path $logDirectory 'dsh-relay.out.log') `
        -RedirectStandardError (Join-Path $logDirectory 'dsh-relay.err.log') `
        -WindowStyle Hidden
      Write-Step "SSH 隧道已建立"
    } else {
      Write-Step "SSH 隧道已存在"
    }

    Write-Host ""
    Write-Step "启动完成！"
    Write-Host "  本机访问 : $url"
    Write-Host "  公网访问 : $publicBaseUrl"
    Write-Host ""
    Start-Process $url
    Write-Host "浏览器已打开，按任意键关闭本窗口 ..."
    try { $null = $host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { }
  } else {
    Write-Host ""
    Write-Step "服务启动超时或失败，请查看日志："
    Write-Host "  输出日志 : $outLog"
    Write-Host "  错误日志 : $errLog"
    Write-Host ""
    Write-Host "---- 输出日志末尾 20 行 ----"
    if (Test-Path -LiteralPath $outLog) { Get-Content -LiteralPath $outLog -Tail 20 }
    Write-Host "---- 错误日志末尾 20 行 ----"
    if (Test-Path -LiteralPath $errLog) { Get-Content -LiteralPath $errLog -Tail 20 }
    Write-Host ""
    Wait-Key
  }
} catch {
  Write-Host ""
  Write-Step ("启动失败：" + $_.Exception.Message)
  Write-Host "日志目录：$logDirectory"
  Write-Host ""
  Wait-Key
}
