# CI only: for each model in models.json, ask LM Studio (llmster) to start the download
# and check that the size it is about to download matches the Q8_0 file (plus an optional
# vision adapter). Stops the daemon and deletes the partial files after each model.
$ErrorActionPreference = 'Stop'
$api = 'http://127.0.0.1:1234'
$models = Get-Content (Join-Path $PSScriptRoot '..\models.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$modelsDir = Join-Path $HOME '.lmstudio\models'
$bad = @()

function Wait-Server {
  for ($i = 0; $i -lt 60; $i++) {
    try { $null = Invoke-RestMethod "$api/api/v1/models" -TimeoutSec 5; return } catch { Start-Sleep 2 }
  }
  throw 'server not ready'
}

foreach ($m in $models) {
  lms daemon up | Out-Host
  lms server start | Out-Host
  Wait-Server
  $body = @{ model = $m.url; quantization = $m.quant } | ConvertTo-Json
  $job = Invoke-RestMethod -Method Post "$api/api/v1/models/download" -ContentType 'application/json' -Body $body
  for ($i = 0; $i -lt 15 -and $job.job_id -and -not $job.total_size_bytes; $i++) {
    Start-Sleep 2
    $job = Invoke-RestMethod "$api/api/v1/models/download/status/$($job.job_id)"
  }
  $gb = if ($job.total_size_bytes) { $job.total_size_bytes / 1e9 } else { 0 }
  $line = '{0}: status={1} total={2:N2} GB expected={3} GB' -f $m.name, $job.status, $gb, $m.gb
  $line
  $job | ConvertTo-Json -Depth 5
  if ($gb -lt ($m.gb - 0.2) -or $gb -gt ($m.gb + 4.5)) { $bad += $line }
  "| $($m.name) | $($job.status) | $('{0:N2}' -f $gb) | $($m.gb) |" | Out-File -Append -Encoding utf8 $env:GITHUB_STEP_SUMMARY
  lms daemon down | Out-Host
  Start-Sleep 3
  if (Test-Path $modelsDir) { Remove-Item (Join-Path $modelsDir '*') -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($bad.Count -gt 0) { throw ("size mismatch:`n" + ($bad -join "`n")) }
