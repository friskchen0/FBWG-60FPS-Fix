@echo off
setlocal DisableDelayedExpansion
set "FBWG_CMD=%~f0"
set "FBWG_FOLDER=%~1"
powershell.exe -NoLogo -NoProfile -Command "$src=[IO.File]::ReadAllText($env:FBWG_CMD); & ([scriptblock]::Create(($src -split '#PS_START#',3)[2]))"
set "rc=%errorlevel%"
pause
exit /b %rc%
#PS_START#
# 单文件工具的主体。build.ps1 会把帧率限制函数嵌入下方的占位符。
$ErrorActionPreference = 'Stop'
$encoding = [Text.UTF8Encoding]::new($false, $true)
$originalHash = '185E3EA7C52CE2C6EE9EC804A524D829430A98472EE3C0E9DA416DDB0CB2C8A9'
$patchedHash  = 'B99C34CBACCCBC47EE23E1301A4C3659A85167EFA772D56619AD1B5973F9D737'
# 早期补丁使用同一个限帧算法，只有变量名、注释和排版不同。
$legacyHash   = '7CAAF058804F5F71C924B702C11B70F894F178D34288B1CC24F200714E487712'

$frameHandler = @'
function updateRAF(timestamp) {
    // 停止时可能还有一次浏览器回调排在队列里，直接丢弃即可。
    if (!this.isRunning) return;

    var interval = 1000 / 60;
    var nextFrame = this._fbwgNextFrame;

    // 首帧直接绘制。切回窗口或卡顿超过一帧时，丢弃积压的帧。
    if (nextFrame === undefined || timestamp - nextFrame >= interval) {
        nextFrame = timestamp;
    }

    // 给显示器的刷新时间留出 1.5 毫秒的抖动余量，避免误跳过一帧。
    if (timestamp + 1.5 >= nextFrame) {
        // 从计划时间往后推。在 144 Hz 下，有时隔两次刷新，有时隔三次。
        this._fbwgNextFrame = nextFrame + interval;

        // 沿用游戏原本的毫秒时间戳，让物理引擎读到两次实际更新的间隔。
        this.game.update(Math.floor(timestamp));
    }

    // 即使本次没有绘制，也要继续监听下一次刷新。更新过程中可能会暂停。
    if (this.isRunning) {
        this._timeOutID = window.requestAnimationFrame(this._onLoop);
    }
}
'@

function Get-ScriptHash([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([IO.File]::ReadAllBytes($Path))
        return [BitConverter]::ToString($digest).Replace('-', '')
    } finally {
        $sha.Dispose()
    }
}

function Find-GameScript {
    $relative = 'resources\app\www\js\init.js'
    $folder = $env:FBWG_FOLDER

    # 拖入目录时优先使用该目录。工具也可以直接放在游戏根目录中。
    if (!$folder) {
        $folder = [IO.Path]::GetDirectoryName($env:FBWG_CMD)
        if (![IO.File]::Exists([IO.Path]::Combine($folder, $relative))) {
            $folder = Read-Host '粘贴包含 Fbwg.exe 的游戏目录，直接回车退出'
        }
    }
    if (!$folder) { return }

    $folder = [IO.Path]::GetFullPath($folder.Trim().Trim('"'))
    $file = [IO.Path]::Combine($folder, $relative)
    if (![IO.File]::Exists($file)) { throw "找不到游戏脚本，请检查目录。$file" }
    return $file
}

function New-PatchedScript([string]$Source) {
    # 只替换 Phaser 的动画帧回调，保留相邻的定时器回调和其他所有字节。
    $key = 'updateRAF:function'
    $ordinal = [StringComparison]::Ordinal
    $start = $Source.IndexOf($key, $ordinal)
    if ($start -lt 0 -or $start -ne $Source.LastIndexOf($key, $ordinal)) {
        throw '无法唯一定位帧回调。'
    }
    $end = $Source.IndexOf(',updateSetTimeout:function', $start, $ordinal)
    if ($end -lt 0) { throw '无法定位帧回调的末尾。' }

    # Windows 批处理文件用 CRLF，注入脚本统一用 LF，确保校验值稳定。
    $handler = $frameHandler.Replace([string][char]13, '').TrimEnd()
    return $Source.Substring(0, $start) + 'updateRAF:' + $handler + $Source.Substring($end)
}

function Set-FrameLimit([string]$File, [string]$CurrentHash, [bool]$Enable) {
    if (Get-Process -Name Fbwg -ErrorAction SilentlyContinue) {
        throw '请完全退出游戏后再试。'
    }

    $backup = $File + '.pre60fps.bak'
    if ($Enable -and ![IO.File]::Exists($backup)) {
        # 保留第一次备份。已有备份即使损坏也不覆盖。
        [IO.File]::Copy($File, $backup, $false)
    }
    if (![IO.File]::Exists($backup) -or (Get-ScriptHash $backup) -ne $originalHash) {
        throw '原版备份缺失或校验失败。可通过 Steam 验证游戏文件完整性来恢复原版。'
    }

    $folder = [IO.Path]::GetDirectoryName($File)
    $temp = [IO.Path]::Combine($folder, 'fbwg-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        if ($Enable) {
            $source = [IO.File]::ReadAllText($backup, $encoding)
            [IO.File]::WriteAllText($temp, (New-PatchedScript $source), $encoding)
            $expected = $patchedHash
        } else {
            [IO.File]::Copy($backup, $temp, $false)
            $expected = $originalHash
        }

        # 先验证临时文件，再检查游戏脚本有没有被其他进程改动。
        if ((Get-ScriptHash $temp) -ne $expected) { throw '临时文件校验失败，已取消替换。' }
        if ((Get-ScriptHash $File) -ne $CurrentHash) { throw '游戏脚本有变化，已取消替换。' }
        [IO.File]::Replace($temp, $File, [System.Management.Automation.Language.NullString]::Value)
        if ((Get-ScriptHash $File) -ne $expected) { throw '写入后校验失败，请用 Steam 验证游戏文件完整性。' }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

try {
    Write-Host 'Fireboy & Watergirl: Elements  |  60 FPS'
    $file = Find-GameScript
    if (!$file) { return }
    Write-Host $file
    $hash = Get-ScriptHash $file
    if ($hash -eq $originalHash) { Write-Host '当前为原版' }
    elseif ($hash -in $patchedHash, $legacyHash) { Write-Host '当前已启用 60 帧限制' }
    else { throw "不支持这个版本，未修改文件。SHA-256 = $hash" }

    $mode = Read-Host '输入 1 启用 60 帧，输入 2 恢复原版，直接回车退出'
    if ($mode -notin '1', '2') { return }
    $enable = $mode -eq '1'
    if ($enable -eq ($hash -ne $originalHash)) {
        Write-Host '已经是所选状态，无需修改。'
        return
    }

    Set-FrameLimit $file $hash $enable
    if ($enable) { Write-Host '已启用 60 帧限制，可从 Steam 启动游戏。' }
    else { Write-Host '已恢复原版，文件校验通过。' }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
