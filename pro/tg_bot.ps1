$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ================== تنظیمات ==================
$PROXY_URL = "https://telegram-proxy.a77758993.workers.dev"
$BOT_TOKEN = "8684835892:AAFC81rnI3hxmQJQl-wFOOjaeofgmHmBUGY"
$ALLOWED_CHAT_ID = "7416444283"
# ==============================================

# بستن خودکار نسخه‌های قبلی ربات (فقط پردازه‌های همین اسکریپت)
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*tg_bot.ps1*" -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 1

$api = $PROXY_URL.TrimEnd('/') + "/bot" + $BOT_TOKEN
$offset = 0
$workingDir = $PSScriptRoot
if (-not $workingDir) { $workingDir = "C:\Users\Admin\Desktop\pro" }

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Host "Bot started. Working dir: $workingDir"
Write-Host "Running as Admin: $isAdmin" -ForegroundColor Cyan

function Send-Tg([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { $text = "(no output)" }
    if ($text.Length -gt 4000) { $text = $text.Substring(0, 4000) + "...(truncated)" }
    try {
        Invoke-RestMethod -Method Post -Uri "$api/sendMessage" -Body @{ chat_id = $ALLOWED_CHAT_ID; text = $text } | Out-Null
    } catch {
        Write-Host "Send error: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ✅ جلوگیری از تکرار پیام‌های قدیمی مثل /ext هنگام روشن شدن مجدد
try {
    $flush = Invoke-RestMethod -Uri "$api/getUpdates?offset=-1&timeout=0" -TimeoutSec 15
    $items = @($flush.result)
    if ($flush.ok -and $items.Count -gt 0) {
        $offset = $items[-1].update_id + 1
        Write-Host "Old updates flushed. Next offset: $offset" -ForegroundColor DarkGray
    }
} catch {}

# پیام آماده بودن هنگام روشن شدن ربات
Send-Tg "ready"

while ($true) {
    try {
        $res = Invoke-RestMethod -Uri "$api/getUpdates?offset=$offset&timeout=0" -TimeoutSec 20

        if ($res.ok -and $res.result.Count -gt 0) {
            foreach ($upd in $res.result) {
                $offset = $upd.update_id + 1
                $msg = $upd.message
                if (-not ($msg -and $msg.chat -and $msg.text)) { continue }

                $incoming = $msg.chat.id.ToString()
                Write-Host "INCOMING from ${incoming}: $($msg.text)" -ForegroundColor Yellow

                if ($incoming -ne $ALLOWED_CHAT_ID) {
                    Write-Host "IGNORED (wrong Chat ID: $incoming)" -ForegroundColor Red
                    continue
                }

                $cmd = $msg.text.Trim()
                $out = ""

                # ---------- /ping ----------
                if ($cmd -eq "/ping") {
                    $out = "pong"
                }

                # ---------- /ext یا /exit : خاموش کردن ربات ----------
                elseif ($cmd -match '(?i)^/(ext|exit)$') {
                    # ✅ تأیید offset به تلگرام قبل از خروج تا این پیام دوباره تکرار نشود
                    try {
                        Invoke-RestMethod -Uri "$api/getUpdates?offset=$offset&timeout=0" -TimeoutSec 5 | Out-Null
                    } catch {}
                    Send-Tg "Bot shutting down..."
                    Write-Host "Bot stopped by /ext command." -ForegroundColor Magenta
                    exit 0
                }

                # ---------- /help ----------
                elseif ($cmd -eq "/help" -or $cmd -eq "/start") {
                    $out = @"
Commands:
/ping - test bot
/pwd - current folder
cd <path> - change folder
/apps - list running apps
/kill <name> - kill app (e.g. /kill notepad)
/closeall - close all visible apps
/shutdown or /off - shutdown PC in 5s
/restart - restart PC in 5s
/cancel - cancel shutdown/restart
/status - bot status
/ext or /exit - stop the bot
start <app> - open GUI app visibly (e.g. start notepad)
Any other text = run as CMD command
"@
                }

                # ---------- /status ----------
                elseif ($cmd -eq "/status") {
                    $out = "User: $env:USERNAME`nAdmin: $isAdmin`nDir: $workingDir"
                }

                # ---------- /pwd ----------
                elseif ($cmd -eq "/pwd") {
                    $out = $workingDir
                }

                # ---------- cd ----------
                elseif ($cmd -match '(?i)^cd\s+(.+)$') {
                    $newDir = $Matches[1].Trim().Trim('"')
                    if (Test-Path $newDir) {
                        $workingDir = (Resolve-Path $newDir).Path
                        $out = "Changed dir to: $workingDir"
                    } else {
                        $out = "Dir not found: $newDir"
                    }
                }

                # ---------- /apps ----------
                elseif ($cmd -match '(?i)^/apps?$') {
                    $apps = Get-Process | Where-Object { $_.MainWindowTitle -and $_.MainWindowTitle.Trim() -ne "" } |
                        Sort-Object ProcessName |
                        ForEach-Object { "{0} (PID {1}) - {2}" -f $_.ProcessName, $_.Id, $_.MainWindowTitle }
                    if ($apps) { $out = ($apps -join "`n") } else { $out = "No visible apps." }
                }

                # ---------- /kill <name> ----------
                elseif ($cmd -match '(?i)^/(?:kill|close)\s+(.+)$') {
                    $name = $Matches[1].Trim().Trim('"')
                    if ($name -notmatch '\.exe$') { $name = "$name.exe" }
                    $kout = & taskkill.exe /F /IM $name 2>&1 | Out-String
                    $out = "taskkill $name`n$($kout.Trim())"
                }

                # ---------- /closeall ----------
                elseif ($cmd -match '(?i)^/closeall$') {
                    $skip = @('explorer','cmd','powershell','pwsh','wscript','cscript','conhost','dwm','sihost','taskhostw','RuntimeBroker','SearchUI','StartMenuExperienceHost','ShellExperienceHost','TextInputHost','SecurityHealthSystray','MsMpEng')
                    $targets = Get-Process | Where-Object {
                        $_.MainWindowTitle -and $_.MainWindowTitle.Trim() -ne "" -and ($skip -notcontains $_.ProcessName) -and ($_.Id -ne $PID)
                    }
                    $count = 0
                    foreach ($pr in $targets) {
                        try { $pr.CloseMainWindow() | Out-Null; $count++ } catch {}
                    }
                    Start-Sleep -Milliseconds 800
                    $remain = Get-Process | Where-Object {
                        $_.MainWindowTitle -and $_.MainWindowTitle.Trim() -ne "" -and ($skip -notcontains $_.ProcessName) -and ($_.Id -ne $PID)
                    }
                    foreach ($pr in $remain) {
                        try { Stop-Process -Id $pr.Id -Force -ErrorAction SilentlyContinue; $count++ } catch {}
                    }
                    $out = "Closed $count application windows."
                }

                # ---------- /shutdown ----------
                elseif ($cmd -match '(?i)^/(shutdown|off)$') {
                    Send-Tg "Shutting down in 5 seconds... Send /cancel to abort."
                    Start-Sleep -Seconds 1
                    & shutdown.exe /s /t 5 /f | Out-Null
                    continue
                }

                # ---------- /restart ----------
                elseif ($cmd -match '(?i)^/restart$') {
                    Send-Tg "Restarting in 5 seconds... Send /cancel to abort."
                    Start-Sleep -Seconds 1
                    & shutdown.exe /r /t 5 /f | Out-Null
                    continue
                }

                # ---------- /cancel ----------
                elseif ($cmd -match '(?i)^/cancel$') {
                    $cout = & shutdown.exe /a 2>&1 | Out-String
                    $out = $cout.Trim()
                    if ([string]::IsNullOrWhiteSpace($out)) { $out = "Shutdown cancelled." }
                }

                # ---------- start <app> ----------
                elseif ($cmd -match '(?i)^/?start\s+(.+)$') {
                    $rest = $Matches[1].Trim()
                    if ($rest -match '^""\s*') { $rest = $rest -replace '^""\s*', '' }
                    $exe = ""
                    $argLine = ""
                    if ($rest -match '^"([^"]+)"\s*(.*)$') {
                        $exe = $Matches[1]
                        $argLine = $Matches[2].Trim()
                    } elseif ($rest -match '^(\S+)\s*(.*)$') {
                        $exe = $Matches[1]
                        $argLine = $Matches[2].Trim()
                    }
                    try {
                        if ($exe) {
                            if ($argLine) {
                                Start-Process -FilePath $exe -ArgumentList $argLine -WindowStyle Normal -ErrorAction Stop
                            } else {
                                Start-Process -FilePath $exe -WindowStyle Normal -ErrorAction Stop
                            }
                            $out = "Started GUI app visibly: $exe $argLine"
                        } else {
                            $out = "Usage: start notepad"
                        }
                    } catch {
                        $out = "Failed to start ${exe}: $($_.Exception.Message)"
                    }
                }

                # ---------- سایر دستورات CMD ----------
                else {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = "cmd.exe"
                    $psi.Arguments = '/c chcp 65001>nul & cd /d "' + $workingDir + '" & ' + $cmd
                    $psi.RedirectStandardOutput = $true
                    $psi.RedirectStandardError = $true
                    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
                    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
                    $psi.UseShellExecute = $false
                    $psi.CreateNoWindow = $true

                    $p = [System.Diagnostics.Process]::Start($psi)
                    $outTask = $p.StandardOutput.ReadToEndAsync()
                    $errTask = $p.StandardError.ReadToEndAsync()

                    if (-not $p.WaitForExit(15000)) {
                        & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null
                        $out = "TIMEOUT (>15s) and process was terminated. For GUI apps use: start notepad"
                    } else {
                        $out = $outTask.Result + $errTask.Result
                    }
                }

                if ([string]::IsNullOrWhiteSpace($out)) { $out = "(no output)" }
                Send-Tg $out
            }
        }
    }
    catch {
        Write-Host "LOOP ERROR: $($_.Exception.Message)" -ForegroundColor Red
        Start-Sleep -Seconds 3
    }
    Start-Sleep -Milliseconds 500
}
