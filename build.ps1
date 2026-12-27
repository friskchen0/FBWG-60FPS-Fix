# 运行 .\build.ps1 生成单文件工具，使用 -Check 只校验已发布的工具。
param([switch]$Check)

$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$patch = [IO.File]::ReadAllText("$PSScriptRoot\src\patch.ps1", $utf8)
$handler = [IO.File]::ReadAllText("$PSScriptRoot\src\updateRAF.js", $utf8).TrimEnd()
$target = "$PSScriptRoot\FBWG-60FPS.cmd"

# 批处理部分只使用 ASCII。路径通过环境变量传递，保留空格、中文和 & 符号。
# PowerShell 读取分隔行之后的脚本，双击使用时不需要安装 Node.js。
$launcher = @'
@echo off
setlocal DisableDelayedExpansion
set "FBWG_CMD=%~f0"
set "FBWG_FOLDER=%~1"
powershell.exe -NoLogo -NoProfile -Command "$src=[IO.File]::ReadAllText($env:FBWG_CMD); & ([scriptblock]::Create(($src -split '#PS_START#',3)[2]))"
set "rc=%errorlevel%"
pause
exit /b %rc%
#PS_START#
'@

$marker = '@@FRAME_HANDLER@@'
if ([regex]::Matches($patch, $marker).Count -ne 1) { throw '帧回调占位符数量不正确。' }
$body = $patch.Replace($marker, $handler)
$null = [scriptblock]::Create($body)
$lf = [string][char]10
$crlf = [string][char]13 + $lf
$text = ($launcher + $lf + $body.TrimEnd() + $lf).Replace($crlf, $lf).Replace($lf, $crlf)

if ($Check) {
    if (![IO.File]::Exists($target) -or
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($target)) -cne
        [Convert]::ToBase64String($utf8.GetBytes($text))) {
        throw '发布文件与源码不一致，请重新构建。'
    }
    Write-Host '发布文件与源码一致。'
} else {
    [IO.File]::WriteAllText($target, $text, $utf8)
    Write-Host "已生成 $target"
}
