<#
.SYNOPSIS
    Local（地端）佈版：在部署用資料夾切到環境 branch → (前置指令) → docker buildx build 成 .tar → docker load + push → ssh 到主機換掉 container。

.DESCRIPTION
    由 docs/reference/release/deploy-crmapp.ps1 / deploy-crmappui.ps1 改寫成 app 呼叫用的版本（非互動、設定從 config.json 讀取）。
    app 的呼叫時機：測試 / 正式環境佈版勾 Local，確認 commit 已 merge 進環境 branch 後，
    對規劃中有設定 localDeploy 的 repository 各執行一次（app/src/main/services/localDeploy.js）。

    步驟（stdout 標記 ::step::<步驟>）：
      1. (Docker)   確認 Docker engine 有回應；沒有時啟動 Docker Desktop 並等待（最多 180 秒）
      2. (Source)   部署用資料夾（projectDir，與開發用 clone 分開）git fetch 環境 branch，
                    確認 -ExpectedCommit 已在 origin/<branch> 中，git checkout --detach origin/<branch>。
                    資料夾內未提交的本機修改（地端專用設定）會保留；與新版本衝突時 git 會拒絕切換 → 失敗（不強制覆蓋）
                    需要打包 Agent UI 時，同時 fetch upagentDir 的 upagent 環境 branch（見下方「Agent UI」）
      3. (Env)      有設定 envFile 時，把該環境的 env 檔複製到 projectDir\<envTarget>（預設 .env）
                    例如 crmapp → .env；crmappui → deploy\env-art-test（Dockerfile 以 buildArgs ENV_R1 / ENV_R2 挑 deploy\ 下的檔案）
         (PreBuild) 有設定 preBuild 時在 projectDir 以 cmd /c 執行（例如 crmapp 的 armor.bat aarch64）
         (AgentUi)  需要時把 upagentDir 切到 upagent 的環境 branch 並打包 Agent UI
      4. (Build)    docker buildx build --platform <platform> [--build-arg K=V …] -t <pushRegistry>/<appName>:<tag>
                    --output type=docker,dest=<tar>，tar = data\local_deploy\<Repo>\<appName>_<tag>.tar
                    （先寫 .partial，成功才改名，失敗不會留下不完整的 tar）
      5. (Push)     docker load -i <tar> → docker push <pushRegistry>/<appName>:<tag>
      6. (Deploy)   ssh <remoteHost>：docker pull → docker rm -f <appName> → docker run -d … → docker ps
                    （先 pull 再換 container，縮短停機時間；ssh 以 BatchMode 執行，需已設定金鑰登入）

    tag 含 commit，所以 Push / Deploy 失敗後重試時，同一個 commit 的 tar 已存在就略過 PreBuild / Build
    （-Rebuild 強制重新 build，例如改了部署用資料夾的本機設定或 buildArgs）。
    每個 repository 只保留最新的 $KeepTars 個 tar。

    設定讀取 data\config.json 的 localDeploy.repos.<Repo>，<test|prod> 子物件的欄位覆蓋外層同名欄位：
      projectDir     部署用資料夾（git clone，必填）
      appName        image / container 名稱（預設 = Repo）
      platform       docker buildx --platform（預設 linux/arm64）
      preBuild       build 前在 projectDir 執行的指令（cmd /c，選填）
      pushRegistry   本機 push 用的 registry（例如 192.168.1.139:5000，必填）
      pullRegistry   遠端主機 pull 用的 registry（預設 localhost:5000）
      remoteHost     ssh 目標（例如 admin@192.168.1.232，必填）
      network        docker network（選填）
      hostPort / appPort   -p <hostPort>:<appPort>（必填）
      buildArgs      { K: V } → --build-arg K=V
      runEnv         { K: V } → docker run -e K=V
      envFile        build 前複製到 projectDir 的 env 檔（通常放在 <test|prod> 子物件）；
                     相對路徑以 data\local_deploy_env\ 為準（例如 "crmapp.test.env"），也可寫絕對路徑
      envTarget      envFile 要複製到 projectDir 內的哪個相對路徑（預設 .env；不可為絕對路徑或含 ..）
      upagentDir     upagent 的部署用資料夾（git clone，不可與開發用 clone 相同）；env 檔要求打包 Agent UI 時必填
    image tag = <Environment>-<deploy 的 commit 前 10 碼>（例如 test-1a2b3c4d5e）；
    有 envFile 時再加 8 碼雜湊（env 檔內容 + envTarget，例如 test-1a2b3c4d5e-0f1e2d3c），改了 env 檔或 envTarget 就不會沿用舊的 tar；
    有打包 Agent UI 時雜湊也包含 upagent 的 commit 與 Agent UI 路徑（upagent 有新版本就會重新 build）。

    Agent UI（crmappui 的 UpAgent Web，流程與 crmappui 的 deploy/azure-pipelines.yml 相同）：
      讀 buildArgs 的 ENV_R1 指定的 deploy\<ENV_R1> 中的 VUE_APP_AGENT_UI_URL：
        沒設定 / 完整網址            → 不打包
        /agent-ui/<版本>/agent-ui.js → 把 upagentDir 切到 upagent 的環境 branch（repos 中 upagent 的 testBranch；
                                       正式與客戶環境為 prodBranch），打包到 projectDir\agent-ui\<版本>
      版本寫 __VERSION__ 時用 upagent package.json 的 version；填好版本的 env 檔另存為 deploy\<ENV_R1>.agent-ui 給 build 使用，
      不修改原本的 env 檔。build 結束後（成功或失敗）刪除這個暫存 env 檔與打包產物，image 只會包含這次的版本。

    客戶環境（-Environment customer -Customer <key> -CustomerTarget <saas|local>，手動佈版選「客戶環境」）：
      只 build image tar 交給客戶，不 push、不 ssh。
      設定 = localDeploy.repos.<Repo> 外層（projectDir / appName / platform / preBuild / buildArgs …，不含 test / prod 子物件）
             被 customerDeploy.<saas|local>.<Customer>.repos.<Repo> 覆蓋；envFile / envTarget 只讀客戶的設定。
      Source：-Branch 為正式環境 branch，-ExpectedCommit 必填且必須已在 origin/<Branch> 中，切到該 commit（不是 branch 最新）。
      Env：有 envFile → 複製到 envTarget；SaaS 客戶沒有 envFile → build 時移除 envTarget（預設 .env，讓 image 套用客戶環境的變數）；
           Local 客戶必須有 envFile。build 完成（或失敗）後還原部署用資料夾中原本的 envTarget。
      tar = data\customer_build\<saas|local>\<Customer>\<Repo>\<appName>_<tag>.tar，tag = <Customer>-<commit 前 10 碼>-<env 雜湊>。

    慣例（見 shell/CLAUDE.md）：進度寫 stdout（docker / git 的進度在 stderr，app 也會即時顯示），
    結果 JSON 寫到 -Out，失敗時 ::error:: 標記 + stderr + exit 1。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File shell\Deploy-Local.ps1 -Repo crmapp -Environment test -Branch release_peach -ExpectedCommit abc1234 -ConfigPath data\config.json
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Repo,              # data/config.json 的 repos 的 key（crmapp / crmappui …）

    [Parameter(Mandatory = $true)]
    [ValidateSet("test", "prod", "customer")]
    [string]$Environment,

    [string]$Customer,          # 客戶環境：customerDeploy.<saas|local> 的客戶 key

    [ValidateSet("", "saas", "local")]
    [string]$CustomerTarget = "",

    [Parameter(Mandatory = $true)]
    [string]$Branch,            # 環境 branch（testBranch / prodBranch；客戶環境 = prodBranch）

    [string]$ExpectedCommit,    # Confirm Commit 的 commit：必須已在 origin/<Branch> 中

    [Parameter(Mandatory = $true)]
    [string]$ConfigPath,

    [switch]$Rebuild,           # 忽略已存在的 tar，重新 build

    [string]$Out
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

. (Join-Path $PSScriptRoot 'Common.ps1')

$DockerTimeoutSec = 180
$KeepTars = 3
$dataRoot = Get-DataRoot
$tarRoot = Join-Path $dataRoot "local_deploy"
$customerTarRoot = Join-Path $dataRoot "customer_build"
$envFileRoot = Join-Path $dataRoot "local_deploy_env"   # envFile 相對路徑的基準（匯出本地資料會包含這個資料夾）

function Invoke-Native {
    <#
      執行外部指令，stdout 即時輸出；退出碼非 0 時拋出例外。
      刻意不重導 stderr（docker / git 的進度在 stderr，直接交給 app 顯示）：
      PowerShell 5.1 重導原生指令的 stderr 會轉成 ErrorRecord，在 $ErrorActionPreference = "Stop" 下會誤判為失敗。
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$Context = $FilePath
    )
    $global:LASTEXITCODE = 0
    & $FilePath @Arguments | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) {
        throw "$Context 失敗（退出碼 $LASTEXITCODE），詳細錯誤請見上方輸出。"
    }
}

function Get-NativeOutput {
    <# 執行外部指令並回傳 stdout（字串陣列），不拋例外；退出碼放在 $LASTEXITCODE。stderr 丟棄。 #>
    param([Parameter(Mandatory = $true)][string]$FilePath, [string[]]$Arguments = @())
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $global:LASTEXITCODE = 0
        return @(& $FilePath @Arguments 2> $null)
    }
    finally {
        $ErrorActionPreference = $prev
    }
}

function Write-Step {
    param([string]$Step, [string]$Title)
    Write-Host "::step::$Step"
    Write-Host ""
    Write-Host "==> $Title"
}

function Get-Setting {
    <# 先找 <test|prod> 子物件，再找外層 #>
    param([string]$Name, $Default = $null, [switch]$Required)
    foreach ($obj in @($envSettings, $repoSettings)) {
        if ($obj -and $obj.PSObject.Properties[$Name] -and $null -ne $obj.$Name -and "$($obj.$Name)" -ne "") {
            return $obj.$Name
        }
    }
    if ($Required) { throw "$ConfigPath 缺少 localDeploy.repos.$Repo 的 $Name（可放在外層或 $Environment 子物件）" }
    return $Default
}

function Get-Pairs {
    <# { K: V } 物件（外層 + <test|prod> 子物件合併）→ @("K=V", …) #>
    param([string]$Name)
    $map = [ordered]@{}
    foreach ($obj in @($repoSettings, $envSettings)) {
        if ($obj -and $obj.PSObject.Properties[$Name] -and $obj.$Name) {
            foreach ($p in $obj.$Name.PSObject.Properties) { $map[$p.Name] = [string]$p.Value }
        }
    }
    return @($map.Keys | ForEach-Object { "$_=$($map[$_])" })
}

function Get-ShortHash {
    <# 字串的 SHA256 前 8 碼（image tag 用） #>
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) } finally { $sha.Dispose() }
    return (-join ($bytes | ForEach-Object { $_.ToString("x2") })).Substring(0, 8)
}

function Update-RemoteBranch {
    <# 在 $Dir fetch origin/<Name>，回傳該 branch 的 commit（只更新 remote-tracking ref，不動 working tree） #>
    param([string]$Dir, [string]$Name)
    Invoke-Native -FilePath "git" -Arguments @("-C", $Dir, "fetch", "origin", "+refs/heads/${Name}:refs/remotes/origin/$Name") -Context "git fetch origin $Name（$Dir）"
    $commit = (Get-NativeOutput -FilePath "git" -Arguments @("-C", $Dir, "rev-parse", "--verify", "--quiet", "refs/remotes/origin/$Name^{commit}")) | Select-Object -First 1
    if ($LASTEXITCODE -ne 0 -or -not $commit) { throw "$Dir 找不到 origin/$Name" }
    return $commit
}

function Get-AgentUiPath {
    <# env 檔的 VUE_APP_AGENT_UI_URL → /agent-ui/<版本>；沒設定或不是由這個 image 提供（完整網址）時回傳空字串 #>
    param([string]$Path)
    $line = [System.IO.File]::ReadAllLines($Path) | Where-Object { $_ -match '^\s*VUE_APP_AGENT_UI_URL\s*=' } | Select-Object -Last 1
    if (-not $line) { return "" }
    $url = ($line -split '=', 2)[1] -replace "[""'\s]", ''
    if ($url -notlike '/agent-ui/*') { return "" }
    if ($url -notmatch '^(/agent-ui/[0-9A-Za-z_][0-9A-Za-z_.-]*)/agent-ui\.js$') { throw "$Path 的 VUE_APP_AGENT_UI_URL 格式不正確：$url" }
    return $Matches[1]
}

function Resolve-AgentUi {
    <#
      決定這次要不要打包 Agent UI；不需要時回傳 $null。
      需要時 fetch upagent 的環境 branch，回傳 { dir, branch, commit, path = /agent-ui/<版本>, envName, envSource, envPath = env 檔原本的路徑 }
    #>
    $envName = [string]($buildArgs | Where-Object { $_ -clike 'ENV_R1=*' } | ForEach-Object { $_.Substring(7) } | Select-Object -First 1)
    if (-not $envName) { return $null }
    # envFile 會在 Env 步驟才複製過去，這裡直接讀來源
    $envRel = "deploy\$envName" -replace '/', '\'
    $envSource = if ($envFile -and $envTarget -eq $envRel) { $envFile } else { Join-Path $projectDir $envRel }
    if (-not (Test-Path -LiteralPath $envSource -PathType Leaf)) { throw "找不到 buildArgs ENV_R1 指定的 env 檔：$envSource" }
    $envPath = Get-AgentUiPath $envSource
    if (-not $envPath) {
        Write-Host "$envRel 沒有設定由 image 提供的 VUE_APP_AGENT_UI_URL，不打包 Agent UI"
        return $null
    }

    $dir = [string](Get-Setting "upagentDir" "")
    if (-not $dir) { throw "$envRel 設定了 VUE_APP_AGENT_UI_URL，但 $ConfigPath 的 localDeploy.repos.$Repo 缺少 upagentDir" }
    if (-not (Test-Path -LiteralPath (Join-Path $dir ".git"))) { throw "upagentDir 不是 git repository：$dir" }
    $upagent = @($config.repos) | Where-Object { $_.key -eq "upagent" } | Select-Object -First 1
    if ($upagent.path -and [System.IO.Path]::GetFullPath($upagent.path).TrimEnd('\') -eq [System.IO.Path]::GetFullPath($dir).TrimEnd('\')) {
        throw "upagentDir 不可與 upagent 的開發用 clone 相同：$dir"
    }
    $field = if ($Environment -eq "test") { "testBranch" } else { "prodBranch" }
    $upBranch = [string]$upagent.$field
    if (-not $upBranch) { throw "$ConfigPath 的 repos 中 upagent 尚未設定 $field" }
    # 舊版 crmappui 的 Dockerfile 不會把 agent-ui 放進 image
    if (-not (Select-String -LiteralPath (Join-Path $projectDir "Dockerfile") -Pattern '^\s*COPY\s+agent-ui/' -Quiet)) {
        throw "$envRel 設定了 VUE_APP_AGENT_UI_URL，但 $Repo 這個版本的 Dockerfile 沒有 COPY agent-ui/"
    }

    $commit = Update-RemoteBranch $dir $upBranch
    Get-NativeOutput -FilePath "git" -Arguments @("-C", $dir, "cat-file", "-e", "${commit}:scripts/build-agent-ui.js") | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "upagent 的 origin/$upBranch 沒有 scripts/build-agent-ui.js，無法打包 Agent UI" }
    $path = $envPath
    if ($envPath -ceq "/agent-ui/__VERSION__") {
        $version = [string](((Get-NativeOutput -FilePath "git" -Arguments @("-C", $dir, "show", "${commit}:package.json")) -join "`n" | ConvertFrom-Json).version)
        if ($version -notmatch '^[0-9A-Za-z][0-9A-Za-z.-]*$') { throw "upagent package.json 的 version 不正確：$version" }
        $path = "/agent-ui/$version"
    }
    Write-Host "Agent UI：$path（upagent $($commit.Substring(0, 10))，origin/$upBranch）"
    return [pscustomobject]@{ dir = $dir; branch = $upBranch; commit = $commit; path = $path; envName = $envName; envSource = $envSource; envPath = $envPath }
}

function Test-DockerReady {
    Get-NativeOutput -FilePath "docker" -Arguments @("info", "--format", "{{.ServerVersion}}") | Out-Null
    return ($LASTEXITCODE -eq 0)
}

try {
    if ($Repo -notmatch '^[A-Za-z0-9_.-]+$') { throw "Repo 名稱不正確：$Repo" }
    if ($ExpectedCommit -and $ExpectedCommit -notmatch '^[0-9a-fA-F]{4,40}$') { throw "ExpectedCommit 格式不正確：$ExpectedCommit" }

    $isCustomer = $Environment -eq "customer"
    if ($isCustomer) {
        if ($Customer -notmatch '^[A-Za-z0-9_.-]+$') { throw "客戶 key 不正確：$Customer" }
        if (-not $CustomerTarget) { throw "客戶環境需要 -CustomerTarget saas|local" }
        if (-not $ExpectedCommit) { throw "客戶環境需要 -ExpectedCommit" }
    }

    # ---- 讀取設定 ----
    if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "找不到設定檔 $ConfigPath" }
    $config = [System.IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json
    $repoSettings = $null
    if ($config.localDeploy -and $config.localDeploy.repos -and $config.localDeploy.repos.PSObject.Properties[$Repo]) {
        $repoSettings = $config.localDeploy.repos.$Repo
    }
    $envSettings = $null
    if ($isCustomer) {
        # 客戶設定覆蓋 localDeploy.repos.<Repo> 外層（Get-Setting 只讀具名欄位，不會用到 test / prod 子物件）
        $settingsPath = "customerDeploy.$CustomerTarget.$Customer.repos.$Repo"
        $customerSettings = $null
        if ($config.customerDeploy -and $config.customerDeploy.PSObject.Properties[$CustomerTarget]) {
            $targetSection = $config.customerDeploy.$CustomerTarget
            if ($targetSection -and $targetSection.PSObject.Properties[$Customer]) { $customerSettings = $targetSection.$Customer }
        }
        if (-not $customerSettings) { throw "$ConfigPath 尚未設定 customerDeploy.$CustomerTarget.$Customer" }
        if ($customerSettings.repos -and $customerSettings.repos.PSObject.Properties[$Repo]) { $envSettings = $customerSettings.repos.$Repo }
        if (-not $envSettings) { throw "$ConfigPath 尚未設定 $settingsPath" }
        $customerLabel = if ($customerSettings.label) { [string]$customerSettings.label } else { $Customer }
    } else {
        $settingsPath = "localDeploy.repos.$Repo"
        if (-not $repoSettings) { throw "$ConfigPath 尚未設定 localDeploy.repos.$Repo" }
        if ($repoSettings.PSObject.Properties[$Environment]) { $envSettings = $repoSettings.$Environment }
        if (-not $envSettings) { throw "$ConfigPath 尚未設定 localDeploy.repos.$Repo.$Environment" }
    }

    $projectDir   = [string](Get-Setting "projectDir" -Required)
    $appName      = [string](Get-Setting "appName" $Repo)
    $platform     = [string](Get-Setting "platform" "linux/arm64")
    $preBuild     = [string](Get-Setting "preBuild" "")
    $buildArgs    = Get-Pairs "buildArgs"
    if ($isCustomer) {
        # 客戶環境只 build，不 push / ssh；env 檔只用客戶自己的設定
        $envFile   = [string]$envSettings.envFile
        $envTarget = if ($envSettings.envTarget) { [string]$envSettings.envTarget } else { ".env" }
        $removeEnv = (-not $envFile) -and $CustomerTarget -eq "saas"
        if (-not $envFile -and -not $removeEnv) { throw "$settingsPath 缺少 envFile（Local 客戶環境需要 env 檔）" }
    } else {
        $pushRegistry = [string](Get-Setting "pushRegistry" -Required)
        $pullRegistry = [string](Get-Setting "pullRegistry" "localhost:5000")
        $remoteHost   = [string](Get-Setting "remoteHost" -Required)
        $network      = [string](Get-Setting "network" "")
        $hostPort     = [string](Get-Setting "hostPort" -Required)
        $appPort      = [string](Get-Setting "appPort" -Required)
        $runEnv       = Get-Pairs "runEnv"
        $envFile      = [string](Get-Setting "envFile" "")
        $envTarget    = [string](Get-Setting "envTarget" ".env")
        $removeEnv    = $false
    }
    $envHash      = ""
    if ($envFile -or $removeEnv) {
        # envTarget 只能是 projectDir 內的相對路徑
        $envTarget = $envTarget -replace '/', '\'
        if ([System.IO.Path]::IsPathRooted($envTarget) -or ($envTarget -split '\\' | Where-Object { $_ -eq '..' }) -or $envTarget -notmatch '^[A-Za-z0-9_.\\-]+$') {
            throw "$settingsPath 的 envTarget 必須是部署用資料夾內的相對路徑：$envTarget"
        }
        if ($envFile) {
            if (-not [System.IO.Path]::IsPathRooted($envFile)) { $envFile = Join-Path $envFileRoot $envFile }
            if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) { throw "找不到 $settingsPath 的 envFile：$envFile" }
            $envFile = (Resolve-Path -LiteralPath $envFile).ProviderPath
            $fileHash = (Get-FileHash -LiteralPath $envFile -Algorithm SHA256).Hash
        } else {
            $fileHash = "remove"   # 移除 envTarget 的 build 與有 env 檔的 build 用不同的 tag
        }
        $envHash = Get-ShortHash "$($envTarget.ToLowerInvariant())`n$fileHash"
    }

    if ($isCustomer) {
        # 客戶環境的 appName 也是 tar 檔名的一部分
        if ($appName -notmatch '^[A-Za-z0-9_.-]+$') { throw "$settingsPath 的 appName 含有不允許的字元：$appName" }
    } else {
        # 會組進遠端 shell 指令的值，只允許安全字元
        foreach ($pair in @(@("appName", $appName), @("pullRegistry", $pullRegistry), @("network", $network), @("hostPort", $hostPort), @("appPort", $appPort))) {
            if ($pair[1] -notmatch '^[A-Za-z0-9_.:/-]*$') { throw "localDeploy.repos.$Repo 的 $($pair[0]) 含有不允許的字元：$($pair[1])" }
        }
        foreach ($kv in $runEnv) {
            if ($kv -notmatch '^[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9_.:/@%+,-]*$') { throw "localDeploy.repos.$Repo 的 runEnv 含有不允許的字元：$kv" }
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $projectDir ".git"))) { throw "部署用資料夾不是 git repository：$projectDir" }

    if ($isCustomer) {
        $label = "客戶環境 $customerLabel（$(@{ saas = 'SaaS'; local = 'Local' }[$CustomerTarget])）"
        Write-Host "客戶環境打包：$Repo → $label（只 build image tar）"
    } else {
        $label = @{ test = "測試環境"; prod = "正式環境" }[$Environment]
        Write-Host "Local 佈版：$Repo → $label（$remoteHost，port $hostPort）"
    }

    # ---- 1. Docker ----
    Write-Step "Docker" "確認 Docker engine"
    if (Test-DockerReady) {
        Write-Host "Docker engine 已啟動"
    } else {
        $candidates = @(
            [string]$config.localDeploy.dockerDesktop,
            (Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"),
            (Join-Path $env:LOCALAPPDATA "Programs\DockerDesktop\Docker Desktop.exe")
        ) | Where-Object { $_ }
        $exe = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $exe) { throw "Docker engine 沒有回應，也找不到 Docker Desktop（可在 $ConfigPath 的 localDeploy.dockerDesktop 指定路徑）" }
        Write-Host "啟動 Docker Desktop：$exe"
        Start-Process -FilePath $exe
        $elapsed = 0
        while ($true) {
            Start-Sleep -Seconds 5
            $elapsed += 5
            if (Test-DockerReady) { Write-Host "Docker engine 已就緒（$elapsed 秒）"; break }
            if ($elapsed -ge $DockerTimeoutSec) { throw "Docker Desktop 在 $DockerTimeoutSec 秒內沒有就緒" }
            Write-Host "  等待 Docker engine…（$elapsed 秒）"
        }
    }

    # ---- 2. Source ----
    Write-Step "Source" "部署用資料夾切到 origin/$Branch（$projectDir）"
    Set-Location -LiteralPath $projectDir
    $target = Update-RemoteBranch $projectDir $Branch
    if ($ExpectedCommit) {
        $expected = (Get-NativeOutput -FilePath "git" -Arguments @("rev-parse", "--verify", "--quiet", "$ExpectedCommit^{commit}")) | Select-Object -First 1
        if ($LASTEXITCODE -ne 0 -or -not $expected) { throw "部署用資料夾找不到 commit $ExpectedCommit" }
        Get-NativeOutput -FilePath "git" -Arguments @("merge-base", "--is-ancestor", $expected, $target) | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "commit $ExpectedCommit 不在 origin/$Branch 中" }
    }
    $dirty = Get-NativeOutput -FilePath "git" -Arguments @("status", "--porcelain", "--untracked-files=no")
    if ($dirty) {
        Write-Host "保留部署用資料夾的本機修改："
        $dirty | ForEach-Object { Write-Host "  $_" }
    }
    # 客戶環境切到指定的 commit（預設是正式環境 branch 最新），其他環境切到環境 branch 最新
    if ($isCustomer) { $target = $expected }
    # 不加 --force：本機修改與新版本衝突時 git 會拒絕，不會覆蓋
    Invoke-Native -FilePath "git" -Arguments @("checkout", "--detach", $target) -Context "git checkout $(if ($isCustomer) { $ExpectedCommit } else { "origin/$Branch" })（若是本機修改衝突，請手動處理 $projectDir）"
    $short = $target.Substring(0, 10)
    Write-Host "目前版本：$short（$(if ($isCustomer) { "在 origin/$Branch 中" } else { "origin/$Branch" })）"

    $agentUi = Resolve-AgentUi
    # 併入同一段雜湊，tag 格式不變（customerImages.js 會解析）
    if ($agentUi) { $envHash = Get-ShortHash "$envHash`n$($agentUi.path)`n$($agentUi.commit)" }

    # docker tag 只能小寫
    # 客戶環境 tar 的檔名格式也被 app 的「查看客戶發佈版本」解析（main/services/customerImages.js），改格式時要一起改
    $tag = if ($isCustomer) { "$Customer-$short".ToLowerInvariant() } else { "$Environment-$short" }
    if ($envHash) { $tag += "-$envHash" }
    # tar 內的 image 名稱不含 registry：改了 pushRegistry 也能沿用已 build 的 tar
    $localImage = "${appName}:$tag"
    if ($isCustomer) {
        $tarDir = Join-Path (Join-Path (Join-Path $customerTarRoot $CustomerTarget) $Customer) $Repo
    } else {
        $pushImage = "$pushRegistry/$localImage"
        $pullImage = "$pullRegistry/$localImage"
        $tarDir = Join-Path $tarRoot $Repo
    }
    $tarPath = Join-Path $tarDir "${appName}_$tag.tar"

    if ((Test-Path -LiteralPath $tarPath) -and -not $Rebuild) {
        Write-Host ""
        Write-Host "已有此版本的 image tar，略過前置指令與 build：$tarPath"
    } else {
      # 客戶環境：build 後（成功或失敗）還原部署用資料夾原本的 envTarget，不影響之後的測試 / 正式環境 Local 佈版
      $envBackup = $null
      $envRestore = $false
      $agentUiTemp = @()   # 打包 Agent UI 產生的檔案 / 資料夾，build 後刪除
      try {
        # ---- 3. Env ----
        if ($envFile -or $removeEnv) {
            $envDest = Join-Path $projectDir $envTarget
            if ($isCustomer -and $envFile -ne $envDest) {
                $envRestore = $true
                if (Test-Path -LiteralPath $envDest -PathType Leaf) {
                    $envBackup = [System.IO.Path]::GetTempFileName()
                    Copy-Item -LiteralPath $envDest -Destination $envBackup -Force
                }
            }
            if ($removeEnv) {
                Write-Step "Env" "SaaS 客戶環境：build 時移除 $envDest（套用客戶環境的變數）"
                Remove-Item -LiteralPath $envDest -Force -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $envDest) { throw "無法移除 $envDest" }
            } else {
                Write-Step "Env" "使用$label 的 env 檔：$envFile → $envDest"
                if ($envFile -ne $envDest) {   # envFile 就是目標檔時不用複製
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $envDest) | Out-Null
                    Copy-Item -LiteralPath $envFile -Destination $envDest -Force
                }
            }
        }

        # ---- 3. PreBuild ----
        if ($preBuild) {
            Write-Step "PreBuild" "執行前置指令：$preBuild"
            Invoke-Native -FilePath "cmd.exe" -Arguments @("/d", "/c", $preBuild) -Context "前置指令 $preBuild"
        }

        # ---- 3. AgentUi ----
        if ($agentUi) {
            Write-Step "AgentUi" "打包 Agent UI：$($agentUi.dir) 切到 origin/$($agentUi.branch)"
            if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw "找不到 node，請先安裝 Node.js 並加入 PATH" }
            # 不加 --force：本機修改與新版本衝突時 git 會拒絕，不會覆蓋
            Invoke-Native -FilePath "git" -Arguments @("-C", $agentUi.dir, "checkout", "--detach", $agentUi.commit) -Context "git checkout origin/$($agentUi.branch)（若是本機修改衝突，請手動處理 $($agentUi.dir)）"
            $agentUiOut = Join-Path $projectDir ($agentUi.path.TrimStart('/') -replace '/', '\')
            $agentUiTemp += $agentUiOut
            # 只用 Node 內建模組，不需要在 upagentDir 執行 npm install
            Invoke-Native -FilePath "node" -Arguments @((Join-Path $agentUi.dir "scripts\build-agent-ui.js"), "--public-path=$($agentUi.path)/", "--out=$agentUiOut") -Context "打包 Agent UI"
            if (-not (Test-Path -LiteralPath (Join-Path $agentUiOut "agent-ui.js") -PathType Leaf)) { throw "打包後找不到 $agentUiOut\agent-ui.js" }
            if ($agentUi.path -cne $agentUi.envPath) {
                $envName = "$($agentUi.envName).agent-ui"
                $envBuild = Join-Path $projectDir "deploy\$envName"
                $agentUiTemp += $envBuild
                $text = [System.IO.File]::ReadAllText($agentUi.envSource).Replace("$($agentUi.envPath)/", "$($agentUi.path)/")
                [System.IO.File]::WriteAllText($envBuild, $text, (New-Object System.Text.UTF8Encoding $false))
                $buildArgs = @($buildArgs | ForEach-Object { if ($_ -cin @("ENV_R1=$($agentUi.envName)", "ENV_R2=$($agentUi.envName)")) { "$_.agent-ui" } else { $_ } })
            }
        }

        # ---- 4. Build ----
        Write-Step "Build" "Build $localImage → $tarPath"
        New-Item -ItemType Directory -Force -Path $tarDir | Out-Null
        $partial = "$tarPath.partial"
        Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
        $dockerArgs = @("buildx", "build", "--progress=plain", "--platform", $platform)
        foreach ($kv in $buildArgs) { $dockerArgs += @("--build-arg", $kv) }
        $dockerArgs += @("-t", $localImage, "--output", "type=docker,dest=$partial", ".")
        try {
            Invoke-Native -FilePath "docker" -Arguments $dockerArgs -Context "docker buildx build"
        } catch {
            Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
            throw
        }
        Move-Item -LiteralPath $partial -Destination $tarPath -Force
        Write-Host ("已輸出 {0}（{1:N0} MB）" -f $tarPath, ((Get-Item -LiteralPath $tarPath).Length / 1MB))
      }
      finally {
        foreach ($p in $agentUiTemp) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
        if ($envRestore) {
            if ($envBackup) {
                Copy-Item -LiteralPath $envBackup -Destination $envDest -Force
                Remove-Item -LiteralPath $envBackup -Force -ErrorAction SilentlyContinue
                Write-Host "已還原部署用資料夾的 $envTarget"
            } else {
                Remove-Item -LiteralPath $envDest -Force -ErrorAction SilentlyContinue
            }
        }
      }

        # 只保留最新的 $KeepTars 個 tar
        Get-ChildItem -LiteralPath $tarDir -Filter "*.tar" |
            Sort-Object LastWriteTime -Descending |
            Select-Object -Skip $KeepTars |
            ForEach-Object {
                Write-Host "刪除舊的 image tar：$($_.Name)"
                Remove-Item -LiteralPath $_.FullName -Force
            }
    }

    if ($isCustomer) {
        Write-Host ""
        Write-Host "完成：$localImage（$label）→ $tarPath"
        Write-Host "客戶載入：docker load -i $([System.IO.Path]::GetFileName($tarPath))"
        $result = [ordered]@{
            repo           = $Repo
            environment    = $Environment
            customer       = $Customer
            customerTarget = $CustomerTarget
            commit         = $target
            image          = $localImage
            tar            = $tarPath
            envFile        = $envFile
            envTarget      = $envTarget
            envRemoved     = [bool]$removeEnv
        }
        Write-Result $result
        exit 0
    }

    # ---- 5. Push ----
    Write-Step "Push" "docker load + push $pushImage"
    Invoke-Native -FilePath "docker" -Arguments @("load", "-i", $tarPath) -Context "docker load"
    Invoke-Native -FilePath "docker" -Arguments @("tag", $localImage, $pushImage) -Context "docker tag"
    Invoke-Native -FilePath "docker" -Arguments @("push", $pushImage) -Context "docker push $pushImage"

    # ---- 6. Deploy ----
    Write-Step "Deploy" "在 $remoteHost 更新 container $appName"
    $runArgs = @("docker run -d --name $appName")
    if ($network) { $runArgs += "--network $network" }
    $runArgs += "-p ${hostPort}:$appPort"
    foreach ($kv in $runEnv) { $runArgs += "-e $kv" }
    $runArgs += "--restart unless-stopped $pullImage"
    # 先 pull 再換 container，縮短停機時間；container 不存在時 docker rm -f 也不會失敗
    $remoteCmd = @(
        "docker pull $pullImage",
        "(docker rm -f $appName >/dev/null 2>&1 || true)",
        ($runArgs -join " "),
        "docker ps --filter name=^/$appName`$"
    ) -join " && "
    Invoke-Native -FilePath "ssh" -Arguments @("-o", "BatchMode=yes", "-o", "ConnectTimeout=15", $remoteHost, $remoteCmd) -Context "ssh $remoteHost"

    Write-Host ""
    Write-Host "完成：$appName（$tag）已在 $remoteHost 執行（port $hostPort）"
    $result = [ordered]@{
        repo        = $Repo
        environment = $Environment
        commit      = $target
        image       = $pushImage
        tar         = $tarPath
        envFile     = $envFile
        envTarget   = $(if ($envFile) { $envTarget } else { "" })
        remoteHost  = $remoteHost
        hostPort    = $hostPort
    }
    Write-Result $result
}
catch {
    Exit-WithError $_.Exception.Message
}
