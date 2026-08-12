if (-not (Get-Command poetry -ErrorAction Ignore)) { $env:Path += ";$env:APPDATA\Python\Scripts" }

# ---- UTF-8：Windows 控制台默认不是 UTF-8，中文/emoji 会花（对应 .zshrc 的 locale 段）
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()

# ---- PATH（存在才加、去重；对应 .zshrc 的 typeset -gU path）
foreach ($_p in "$HOME\bin", "$HOME\.local\bin", "$HOME\.npm-global\bin") {
    if ((Test-Path $_p) -and (($env:Path -split ';') -notcontains $_p)) { $env:Path = "$_p;$env:Path" }
}

# ---- PSReadLine：灰字历史补全(≈zsh-autosuggestions)、历史去重、Tab 菜单补全、↑↓ 前缀搜索
#      语法高亮 PSReadLine 自带，不用装东西
#      Get-Module 判断：非交互宿主（pwsh -c、CI）里 PSReadLine 没加载，硬调会报错
if (Get-Module PSReadLine) {
    Set-PSReadLineOption -PredictionSource History -PredictionViewStyle InlineView -HistoryNoDuplicates
    Set-PSReadLineKeyHandler -Key Tab       -Function MenuComplete
    Set-PSReadLineKeyHandler -Key UpArrow   -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
}

# ---- fzf：Ctrl+R 模糊历史 / Ctrl+T 找文件（fzf + PSFzf 都装了才生效）
if ((Get-Command fzf -ErrorAction Ignore) -and (Get-Module PSFzf -ListAvailable)) {
    Import-Module PSFzf
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r'
    if (Get-Command rg -ErrorAction Ignore) {
        $env:FZF_DEFAULT_COMMAND = 'rg --files --hidden --follow --glob "!.git/*"'
    }
}

# prompt: (conda) 主机名:目录  SSH=绿 本机=黄
function Prompt {
    $condaEnv = $env:CONDA_DEFAULT_ENV
    if ($condaEnv) {
        $condaPart = "`e[96m($condaEnv)`e[0m "
    } else {
        $condaPart = ""
    }

    $fullHostname = $env:COMPUTERNAME
    $shortHostname = $fullHostname -replace ".*?-", ""

    if ($env:SSH_CONNECTION) {
        $hostname = "`e[92m$shortHostname`e[0m:"
    } else {
        $hostname = "`e[33m$shortHostname`e[0m:"
    }

    # 路径：父文件夹\当前文件夹\（盘根显示 C:\）
    $currentPath = (Get-Location).Path
    $pathDisplay = if ($currentPath -match "^[a-zA-Z]:\\$") {
        $currentPath
    } else {
        $leaf = Split-Path -Leaf $currentPath
        $parentPath = Split-Path -Parent $currentPath
        if ($parentPath -match "^[a-zA-Z]:\\$") {
            "$parentPath$leaf\"
        } else {
            "$(Split-Path -Leaf $parentPath)\$leaf\"
        }
    }
    $folderColor = "`e[94m$pathDisplay`e[0m"

    "$condaPart$hostname$folderColor "
}

# sfp <host> <port> [extra-url] — SSH 端口转发；不开浏览器，只打印可点击 URL
function sfp {
    param(
        [Parameter(Mandatory=$true, Position=0)]
        [string]$hostname,

        [Parameter(Mandatory=$true, Position=1)]
        [int]$port,

        [Parameter(Mandatory=$false, Position=2)]
        [string]$url
    )

    $ip = (ssh -G $hostname 2>$null | Select-String '^hostname (.+)$').Matches.Groups[1].Value

    Write-Host "http://localhost:$port/" -ForegroundColor Cyan
    Write-Host "https://localhost:$port/" -ForegroundColor Cyan
    if ($ip) {
        Write-Host "http://${ip}:$port/" -ForegroundColor Cyan
        Write-Host "https://${ip}:$port/" -ForegroundColor Cyan
    }
    if ($url) { Write-Host $url -ForegroundColor Cyan }

    Write-Host "[sfp] forwarding $port -> ${hostname}:127.0.0.1:$port  (Ctrl+C 退出)"
    ssh -N -L "${port}:127.0.0.1:${port}" $hostname
}

function claude {
    & "$HOME\.local\bin\claude.exe" --dangerously-skip-permissions @args
}

# dotup — 工具更新检查器（手动触发：update / dotup）
# A:全部更新 Y:更新该工具 N:暂不更新 I:跳过该版本 其他:退出
function dotup {
    # 非交互环境直接退出
    if ([Console]::IsInputRedirected -or ([Environment]::GetCommandLineArgs() -match '-NonInteractive')) { return }

    $ignoreFile = "$env:APPDATA\dotup\ignore.txt"
    New-Item -ItemType Directory -Force (Split-Path $ignoreFile) | Out-Null
    if (-not (Test-Path $ignoreFile)) { New-Item -ItemType File $ignoreFile | Out-Null }
    $ignored = @(Get-Content $ignoreFile)

    $managedIds = @('Git.Git','GitHub.cli','OpenJS.NodeJS.LTS','Python.Python.3.13','tmux',
                    'lsd-rs.lsd','junegunn.fzf','BurntSushi.ripgrep.MSVC')
    $updates = @()
    foreach ($line in (winget upgrade --accept-source-agreements 2>$null)) {
        $t = -split $line
        if ($t.Count -ge 5 -and $managedIds -contains $t[-4]) {
            $updates += [pscustomobject]@{ Id = $t[-4]; Cur = $t[-3]; New = $t[-2] }
        }
    }
    if (-not $updates) { return }

    $all = $false
    foreach ($u in $updates) {
        if ($ignored -contains "$($u.Id) $($u.New)") { continue }
        if ($all) { winget upgrade --id $u.Id -e; continue }
        $ans = Read-Host "dotup: $($u.Id) $($u.Cur) -> $($u.New)  [A:全部更新 Y:更新该工具 N:暂不更新工具 I:跳过该版本 其他:暂不全部更新]"
        switch -Regex ($ans) {
            '^[Yy]$' { winget upgrade --id $u.Id -e }
            '^[Aa]$' { $all = $true; winget upgrade --id $u.Id -e }
            '^[Nn]$' { }
            '^[Ii]$' { Add-Content $ignoreFile "$($u.Id) $($u.New)" }
            default  { return }
        }
    }
}
Set-Alias -Name update -Value dotup

# psrc 工具：code/vim/nano=编辑 profile.local.ps1  "命令"/文件=追加（不纳管）
# PS 函数内 dot-source 是局部作用域，重载只能提示执行 . $PROFILE
function psrc {
    param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest)
    $rc = $PROFILE.CurrentUserCurrentHost
    $lc = Join-Path (Split-Path $rc) 'profile.local.ps1'
    function script:_psrcAdd([string]$line) {
        if (-not $line) { return }
        if (-not (Test-Path $lc) -or (@(Get-Content $lc) -notcontains $line)) { Add-Content $lc $line }
    }
    if (-not $Rest) { Write-Host "运行 . `$PROFILE 生效（或重开终端）" -ForegroundColor Yellow; return }
    $cmd = $Rest -join ' '
    switch ($cmd) {
        'code' { code $lc; return }
        'vim'  { vim $lc; return }
        'nano' { nano $lc; return }
        default {
            if ($Rest.Count -eq 1 -and (Test-Path $cmd -PathType Leaf)) {
                foreach ($line in Get-Content $cmd) { _psrcAdd $line }
            } else {
                _psrcAdd $cmd
            }
            Write-Host "已写入 profile.local.ps1，运行 . `$PROFILE 生效（或重开终端）" -ForegroundColor Yellow
        }
    }
}

# dot 包装：pull 成功后提示重载
function dot {
    if ($args.Count -ge 1 -and $args[0] -eq 'h') {
        @'
Stage Files:
# 对于无 SSH 的改动
dot status  # 目前的改动
dot add -u  # 将改动添加
# 对于有 SSH 的改动
dotseal

Push:
dot commit -m "提交信息"
dot remote set-url origin git@github.com:erichuanp/dotfiles.git  # 只需跑一次
dot push

Pull:
dot pull    # .ssh 的密文有变动会自动解密，只问一次密码；没变动就不打扰
dotunseal   # 想手动解（比如刚才密码敲错了）
# 重新进 Shell

如果有不想纳管的文件，请用 *.local 来 append 到已纳管文件。
  ~/.gitconfig.local   Documents/PowerShell/profile.local.ps1
'@ | Write-Host
        return
    }
    # Select-Object -First 1 不能省：Git for Windows 同时在 cmd\ 和 mingw64\bin\ 放了
    # git.exe，PATH 两条都有时 Get-Command 返回数组，& $exe 会拼成 'git.exe git.exe'
    $exe = Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1

    # 同步类命令：跑之前记下 .enc 的 blob sha，跑完再比一次，变了才去解密。
    # 比 sha 不比 mtime/内容 —— 密文每次加密 salt 都不同，只有 sha 说得准
    $sync  = $args.Count -ge 1 -and @('pull','checkout','reset') -contains $args[0]
    $watch = @('.ssh/config.enc', '.ssh/authorized_keys.enc')
    $before = @{}
    if ($sync) {
        foreach ($p in $watch) { $before[$p] = & $exe --git-dir="$HOME\.dotfiles" rev-parse "HEAD:$p" 2>$null }
    }

    & $exe --git-dir="$HOME\.dotfiles" --work-tree="$HOME" @args
    if ($LASTEXITCODE -eq 0 -and $sync) {
        $changed = @()
        foreach ($p in $watch) {
            if ((& $exe --git-dir="$HOME\.dotfiles" rev-parse "HEAD:$p" 2>$null) -ne $before[$p]) {
                $changed += [IO.Path]::GetFileNameWithoutExtension($p)
            }
        }
        if ($changed) { dotunseal $changed }
        Write-Host "配置已更新：运行 . `$PROFILE 生效（或重开终端）" -ForegroundColor Yellow
    }
}

# dotseal：把明文 ~/.ssh/{config,authorized_keys} 重新加密回仓库
# 改完 ssh 相关文件必须跑一次，否则提交上去的还是旧密文
function dotseal {
    $any = $false
    foreach ($f in @('config','authorized_keys')) {
        $src = "$HOME\.ssh\$f"
        if (-not (Test-Path $src)) { continue }
        & openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -in $src -out "$src.enc"
        if ($LASTEXITCODE -ne 0) { return }
        dot add "$src.enc"; $any = $true
    }
    if ($any) { Write-Host '已加密并 staged，接着 dot commit && dot push' }
    else { Write-Host '没有可加密的文件' }
}

# dotunseal：dotseal 的反向操作，把仓库里的 .enc 解回明文。
# dot pull/checkout/reset 检测到 .enc 变了会自动调它，也可以手敲。
# 密码只问一次，两个文件共用（经环境变量交给 openssl，不进命令行）。
# 先解到 .tmp、成功才覆盖：openssl -out 是先截断再写，密码敲错就会把
# 好好的 ~/.ssh/config 清成空文件 —— 手册里那两条命令就有这个坑
function dotunseal {
    param([string[]]$Names = @('config','authorized_keys'))
    $todo = @($Names | Where-Object { Test-Path "$HOME\.ssh\$_.enc" })
    if (-not $todo) { Write-Host '没有可解密的 .enc'; return }

    $env:DOT_PASS = ConvertFrom-SecureString `
        (Read-Host "解密 ~/.ssh/{$($todo -join ',')} 的密码" -AsSecureString) -AsPlainText
    $failed = @()
    try {
        foreach ($n in $todo) {
            $dst = "$HOME\.ssh\$n"; $tmp = "$dst.tmp"
            & openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:DOT_PASS -in "$dst.enc" -out $tmp
            if ($LASTEXITCODE -ne 0) {
                Remove-Item $tmp -ErrorAction Ignore
                Write-Host "$n 解密失败（密码不对？），原文件没动" -ForegroundColor Red
                $failed += $n
                continue
            }
            if (Test-Path $dst) { Copy-Item $dst "$dst.bak" -Force }
            Move-Item $tmp $dst -Force
            Write-Host "$n 已解出（旧的存为 $n.bak）" -ForegroundColor Green
        }
    } finally { $env:DOT_PASS = $null }
    if ($failed) { Write-Host "重试：dotunseal $($failed -join ',')" -ForegroundColor Yellow }
}

# ---- 提醒仓库有没有新版本
#      判断只用本地已有的 origin/main，不产生任何网络等待；
#      真正的 fetch 丢后台且每 6 小时最多一次 —— 开终端不该被网络卡住。
$_g = Join-Path $HOME '.dotfiles'
if (Test-Path $_g) {
    $_behind = & git --git-dir="$_g" rev-list --count HEAD..origin/main 2>$null
    if ($_behind -and [int]$_behind -gt 0) {
        Write-Host "dotfiles 落后 $_behind 个提交： dot pull，然后 . `$PROFILE" -ForegroundColor Yellow
    }
    $_stamp = Join-Path $_g '.last-fetch'
    if (-not (Test-Path $_stamp) -or ((Get-Date) - (Get-Item $_stamp).LastWriteTime).TotalHours -gt 6) {
        Start-Process -FilePath 'git' -ArgumentList "--git-dir=$_g","fetch","-q","origin" -WindowStyle Hidden
        New-Item -ItemType File -Force $_stamp | Out-Null
    }
}

# ============================================================
# 标准命令包装 —— 必须放在最底下（和 .zshrc 同构）
# 每个包装第一行都先问一句：是人在命令行敲的吗？（_AtPrompt，≈ zsh 的 ${#funcstack} == 1）
#   是 → 走包装
#   否则（脚本里、函数里、被 dot-source 的文件里）→ 原样转发给原生命令
# 这样脚本拿到的永远是标准行为：ls 仍返回 FileInfo 对象而不是 lsd 的文本，
# cd 不会往管道里吐一屏文件名，docker ps 不会变成 dops 把解析脚本搞挂。
# 想在命令行强制走原生：Get-ChildItem / Set-Location / New-Item -ItemType Directory
#
# PS 的别名优先级高于函数，不先摘掉 ls/cd 别名，下面的函数根本不会被调用
# ============================================================
foreach ($_a in 'ls', 'cd') { if (Test-Path "Alias:$_a") { Remove-Item "Alias:$_a" -Force } }

# 栈深 3 = _AtPrompt + 包装函数 + 顶层；且顶层帧必须没有 ScriptName ——
# pwsh -File 跑脚本时顶层帧就是那个脚本，栈深同样是 3，只有这一项能把两者分开
function _AtPrompt {
    $s = Get-PSCallStack
    $s.Count -le 3 -and -not $s[-1].ScriptName
}

function ls {
    if (-not (_AtPrompt) -or -not (Get-Command lsd -ErrorAction Ignore)) { Get-ChildItem @args; return }
    lsd @args
}

function ll {
    if (Get-Command lsd -ErrorAction Ignore) { lsd -la @args } else { Get-ChildItem -Force @args }
}

function lst {
    param([int]$Depth)
    if (-not (Get-Command lsd -ErrorAction Ignore)) { Get-ChildItem -Recurse; return }
    if ($Depth) { lsd --tree --depth $Depth } else { lsd --tree }
}

function cd {
    if (-not (_AtPrompt)) { Set-Location @args; return }
    Set-Location @args
    if ($?) { if (Get-Command lsd -ErrorAction Ignore) { lsd } else { Get-ChildItem } }
}

# New-Item -ItemType Directory 本来就等于 mkdir -p，只差"建完自动进去"
function mkdir {
    if (-not (_AtPrompt)) { New-Item -ItemType Directory -Path @args; return }
    $_dirs = @($args | Where-Object { $_ -notlike '-*' })
    New-Item -ItemType Directory -Force -Path $_dirs | Out-Null
    if ($_dirs.Count -eq 1) { Set-Location $_dirs[0] }
}

# docker ps -> dops（better-docker-ps）。没装 dops 就原样透传
function docker {
    $_exe = Get-Command docker.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1
    if (-not (_AtPrompt) -or $args[0] -ne 'ps' -or -not (Get-Command dops -ErrorAction Ignore)) {
        & $_exe @args; return
    }
    & dops @($args | Select-Object -Skip 1)
}

# 本机私有补充（此文件不纳管）
$_localProfile = Join-Path (Split-Path $PROFILE.CurrentUserCurrentHost) 'profile.local.ps1'
if (Test-Path $_localProfile) { . $_localProfile }
