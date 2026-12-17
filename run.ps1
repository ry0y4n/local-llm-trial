# local-llm-trial / run.ps1
#
# LM Studio で、7つのローカル LLM に架空の日本語の課題を解かせ、答えと速さを1つのファイルに残す。
# 使い方は README.md。PowerShell に次の1行を貼り付けて Enter キーを押す。
#   irm https://raw.githubusercontent.com/ry0y4n/local-llm-trial/v2/run.ps1 | iex
#
# 書き方の決まり（買ったばかりの Windows でそのまま動かすため）
# - Windows PowerShell 5.1 で動くこと。
# - Smart App Control などで PowerShell が制限モード（ConstrainedLanguage）になっていても動くこと。
#   そのため、.NET の型（[System.…]、[math] など）、クラス、Add-Type を使わない。
#   例外は、スリープを防ぐ所（Set-KeepAwake）だけ。Add-Type を試し、制限モードで使えなければ、設定を変える案内を出して先へ進む。
# - 貼り付けて実行するので、param と exit を使わない（exit は PowerShell の窓ごと閉じる）。
#   全体を1つの関数に入れて、最後にその関数を呼ぶ。
# - API に送る文字は \uXXXX に直して ASCII だけにする（5.1 の文字コードの扱いに左右されないため）。
# - CI では、次の環境変数で置き場所などを変える：
#   LLMCMP_BASE（models.json と tasks.json の置き場所。URL かフォルダ）、LLMCMP_MODELS（モデルの一覧のファイル名）、
#   LLMCMP_TASKS（解かせる課題の ID をカンマ区切り）、LLMCMP_OUT（結果を置くフォルダ）、LLMCMP_YES（1 なら確認を飛ばす）、
#   LLMCMP_MAX_OUTPUT（答えの長さの上限。CI の CPU では短くする）

function Invoke-LocalLlmCompare {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  $env:NO_COLOR = '1'

  $ScriptVersion = '2'
  $Base = 'https://raw.githubusercontent.com/ry0y4n/local-llm-trial/v2'
  if ($env:LLMCMP_BASE) { $Base = $env:LLMCMP_BASE }
  $ModelsFile = 'models.json'
  if ($env:LLMCMP_MODELS) { $ModelsFile = $env:LLMCMP_MODELS }
  $WorkDir = Join-Path $env:USERPROFILE 'local-llm-trial'
  if ($env:LLMCMP_OUT) { $WorkDir = $env:LLMCMP_OUT }
  $NoPrompt = ($env:LLMCMP_YES -eq '1')
  $Api = 'http://127.0.0.1:1234'
  $ContextLength = 32768
  # 考える段階もこの中に入る。8192 では、考えるだけで使い切って答えが空になる課題があった（2026-12-17、2モデルで1つずつ）
  $MaxOutput = 16384
  if ($env:LLMCMP_MAX_OUTPUT) { $MaxOutput = [int]$env:LLMCMP_MAX_OUTPUT }
  $Identifier = 'local-llm-trial'

  function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

  function ConvertTo-AsciiJson($Value) {
    $json = ConvertTo-Json -InputObject $Value -Depth 20 -Compress
    $chars = foreach ($ch in $json.ToCharArray()) {
      $n = [int]$ch
      if ($n -gt 126) { '\u{0:x4}' -f $n } else { [string]$ch }
    }
    -join $chars
  }

  function Invoke-Api([string]$Method, [string]$Path, $Body = $null, [int]$TimeoutSec = 60) {
    $p = @{ Uri = "$Api$Path"; Method = $Method; TimeoutSec = $TimeoutSec; UseBasicParsing = $true }
    if ($null -ne $Body) {
      $p.Body = ConvertTo-AsciiJson $Body
      $p.ContentType = 'application/json'
    }
    Invoke-RestMethod @p
  }

  function Get-ErrorText($Err) {
    $t = "$($Err.Exception.Message)"
    if ($Err.ErrorDetails -and $Err.ErrorDetails.Message) { $t = "$t $($Err.ErrorDetails.Message)" }
    $t
  }

  function Invoke-Native([string]$Exe, [string[]]$Arguments) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $lines = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
      $code = $LASTEXITCODE
    } finally {
      $ErrorActionPreference = $old
    }
    @{ code = $code; text = (($lines | Out-String).Trim()) }
  }

  function Get-RepoFile([string]$Name) {
    $dest = Join-Path $WorkDir (Split-Path -Leaf $Name)
    if ($Base -match '^https?://') {
      Invoke-WebRequest -Uri "$Base/$Name" -OutFile $dest -UseBasicParsing -TimeoutSec 120
    } else {
      Copy-Item -LiteralPath (Join-Path $Base $Name) -Destination $dest -Force
    }
    # 5.1 の ConvertFrom-Json は、配列を要素に分けずに1つの塊で返すので、ここで分ける
    $data = Get-Content -LiteralPath $dest -Raw -Encoding UTF8 | ConvertFrom-Json
    $data | ForEach-Object { $_ }
  }

  function Find-Lms {
    $cmd = Get-Command lms -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $lmHome = Join-Path $env:USERPROFILE '.lmstudio'
    $ptr = Join-Path $env:USERPROFILE '.lmstudio-home-pointer'
    if (Test-Path -LiteralPath $ptr) { $lmHome = (Get-Content -LiteralPath $ptr -Raw).Trim() }
    $exe = Join-Path (Join-Path $lmHome 'bin') 'lms.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
    $null
  }

  function Get-LlmList { @((Invoke-Api 'GET' '/api/v1/models').models | Where-Object { $_.type -eq 'llm' }) }

  function Find-ModelKey($Model, $List) {
    $q = $Model.quant.ToLower()
    $hits = @($List | Where-Object { $_.key -like "*$($Model.match)*" })
    # いま選ばれている版が目当ての bit 数なら、印（@q8_0 など）のない名前を返す。
    # LM Studio の画面から入れたモデルは variants に「名前@q8_0」を持つが、lms load はその名前を「Model not found」とする（0.4.31 で確認）
    foreach ($h in $hits) {
      if ($h.quantization -and "$($h.quantization.name)".ToLower() -eq $q) { return "$($h.key)" }
    }
    foreach ($h in $hits) {
      if ($h.variants) {
        $v = @($h.variants | Where-Object { "$_".ToLower() -like "*$q*" })
        if ($v.Count -gt 0) { return "$($v[0])" }
      }
    }
    if ($hits.Count -eq 1) { return "$($hits[0].key)" }
    $null
  }

  function Format-GB($Bytes) { '{0:N1}GB' -f ($Bytes / 1GB) }

  function Save-Json($Value, [string]$Path) {
    ConvertTo-Json -InputObject $Value -Depth 20 | Set-Content -LiteralPath $Path -Encoding UTF8
  }

  # 数時間かかるので、動いている間は PC が自動でスリープしないようにする（Windows の設定は変えない。終わるか、この画面を閉じると元に戻る）。
  # 制限モードでは Add-Type が使えないので、そのときは $false を返し、設定を変えていただくよう表示する
  function Set-KeepAwake([bool]$On) {
    try {
      if (-not ('LlmTrial.Power' -as [type])) {
        Add-Type -Namespace LlmTrial -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
      }
      $flags = if ($On) { [uint32]2147483649 } else { [uint32]2147483648 }
      return ([LlmTrial.Power]::SetThreadExecutionState($flags) -ne 0)
    } catch { return $false }
  }

  # ---------------------------------------------------------------- 準備
  # 結果は、うまくいったモデルを results\<id>.json、うまくいかなかったモデルを results\<id>.failed.json に置く。
  # 次に実行したとき、.json があるモデルは飛ばし、.failed.json だけのモデルはやり直す。
  function Get-OkFile($Model) { Join-Path $WorkDir "results\$($Model.id).json" }
  function Get-NgFile($Model) { Join-Path $WorkDir "results\$($Model.id).failed.json" }
  $ErrorLabel = @{ download = 'ダウンロードできず'; not_found = '見つからず'; load = '読み込めず'; no_answer = '答えが返らず' }

  Say ''
  Say '=== ローカル LLM の試し比べ（local-llm-trial）===' 'Cyan'
  Say "（確認用）PowerShell $($PSVersionTable.PSVersion)、$($ExecutionContext.SessionState.LanguageMode)" 'DarkGray'

  $lms = Find-Lms
  if (-not $lms) {
    Say 'LM Studio が見つかりません。LM Studio を入れて一度起動したあと、同じ1行を実行し直してください。' 'Yellow'
    return
  }
  New-Item -ItemType Directory -Force -Path (Join-Path $WorkDir 'results') | Out-Null
  $models = @(Get-RepoFile $ModelsFile)
  $tasks = @(Get-RepoFile 'tasks.json')
  if ($env:LLMCMP_TASKS) {
    $want = $env:LLMCMP_TASKS -split ','
    $tasks = @($tasks | Where-Object { $want -contains $_.id })
  }

  Say 'LM Studio のサーバーを起動しています…'
  $r = Invoke-Native $lms @('server', 'start')
  # 受け口の番号は、LM Studio なら 1234、LM Studio を開かず Bionic だけなら 1235（どちらも既定）。決め打ちせず、いま開いている番号を聞く
  $st = Invoke-Native $lms @('server', 'status', '--json', '--quiet')
  if ("$($st.text)" -match '"port"\s*:\s*(\d+)') { $Api = "http://127.0.0.1:$($Matches[1])" }
  $ready = $false
  for ($i = 0; $i -lt 60; $i++) {
    try { $null = Invoke-Api 'GET' '/api/v1/models'; $ready = $true; break } catch { Start-Sleep -Seconds 2 }
  }
  if (-not $ready) {
    Say 'LM Studio のサーバーにつながりません。LM Studio を起動したあと、同じ1行を実行し直してください。' 'Yellow'
    Say $r.text 'DarkGray'
    return
  }

  # ---------------------------------------------------------------- 確認
  $list = Get-LlmList
  $needGB = 0
  Say ''
  Say ("試すモデル（{0}つ）と課題（{1}つ）：" -f $models.Count, $tasks.Count)
  foreach ($m in $models) {
    $done = Test-Path -LiteralPath (Get-OkFile $m)
    $retry = Test-Path -LiteralPath (Get-NgFile $m)
    $have = $null -ne (Find-ModelKey $m $list)
    if ($done) { $note = '試し済み' }
    elseif ($have) { $note = 'ダウンロード済み' }
    else { $note = "これからダウンロード（約$($m.gb)GB）"; $needGB += $m.gb }
    if ($retry -and -not $done) { $note = "$note。前回うまくいかなかったので、やり直します" }
    Say ("  - {0}：{1}" -f $m.name, $note)
  }
  $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
  $freeGB = $disk.FreeSpace / 1GB
  Say ''
  Say ("ダウンロードする量：約{0:N0}GB（C ドライブの空き：約{1:N0}GB）" -f $needGB, $freeGB)
  if ($needGB -gt ($freeGB - 20)) {
    Say ("C ドライブの空きが、あと約{0:N0}GB 足りません。この画面の写真を、LINE でお送りください。" -f ($needGB + 20 - $freeGB)) 'Yellow'
    return
  }
  Say 'ダウンロードと試し比べに、合わせて数時間かかります。終わるまで、この画面は閉じないでください（小さくしておくのは構いません）。'
  Say '途中で止まったときは、同じ1行をもう一度実行すると、続きから始まります。'
  Say 'LM Studio で開いている（読み込んである）モデルがあれば、閉じてから始めます。'
  if (-not $NoPrompt) { $null = Read-Host '始めてよければ Enter キーを、やめるときは Ctrl キーを押しながら C キーを押してください' }

  if (Set-KeepAwake $true) {
    Say '終わるまで、この PC が自動でスリープしないようにしました。電源につないだまま、ふたは閉じないでください。' 'DarkGray'
  } else {
    Say 'この PC が途中でスリープすると止まります。Windows の「設定」の「電源」で、スリープするまでの時間を「なし」にしてください。' 'Yellow'
  }

  # ---------------------------------------------------------------- ダウンロード
  $failedDownload = @{}
  foreach ($m in $models) {
    if (Test-Path -LiteralPath (Get-OkFile $m)) { continue }
    if ($null -ne (Find-ModelKey $m (Get-LlmList))) { continue }
    Say ''
    Say "[$($m.name)] ダウンロードを始めます（約$($m.gb)GB）" 'Cyan'
    try {
      $job = Invoke-Api 'POST' '/api/v1/models/download' @{ model = $m.url; quantization = $m.quant }
      while ($job.status -eq 'downloading' -or $job.status -eq 'paused') {
        Start-Sleep -Seconds 15
        $job = Invoke-Api 'GET' "/api/v1/models/download/status/$($job.job_id)"
        if ($job.total_size_bytes) {
          $speed = if ($job.bytes_per_second) { '（1秒に約{0:N0}MB）' -f ($job.bytes_per_second / 1MB) } else { '' }
          Say ("  {0} / {1}{2}" -f (Format-GB $job.downloaded_bytes), (Format-GB $job.total_size_bytes), $speed)
        }
      }
      if ($job.status -ne 'completed' -and $job.status -ne 'already_downloaded') { throw "status: $($job.status)" }
      Say '  ダウンロードが終わりました。' 'Green'
    } catch {
      $failedDownload[$m.id] = Get-ErrorText $_
      Say '  ダウンロードできませんでした。次のモデルに進みます。' 'Yellow'
      Say "  （$($failedDownload[$m.id])）" 'DarkGray'
    }
  }

  # ---------------------------------------------------------------- 試し比べ
  $os = Get-CimInstance Win32_OperatingSystem
  $cpu = @(Get-CimInstance Win32_Processor)[0]
  $gpus = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name)（ドライバー $($_.DriverVersion)）" })
  $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
  $smiArgs = @('--query-gpu=name,driver_version,memory.used,memory.total,utilization.gpu', '--format=csv,noheader')
  $null = Invoke-Native $lms @('unload', '--all')

  foreach ($m in $models) {
    $okFile = Get-OkFile $m
    $ngFile = Get-NgFile $m
    if (Test-Path -LiteralPath $okFile) { continue }
    $rec = @{ id = $m.id; name = $m.name; url = $m.url; quant = $m.quant; tasks = @() }
    Say ''
    Say "[$($m.name)] 試し比べ" 'Cyan'
    if ($failedDownload.ContainsKey($m.id)) {
      $rec.error = 'download'
      $rec.detail = $failedDownload[$m.id]
      Save-Json $rec $ngFile
      continue
    }
    $list = Get-LlmList
    $key = Find-ModelKey $m $list
    $rec.key = $key
    $rec.candidates = @($list | Where-Object { $_.key -like "*$($m.match)*" })
    if (-not $key) {
      $rec.error = 'not_found'
      Say '  モデルが見つかりませんでした。次のモデルに進みます。' 'Yellow'
      Save-Json $rec $ngFile
      continue
    }
    Say '  モデルを読み込んでいます…'
    $t0 = Get-Date
    $load = Invoke-Native $lms @('load', $key, '--gpu', 'max', '--context-length', "$ContextLength", '--identifier', $Identifier, '--yes')
    $rec.load = @{ seconds = ((Get-Date) - $t0).TotalSeconds; code = $load.code; text = $load.text }
    $rec.ps = (Invoke-Native $lms @('ps', '--json')).text
    if ($smi) { $rec.nvidia_smi_loaded = (Invoke-Native $smi.Source $smiArgs).text }
    if ($load.code -ne 0) {
      $rec.error = 'load'
      Say '  読み込めませんでした。次のモデルに進みます。' 'Yellow'
      Save-Json $rec $ngFile
      $null = Invoke-Native $lms @('unload', '--all')
      continue
    }
    Say ('  読み込みました（{0:N0}秒）' -f $rec.load.seconds)
    # 考える深さ：「medium」を選べるモデルは medium にする（アプリの初めの設定と同じ）。指定しないと、API はいちばん深い設定を使うことがある
    $effort = $m.reasoning
    if (-not $effort) {
      $entry = @($list | Where-Object { $_.key -eq ("$key" -split '@')[0] })
      if ($entry.Count -gt 0 -and $entry[0].capabilities.reasoning -and (@($entry[0].capabilities.reasoning.allowed_options) -contains 'medium')) { $effort = 'medium' }
    }
    $rec.reasoning = $effort
    foreach ($t in $tasks) {
      $row = @{ id = $t.id }
      $body = @{ model = $Identifier; input = $t.prompt; max_output_tokens = $MaxOutput; store = $false }
      if ($effort) { $body.reasoning = $effort }
      $t1 = Get-Date
      try {
        $res = Invoke-Api 'POST' '/api/v1/chat' $body 7200
        $row.seconds = ((Get-Date) - $t1).TotalSeconds
        $row.answer = -join @($res.output | Where-Object { $_.type -eq 'message' } | ForEach-Object { "$($_.content)" })
        $row.reasoning = -join @($res.output | Where-Object { $_.type -eq 'reasoning' } | ForEach-Object { "$($_.content)" })
        $row.stats = $res.stats
        if ($row.answer) {
          Say ('  課題 {0}：{1:N0}秒' -f $t.id, $row.seconds)
        } else {
          Say ('  課題 {0}：{1:N0}秒（考える途中で長さの上限に届き、答えが出ませんでした）' -f $t.id, $row.seconds) 'Yellow'
        }
      } catch {
        $row.seconds = ((Get-Date) - $t1).TotalSeconds
        $row.error = Get-ErrorText $_
        Say "  課題 $($t.id)：答えが返りませんでした。次の課題に進みます。" 'Yellow'
      }
      $rec.tasks += $row
    }
    if ($smi) { $rec.nvidia_smi_after = (Invoke-Native $smi.Source $smiArgs).text }
    $null = Invoke-Native $lms @('unload', '--all')
    if (@($rec.tasks | Where-Object { $_.answer }).Count -gt 0) {
      Save-Json $rec $okFile
      if (Test-Path -LiteralPath $ngFile) { Remove-Item -LiteralPath $ngFile }
    } else {
      $rec.error = 'no_answer'
      Save-Json $rec $ngFile
    }
    Start-Sleep -Seconds 5
  }

  # ---------------------------------------------------------------- まとめ
  $all = @()
  foreach ($m in $models) {
    $f = Get-OkFile $m
    if (-not (Test-Path -LiteralPath $f)) { $f = Get-NgFile $m }
    if (Test-Path -LiteralPath $f) { $all += (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json) }
  }
  $result = @{
    script_version = $ScriptVersion
    finished = (Get-Date -Format 'yyyy-MM-ddTHH:mm:sszzz')
    powershell = "$($PSVersionTable.PSVersion)"
    language_mode = "$($ExecutionContext.SessionState.LanguageMode)"
    os = "$($os.Caption) $($os.Version) $($os.OSArchitecture)"
    ram_gb = [int]($os.TotalVisibleMemorySize / 1MB)
    cpu = "$($cpu.Name)"
    gpus = $gpus
    lms_version = (Invoke-Native $lms @('version')).text
    runtimes = (Invoke-Native $lms @('runtime', 'ls')).text
    context_length = $ContextLength
    task_ids = @($tasks | ForEach-Object { $_.id })
    max_output_tokens = $MaxOutput
    models = $all
  }
  $null = Invoke-Native $lms @('server', 'stop')
  $null = Set-KeepAwake $false
  $resultFile = Join-Path $WorkDir ("result-{0}.json" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
  Save-Json $result $resultFile

  Say ''
  Say '=== 終わりました ===' 'Green'
  foreach ($x in $all) {
    $ok = @($x.tasks | Where-Object { $_.answer }).Count
    $err = if ($x.error) { "（$($ErrorLabel[$x.error])）" } else { '' }
    Say ("  {0}：答えが返った課題 {1}/{2}{3}" -f $x.name, $ok, $tasks.Count, $err)
  }
  Say ''
  Say '次のファイルを、LINE でお送りください。' 'Cyan'
  Say "  $resultFile" 'Cyan'
  if (-not $NoPrompt) { Start-Process explorer.exe -ArgumentList "/select,`"$resultFile`"" }
}

try {
  Invoke-LocalLlmCompare
} catch {
  Write-Host ''
  Write-Host '途中で止まりました。同じ1行をもう一度実行すると、続きから始まります。' -ForegroundColor Yellow
  Write-Host 'もう一度止まったときは、この画面の写真を、LINE でお送りください。' -ForegroundColor Yellow
  Write-Host "（$($_.Exception.Message)）" -ForegroundColor DarkGray
}
