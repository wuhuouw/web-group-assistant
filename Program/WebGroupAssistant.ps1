[CmdletBinding()]
param(
    [string]$ConfigPath,
    [ValidateSet('Interactive', 'SelfCheck', 'CaptchaTest', 'CommentTest', 'Run')]
    [string]$Mode = 'Interactive',
    [switch]$ForceRepeat,
    [string[]]$GroupFilter
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class NativeUi {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int command);

    [DllImport("user32.dll")]
    public static extern bool BringWindowToTop(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("kernel32.dll")]
    public static extern uint GetCurrentThreadId();

    [DllImport("user32.dll")]
    public static extern bool AttachThreadInput(uint attach, uint attachTo, bool enable);

    [DllImport("user32.dll")]
    public static extern bool SetWindowPos(
        IntPtr hWnd,
        IntPtr insertAfter,
        int x,
        int y,
        int width,
        int height,
        uint flags
    );

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);

    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll")]
    public static extern bool GetCursorPos(out POINT point);

    [DllImport("user32.dll")]
    public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);

    [DllImport("user32.dll")]
    public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);

    [DllImport("user32.dll")]
    public static extern IntPtr WindowFromPoint(POINT point);

    [DllImport("user32.dll")]
    public static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);

    [DllImport("user32.dll")]
    public static extern short GetAsyncKeyState(int key);

    public static bool IsKeyDown(int key) {
        return (GetAsyncKeyState(key) & 0x8000) != 0;
    }

    public static void LeftClick(int x, int y) {
        SetCursorPos(x, y);
        Thread.Sleep(100);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }

    public static void KeyTap(byte key) {
        keybd_event(key, 0, 0, UIntPtr.Zero);
        Thread.Sleep(50);
        keybd_event(key, 0, 0x0002, UIntPtr.Zero);
    }

    public static void CtrlKey(byte key) {
        keybd_event(0x11, 0, 0, UIntPtr.Zero);
        Thread.Sleep(40);
        keybd_event(key, 0, 0, UIntPtr.Zero);
        Thread.Sleep(50);
        keybd_event(key, 0, 0x0002, UIntPtr.Zero);
        keybd_event(0x11, 0, 0x0002, UIntPtr.Zero);
    }

    public static void Wheel(int notches) {
        int delta = notches * 120;
        for (int i = 0; i < Math.Abs(notches); i++) {
            mouse_event(0x0800, 0, 0, unchecked((uint)(notches > 0 ? 120 : -120)), UIntPtr.Zero);
            Thread.Sleep(25);
        }
    }

    public static bool ForceForeground(IntPtr hWnd) {
        if (!IsWindow(hWnd)) {
            return false;
        }
        IntPtr foreground = GetForegroundWindow();
        uint processId;
        uint foregroundThread = GetWindowThreadProcessId(foreground, out processId);
        uint currentThread = GetCurrentThreadId();
        if (foregroundThread != 0 && foregroundThread != currentThread) {
            AttachThreadInput(currentThread, foregroundThread, true);
        }
        ShowWindow(hWnd, 9);
        BringWindowToTop(hWnd);
        SetForegroundWindow(hWnd);
        if (GetForegroundWindow() != hWnd) {
            const uint SWP_FLAGS = 0x0001 | 0x0002 | 0x0040;
            SetWindowPos(hWnd, new IntPtr(-1), 0, 0, 0, 0, SWP_FLAGS);
            SetWindowPos(hWnd, new IntPtr(-2), 0, 0, 0, 0, SWP_FLAGS);
            SetForegroundWindow(hWnd);
        }
        if (foregroundThread != 0 && foregroundThread != currentThread) {
            AttachThreadInput(currentThread, foregroundThread, false);
        }
        return GetForegroundWindow() == hWnd;
    }

    public static bool PointBelongsToWindow(IntPtr rootWindow, int x, int y) {
        POINT point = new POINT();
        point.X = x;
        point.Y = y;
        IntPtr hit = WindowFromPoint(point);
        if (hit == IntPtr.Zero) {
            return false;
        }
        return GetAncestor(hit, 2) == rootWindow;
    }
}
"@

try {
    $dpiAwarenessSet = $false
    try {
        $dpiAwarenessSet = [NativeUi]::SetProcessDpiAwarenessContext([IntPtr](-4))
    }
    catch {
    }
    if (-not $dpiAwarenessSet) {
        [void][NativeUi]::SetProcessDPIAware()
    }
}
catch {
}

$script:ProjectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $script:ProjectRoot 'Config\task.json'
}
$ConfigPath = [System.IO.Path]::GetFullPath($ConfigPath)
$script:RecordsDirectory = Join-Path $script:ProjectRoot 'Records'
$script:CaptchaDirectory = Join-Path $script:RecordsDirectory 'captcha'
$script:DownloadCacheDirectory = Join-Path $script:ProjectRoot 'DownloadCache'
$script:StatePath = Join-Path $script:RecordsDirectory 'state.json'
$script:WorkflowProgressPath = Join-Path $script:RecordsDirectory 'workflow-progress.json'
$script:RunId = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$script:LogPath = Join-Path $script:RecordsDirectory ("run-{0}.jsonl" -f $script:RunId)
$script:TargetWindow = $null
$script:RecognizerWindow = $null
$script:PendingRecognizerBefore = $null
$script:PendingRecognizerHandle = [IntPtr]::Zero
$script:LastCommentSucceededAt = $null
$script:Config = $null
$script:Groups = @()
$script:State = $null
$script:RecentLibraryComments = @()
$script:RecentTopicTitles = @()
$script:PausedByUser = $false
$script:AbortRequested = $false
$script:EscKeyHeld = $false
$script:LastEscPressedAt = $null
$script:RunCompletedCourses = @{}
$script:RunCompletedComments = @{}
$script:RunCompletedLibraryComments = @{}
$script:RunCompletedCreatedTopics = @{}
$script:WorkflowProgress = $null
$script:ResumeGroupId = ''
$script:ResumeStepIndex = -1
$script:UnresolvedDeferredSteps = 0
$script:UnresolvedDeferredItems = @()
$script:TargetWindowPreparedHandle = [IntPtr]::Zero

foreach ($directory in @($script:RecordsDirectory, $script:CaptchaDirectory, $script:DownloadCacheDirectory)) {
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
}
if (Test-Path -LiteralPath $script:DownloadCacheDirectory) {
    Get-ChildItem -LiteralPath $script:DownloadCacheDirectory -File -Force -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

$configDirectory = Split-Path -Parent $ConfigPath
if (-not (Test-Path -LiteralPath $ConfigPath)) {
    $configTemplate = Join-Path $configDirectory 'task.example.json'
    if (Test-Path -LiteralPath $configTemplate) {
        Copy-Item -LiteralPath $configTemplate -Destination $ConfigPath
    }
}
$publicTemplates = @(
    [pscustomobject]@{ Runtime = 'comments.txt'; Example = 'comments.example.txt' },
    [pscustomobject]@{ Runtime = 'titles.txt'; Example = 'titles.example.txt' }
)
foreach ($template in $publicTemplates) {
    $runtimePath = Join-Path $configDirectory $template.Runtime
    $examplePath = Join-Path $configDirectory $template.Example
    if (-not (Test-Path -LiteralPath $runtimePath) -and
        (Test-Path -LiteralPath $examplePath)) {
        Copy-Item -LiteralPath $examplePath -Destination $runtimePath
    }
}

function Get-ConfigValue {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        $Default = $null
    )
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }
    return $property.Value
}

function Write-RunLog {
    param(
        [ValidateSet('INFO', 'SUCCESS', 'WARN', 'ERROR')]
        [string]$Level = 'INFO',
        [string]$Action = 'workflow',
        [string]$Message,
        $Data = $null
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $entry = [ordered]@{
        time    = $timestamp
        level   = $Level
        action  = $Action
        message = $Message
    }
    if ($null -ne $Data) {
        $entry.data = $Data
    }
    $line = $entry | ConvertTo-Json -Compress -Depth 10
    Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
    $color = switch ($Level) {
        'SUCCESS' { 'Green' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'Gray' }
    }
    Write-Host ("[{0}] {1}" -f $timestamp, $Message) -ForegroundColor $color
}

function Test-UserControl {
    $control = Get-ConfigValue (Get-ConfigValue $script:Config 'Control' @{}) 'EscDoublePressMilliseconds' 1000
    $doublePressMilliseconds = [int]$control
    while ($true) {
        $down = [NativeUi]::IsKeyDown(0x1B)
        if ($down -and -not $script:EscKeyHeld) {
            $script:EscKeyHeld = $true
            $now = Get-Date
            if (-not $script:PausedByUser) {
                $script:PausedByUser = $true
                $script:LastEscPressedAt = $now
                Write-RunLog -Level WARN -Action control -Message '程序已暂停。等待超过 1 秒后再按一次 Esc 可继续；在 1 秒内连续按两次 Esc 将结束程序。'
            }
            elseif ($null -ne $script:LastEscPressedAt -and
                ($now - $script:LastEscPressedAt).TotalMilliseconds -le $doublePressMilliseconds) {
                $script:AbortRequested = $true
                $script:PausedByUser = $false
                Write-RunLog -Level WARN -Action control -Message '检测到双击 Esc，正在安全结束程序。'
                throw '__USER_ABORT__'
            }
            else {
                $script:PausedByUser = $false
                $script:LastEscPressedAt = $null
                Write-RunLog -Level SUCCESS -Action control -Message '程序已从暂停状态继续。'
            }
        }
        if (-not $down) {
            $script:EscKeyHeld = $false
        }
        if ($script:AbortRequested) {
            throw '__USER_ABORT__'
        }
        if (-not $script:PausedByUser) {
            return
        }
        Start-Sleep -Milliseconds 50
    }
}

function Wait-WithControl {
    param([Parameter(Mandatory = $true)][int]$Milliseconds)
    $remaining = [Math]::Max(0, $Milliseconds)
    while ($remaining -gt 0) {
        Test-UserControl
        $slice = [Math]::Min(100, $remaining)
        Start-Sleep -Milliseconds $slice
        $remaining -= $slice
    }
    Test-UserControl
}

function Get-ResilienceSettings {
    $settings = Get-ConfigValue $script:Config 'Resilience' @{}
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $fixedInterval = [Math]::Max(
        30,
        [int](Get-ConfigValue $posting 'CommentIntervalSeconds' 30)
    )
    $fixedFailureDelay = [Math]::Max(
        30,
        [int](Get-ConfigValue $posting 'FailedRetryIntervalSeconds' 35)
    )

    return [pscustomobject]@{
        ContinueAfterStepFailure    = [bool](Get-ConfigValue $settings 'ContinueAfterStepFailure' $true)
        ResumeIncompleteRun         = [bool](Get-ConfigValue $settings 'ResumeIncompleteRun' $true)
        MaxCommentAttempts          = [Math]::Max(1, [int](Get-ConfigValue $settings 'MaxCommentAttempts' 3))
        DeferredPasses              = [Math]::Max(0, [int](Get-ConfigValue $settings 'DeferredPasses' 2))
        DeferredRetryDelayMinSeconds = [Math]::Max(10, [int](Get-ConfigValue $settings 'DeferredRetryDelayMinSeconds' 35))
        DeferredRetryDelayMaxSeconds = [Math]::Max(10, [int](Get-ConfigValue $settings 'DeferredRetryDelayMaxSeconds' 60))
        CommentIntervalMinSeconds   = [Math]::Max(30, [int](Get-ConfigValue $settings 'CommentIntervalMinSeconds' $fixedInterval))
        CommentIntervalMaxSeconds   = [Math]::Max(30, [int](Get-ConfigValue $settings 'CommentIntervalMaxSeconds' $fixedInterval))
        FailedRetryMinSeconds       = [Math]::Max(30, [int](Get-ConfigValue $settings 'FailedRetryMinSeconds' $fixedFailureDelay))
        FailedRetryMaxSeconds       = [Math]::Max(30, [int](Get-ConfigValue $settings 'FailedRetryMaxSeconds' $fixedFailureDelay))
        EnableIdleActivity          = [bool](Get-ConfigValue $settings 'EnableIdleActivity' $true)
        IdleActivityMinSeconds      = [Math]::Max(1, [int](Get-ConfigValue $settings 'IdleActivityMinSeconds' 2))
        IdleActivityMaxSeconds      = [Math]::Max(1, [int](Get-ConfigValue $settings 'IdleActivityMaxSeconds' 8))
        IdleActivityPauseMinSeconds = [Math]::Max(1, [int](Get-ConfigValue $settings 'IdleActivityPauseMinSeconds' 8))
        IdleActivityPauseMaxSeconds = [Math]::Max(1, [int](Get-ConfigValue $settings 'IdleActivityPauseMaxSeconds' 16))
        GroupStartAttempts          = [Math]::Max(1, [int](Get-ConfigValue $settings 'GroupStartAttempts' 3))
    }
}

function Get-RandomIntegerInRange {
    param(
        [Parameter(Mandatory = $true)][int]$Minimum,
        [Parameter(Mandatory = $true)][int]$Maximum
    )
    if ($Maximum -lt $Minimum) {
        $Maximum = $Minimum
    }
    return [int](Get-Random -Minimum $Minimum -Maximum ($Maximum + 1))
}

function Invoke-IdleCursorActivity {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][int]$DurationMilliseconds
    )
    if ($DurationMilliseconds -le 0 -or $null -eq $Window) {
        return $false
    }

    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    if ($handle -eq [IntPtr]::Zero -or -not [NativeUi]::IsWindow($handle)) {
        return $false
    }

    $rectangle = $Window.Current.BoundingRectangle
    if ($rectangle.IsEmpty -or $rectangle.Width -lt 320 -or $rectangle.Height -lt 320) {
        return $false
    }
    $left = [int]($rectangle.X + 50)
    $top = [int]($rectangle.Y + 150)
    $right = [int]($rectangle.X + $rectangle.Width - 50)
    $bottom = [int]($rectangle.Y + $rectangle.Height - 50)
    if ($right -lt ($left + 80) -or $bottom -lt ($top + 80)) {
        return $false
    }

    $origin = New-Object NativeUi+POINT
    if (-not [NativeUi]::GetCursorPos([ref]$origin)) {
        return $false
    }

    $started = [System.Diagnostics.Stopwatch]::StartNew()
    $interrupted = $false
    try {
        $previousX = $origin.X
        $previousY = $origin.Y
        $waypointCount = 2
        $waypointDuration = [Math]::Max(120, [int]($DurationMilliseconds / $waypointCount))
        for ($waypoint = 1; $waypoint -le $waypointCount; $waypoint++) {
            if ([NativeUi]::GetForegroundWindow() -ne $handle) {
                $interrupted = $true
                break
            }

            $targetX = Get-RandomIntegerInRange -Minimum $left -Maximum $right
            $targetY = Get-RandomIntegerInRange -Minimum $top -Maximum $bottom
            $segmentStarted = [System.Diagnostics.Stopwatch]::StartNew()
            while ($segmentStarted.ElapsedMilliseconds -lt $waypointDuration) {
                Test-UserControl
                if ([NativeUi]::GetForegroundWindow() -ne $handle) {
                    $interrupted = $true
                    break
                }
                $progress = [Math]::Min(
                    1.0,
                    $segmentStarted.ElapsedMilliseconds / [double]$waypointDuration
                )
                $x = [int]($previousX + ($targetX - $previousX) * $progress)
                $y = [int]($previousY + ($targetY - $previousY) * $progress)
                [void][NativeUi]::SetCursorPos($x, $y)
                Start-Sleep -Milliseconds 70
                if ($started.ElapsedMilliseconds -ge $DurationMilliseconds) {
                    break
                }
            }
            $previousX = $targetX
            $previousY = $targetY
            if ($interrupted -or $started.ElapsedMilliseconds -ge $DurationMilliseconds) {
                break
            }
        }
    }
    finally {
        [void][NativeUi]::SetCursorPos($origin.X, $origin.Y)
        $started.Stop()
    }
    return (-not $interrupted)
}

function Wait-WithIdleActivity {
    param(
        [Parameter(Mandatory = $true)][int]$Milliseconds,
        $Window = $null
    )
    $remaining = [Math]::Max(0, $Milliseconds)
    if ($remaining -le 0) {
        Test-UserControl
        return
    }

    if ($null -eq $Window) {
        $Window = $script:TargetWindow
    }
    $settings = Get-ResilienceSettings
    if (-not $settings.EnableIdleActivity -or
        $null -eq $Window -or
        $remaining -lt 3000) {
        Wait-WithControl -Milliseconds $remaining
        return
    }

    $totalActivityMilliseconds = 0
    $activityRounds = 0
    while ($remaining -ge 3000) {
        $activitySeconds = Get-RandomIntegerInRange `
            -Minimum $settings.IdleActivityMinSeconds `
            -Maximum $settings.IdleActivityMaxSeconds
        $activityMilliseconds = [Math]::Min($remaining, $activitySeconds * 1000)
        $moved = Invoke-IdleCursorActivity `
            -Window $Window `
            -DurationMilliseconds $activityMilliseconds
        if (-not $moved) {
            break
        }
        $activityRounds++
        $totalActivityMilliseconds += $activityMilliseconds
        $remaining -= $activityMilliseconds
        if ($remaining -lt 3000) {
            break
        }
        $pauseSeconds = Get-RandomIntegerInRange `
            -Minimum $settings.IdleActivityPauseMinSeconds `
            -Maximum $settings.IdleActivityPauseMaxSeconds
        $pauseMilliseconds = [Math]::Min($remaining, $pauseSeconds * 1000)
        Wait-WithControl -Milliseconds $pauseMilliseconds
        $remaining -= $pauseMilliseconds
    }
    Wait-WithControl -Milliseconds $remaining
    if ($activityRounds -gt 0) {
        Write-RunLog -Action idle -Message "等待期间已在目标窗口内执行 $activityRounds 组页面活动，共 $([Math]::Round($totalActivityMilliseconds / 1000.0, 1)) 秒。"
    }
}

function Read-JsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "文件不存在：$Path"
    }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    return ($raw | ConvertFrom-Json)
}

function Save-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value
    )
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $Value | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Initialize-Config {
    $script:Config = Read-JsonFile -Path $ConfigPath
    $groups = @(Get-ConfigValue -Object $script:Config -Name 'Groups' -Default @())
    if ($groups.Count -eq 0) {
        $legacyWorkflow = @(Get-ConfigValue -Object $script:Config -Name 'Workflow' -Default @())
        if ($legacyWorkflow.Count -gt 0) {
            $browser = Get-ConfigValue $script:Config 'Browser' @{}
            $legacyGroupId = [string](Get-ConfigValue $browser 'TargetGroupId' '')
            $groups = @([pscustomobject]@{
                Name       = [string](Get-ConfigValue $script:Config 'ProfileName' '默认群组')
                GroupId    = $legacyGroupId
                StartUrl   = [string](Get-ConfigValue $browser 'StartupUrl' '')
                Workflow   = $legacyWorkflow
            })
        }
    }
    if ($groups.Count -eq 0) {
        throw '配置中必须包含非空的 Groups 数组。'
    }
    $script:Groups = @()
    $seenGroupIds = @{}
    $supported = @(
        'Course',
        'Topic',
        'CreateTopic',
        'DocumentPreview',
        'DocumentDownload',
        'ViewExam',
        'ViewHomework',
        'ViewNotice',
        'ViewSurvey',
        'Wait'
    )
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $minimum = [int](Get-ConfigValue $posting 'MinimumCommentLength' 10)
    foreach ($group in $groups) {
        $groupId = ([string](Get-ConfigValue $group 'GroupId' '')).Trim()
        if ($groupId -notmatch '^\d+$') {
            throw "群组配置的 GroupId 无效：$groupId"
        }
        if ($seenGroupIds.ContainsKey($groupId)) {
            throw "群组 ID 重复：$groupId"
        }
        $seenGroupIds[$groupId] = $true
        $groupName = [string](Get-ConfigValue $group 'Name' "群组 $groupId")
        $workflow = @(Get-ConfigValue $group 'Workflow' @())
        if ($workflow.Count -eq 0) {
            throw "群组 [$groupName] 的 Workflow 为空。"
        }
        $normalizedWorkflow = @()
        foreach ($step in $workflow) {
            $type = [string](Get-ConfigValue $step 'Type' '')
            if ($supported -notcontains $type) {
                throw "不支持的流程类型：$type。支持：$($supported -join ', ')"
            }
            if ($type -eq 'Wait') {
                $seconds = [int](Get-ConfigValue $step 'Seconds' 0)
                if ($seconds -lt 0) {
                    throw "群组 [$groupName] 中 Wait 动作的 Seconds 不能为负数。"
                }
            }
            elseif ($type -eq 'CreateTopic') {
                $topicTitle = ([string](Get-ConfigValue $step 'Title' '')).Trim()
                $topicContent = ([string](Get-ConfigValue $step 'Content' '')).Trim()
                $useTitleLibrary = [bool](Get-ConfigValue $step 'UseTitleLibrary' $false)
                $useContentLibrary = [bool](Get-ConfigValue $step 'UseContentLibrary' $false)
                if (-not $useTitleLibrary -and -not $topicTitle) {
                    throw "群组 [$groupName] 的 CreateTopic 缺少标题。"
                }
                if (-not $useContentLibrary -and -not $topicContent) {
                    throw "群组 [$groupName] 的 CreateTopic [$topicTitle] 缺少正文。"
                }
            }
            elseif ($type -in @(
                'DocumentPreview',
                'DocumentDownload',
                'ViewExam',
                'ViewHomework',
                'ViewNotice',
                'ViewSurvey'
            )) {
                # 这些任务使用当前群组的基础地址，不需要单独配置 Url。
            }
            else {
                $url = [string](Get-ConfigValue $step 'Url' '')
                if ($url -notmatch '^https?://') {
                    throw "群组 [$groupName] 的 $type 动作缺少有效 Url。"
                }
                if ($url -notmatch "/group/$groupId/") {
                    throw "群组 [$groupName] 的地址不属于 GroupId=$groupId：$url"
                }
                if ($type -eq 'Course') {
                    $dwell = [int](Get-ConfigValue $step 'DwellSeconds' 10)
                    if ($dwell -lt 0) {
                        throw "群组 [$groupName] 中 Course 的 DwellSeconds 不能为负数。"
                    }
                }
                if ($type -eq 'Topic') {
                    $comment = [string](Get-ConfigValue $step 'Comment' '')
                    if ($comment -and $comment.Length -lt $minimum) {
                        throw "群组 [$groupName] 的话题 [$($step.Title)] 评论不足 $minimum 字。"
                    }
                }
            }
            $normalizedWorkflow += $step
        }
        $browser = Get-ConfigValue $script:Config 'Browser' @{}
        $urlTemplate = [string](Get-ConfigValue $browser 'GroupUrlTemplate' 'https://example.invalid/group/{0}/topics')
        $defaultStartUrl = if ($urlTemplate -match '\{0\}') {
            $urlTemplate -f $groupId
        }
        else {
            "https://example.invalid/group/$groupId/topics"
        }
        $startUrl = [string](Get-ConfigValue $group 'StartUrl' $defaultStartUrl)
        if ($startUrl -notmatch "/group/$groupId/") {
            throw "群组 [$groupName] 的 StartUrl 不属于 GroupId=$groupId。"
        }
        $script:Groups += [pscustomobject]@{
            Name     = $groupName
            GroupId  = $groupId
            StartUrl = $startUrl
            Workflow = $normalizedWorkflow
        }
    }
    $interval = [int](Get-ConfigValue -Object (Get-ConfigValue $script:Config 'Posting' @{}) -Name 'CommentIntervalSeconds' -Default 30)
    if ($interval -lt 30) {
        throw 'CommentIntervalSeconds 不能小于 30，以避免触发平台频率限制。'
    }
    $resilience = Get-ConfigValue $script:Config 'Resilience' @{}
    $commentMin = [int](Get-ConfigValue $resilience 'CommentIntervalMinSeconds' $interval)
    $commentMax = [int](Get-ConfigValue $resilience 'CommentIntervalMaxSeconds' $interval)
    if ($commentMin -lt 30 -or $commentMax -lt $commentMin) {
        throw 'Resilience 的评论成功间隔无效：最小值不能小于 30，且最大值不能小于最小值。'
    }
    $failureMin = [int](Get-ConfigValue $resilience 'FailedRetryMinSeconds' (Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'FailedRetryIntervalSeconds' 35))
    $failureMax = [int](Get-ConfigValue $resilience 'FailedRetryMaxSeconds' $failureMin)
    if ($failureMin -lt 30 -or $failureMax -lt $failureMin) {
        throw 'Resilience 的失败重试间隔无效：最小值不能小于 30，且最大值不能小于最小值。'
    }
    $activityMin = [int](Get-ConfigValue $resilience 'IdleActivityMinSeconds' 2)
    $activityMax = [int](Get-ConfigValue $resilience 'IdleActivityMaxSeconds' 8)
    if ($activityMin -lt 1 -or $activityMax -lt $activityMin) {
        throw 'Resilience 的页面活动时长无效：最小值不能小于 1，且最大值不能小于最小值。'
    }
    $activityPauseMin = [int](Get-ConfigValue $resilience 'IdleActivityPauseMinSeconds' 8)
    $activityPauseMax = [int](Get-ConfigValue $resilience 'IdleActivityPauseMaxSeconds' 16)
    if ($activityPauseMin -lt 1 -or $activityPauseMax -lt $activityPauseMin) {
        throw 'Resilience 的页面活动间隔无效：最小值不能小于 1，且最大值不能小于最小值。'
    }
    $creation = Get-ConfigValue $script:Config 'TopicCreation' @{}
    $creationMax = [int](Get-ConfigValue $creation 'MaxAttempts' 3)
    if ($creationMax -lt 0 -or $creationMax -gt 20) {
        throw 'TopicCreation.MaxAttempts 必须在 0-20 之间；0 表示使用默认的 3 次。'
    }
    $creationRetryMin = [int](Get-ConfigValue $creation 'FailedRetryMinSeconds' 35)
    $creationRetryMax = [int](Get-ConfigValue $creation 'FailedRetryMaxSeconds' 90)
    if ($creationRetryMin -lt 30 -or $creationRetryMax -lt $creationRetryMin) {
        throw 'TopicCreation 的重试等待无效：最小值不能小于 30，且最大值不能小于最小值。'
    }
}

function Initialize-State {
    if (Test-Path -LiteralPath $script:StatePath) {
        $loaded = Read-JsonFile -Path $script:StatePath
        $likes = @(Get-ConfigValue -Object $loaded -Name 'likes' -Default @())
        $likeClicks = @(Get-ConfigValue -Object $loaded -Name 'likeClicks' -Default @())
        $comments = @(Get-ConfigValue -Object $loaded -Name 'comments' -Default @())
        $createdTopics = @(Get-ConfigValue -Object $loaded -Name 'createdTopics' -Default @())
        $completedCourses = @(Get-ConfigValue -Object $loaded -Name 'completedCourses' -Default @())
        $dailyActivity = Get-ConfigValue -Object $loaded -Name 'dailyActivity' -Default $null
        if ($null -eq $dailyActivity) {
            $dailyActivity = [pscustomobject]@{
                date    = ''
                entries = @()
            }
        }
        $script:State = [pscustomobject]@{
            likes            = $likes
            likeClicks       = $likeClicks
            comments         = $comments
            createdTopics    = $createdTopics
            completedCourses = $completedCourses
            dailyActivity    = $dailyActivity
        }
    }
    else {
        $script:State = [pscustomobject]@{
            likes            = @()
            likeClicks       = @()
            comments         = @()
            createdTopics    = @()
            completedCourses = @()
            dailyActivity    = [pscustomobject]@{
                date    = ''
                entries = @()
            }
        }
    }
}

function Save-State {
    Save-JsonFile -Path $script:StatePath -Value $script:State
}

function Initialize-DailyActivityState {
    if ($null -eq $script:State.PSObject.Properties['dailyActivity'] -or
        $null -eq $script:State.dailyActivity) {
        $script:State | Add-Member -NotePropertyName dailyActivity -NotePropertyValue ([pscustomobject]@{
            date    = ''
            entries = @()
        }) -Force
    }
    $today = Get-Date -Format 'yyyy-MM-dd'
    if ([string]$script:State.dailyActivity.date -ne $today) {
        $script:State.dailyActivity = [pscustomobject]@{
            date    = $today
            entries = @()
        }
    }
    $script:State.dailyActivity.entries = @(
        Get-ConfigValue $script:State.dailyActivity 'entries' @()
    )
}

function Get-DailyActivityEntry {
    param(
        [Parameter(Mandatory = $true)][string]$GroupId,
        [switch]$CreateIfMissing
    )
    Initialize-DailyActivityState
    $entries = @($script:State.dailyActivity.entries)
    foreach ($entry in $entries) {
        if ($null -ne $entry -and [string]$entry.groupId -eq $GroupId) {
            foreach ($propertyName in @('previewDocument', 'downloadDocument', 'viewExam', 'viewHomework', 'viewNotice', 'viewSurvey')) {
                if ($null -eq $entry.PSObject.Properties[$propertyName]) {
                    $entry | Add-Member -NotePropertyName $propertyName -NotePropertyValue $false
                }
            }
            return $entry
        }
    }
    if (-not $CreateIfMissing) {
        return $null
    }
    $entry = [pscustomobject]@{
        groupId     = $GroupId
        course      = $false
        like        = $false
        comment     = $false
        createTopic = $false
        previewDocument  = $false
        downloadDocument = $false
        viewExam         = $false
        viewHomework     = $false
        viewNotice       = $false
        viewSurvey       = $false
    }
    $entries += $entry
    $script:State.dailyActivity.entries = $entries
    return $entry
}

function Test-DailyActivityCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$GroupId,
        [Parameter(Mandatory = $true)][ValidateSet('course', 'like', 'comment', 'createTopic', 'previewDocument', 'downloadDocument', 'viewExam', 'viewHomework', 'viewNotice', 'viewSurvey')][string]$Action
    )
    $safety = Get-ConfigValue $script:Config 'Safety' @{}
    if (-not [bool](Get-ConfigValue $safety 'DailyActivityLimit' $true)) {
        return $false
    }
    $entry = Get-DailyActivityEntry -GroupId $GroupId
    if ($null -eq $entry) {
        return $false
    }
    return [bool]$entry.$Action
}

function Set-DailyActivityCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$GroupId,
        [Parameter(Mandatory = $true)][ValidateSet('course', 'like', 'comment', 'createTopic', 'previewDocument', 'downloadDocument', 'viewExam', 'viewHomework', 'viewNotice', 'viewSurvey')][string]$Action
    )
    $safety = Get-ConfigValue $script:Config 'Safety' @{}
    if (-not [bool](Get-ConfigValue $safety 'DailyActivityLimit' $true)) {
        return
    }
    $entry = Get-DailyActivityEntry -GroupId $GroupId -CreateIfMissing
    $entry.$Action = $true
    Save-State
}

function Get-WorkflowStepKey {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)]$Step
    )
    $type = [string](Get-ConfigValue $Step 'Type' '')
    $identity = [string](Get-ConfigValue $Step 'Url' '')
    if (-not $identity) {
        $identity = '{0}|{1}|{2}|{3}' -f
            [string](Get-ConfigValue $Step 'Title' ''),
            [string](Get-ConfigValue $Step 'Content' ''),
            [string](Get-ConfigValue $Step 'UseTitleLibrary' $false),
            [string](Get-ConfigValue $Step 'UseContentLibrary' $false)
    }
    return '{0}|{1}|{2}|{3}' -f $Group.GroupId, $Index, $type, $identity
}

function Save-WorkflowProgress {
    if ($null -eq $script:WorkflowProgress) {
        return
    }
    $script:WorkflowProgress.updatedAt = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $temporaryPath = $script:WorkflowProgressPath + '.tmp'
    $script:WorkflowProgress |
        ConvertTo-Json -Depth 10 |
        Set-Content -LiteralPath $temporaryPath -Encoding UTF8
    Move-Item -LiteralPath $temporaryPath -Destination $script:WorkflowProgressPath -Force
}

function Initialize-WorkflowProgress {
    $settings = Get-ResilienceSettings
    if ($settings.ResumeIncompleteRun -and
        (Test-Path -LiteralPath $script:WorkflowProgressPath)) {
        try {
            $loaded = Read-JsonFile -Path $script:WorkflowProgressPath
            $loadedStatus = [string](Get-ConfigValue $loaded 'status' '')
            if ($loadedStatus -eq 'Running') {
                $completed = @(Get-ConfigValue $loaded 'completedSteps' @())
                $unresolved = @(Get-ConfigValue $loaded 'unresolvedSteps' @())
                $blocked = @(Get-ConfigValue $loaded 'blockedSteps' @())
                $pending = @(Get-ConfigValue $loaded 'pendingComments' @())
                $script:WorkflowProgress = [pscustomobject]@{
                    runId            = [string](Get-ConfigValue $loaded 'runId' $script:RunId)
                    status           = 'Running'
                    startedAt        = [string](Get-ConfigValue $loaded 'startedAt' (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
                    updatedAt        = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
                    completedSteps   = $completed
                    unresolvedSteps  = $unresolved
                    blockedSteps     = $blocked
                    pendingComments  = $pending
                    lastGroupId      = [string](Get-ConfigValue $loaded 'lastGroupId' '')
                    lastStepIndex    = [int](Get-ConfigValue $loaded 'lastStepIndex' -1)
                    lastStepType     = [string](Get-ConfigValue $loaded 'lastStepType' '')
                    lastStepKey      = [string](Get-ConfigValue $loaded 'lastStepKey' '')
                    currentStatus    = 'Interrupted'
                    currentStartedAt = [string](Get-ConfigValue $loaded 'currentStartedAt' '')
                }
                $savedGroupId = [string]$script:WorkflowProgress.lastGroupId
                $savedStepIndex = [int]$script:WorkflowProgress.lastStepIndex
                $savedState = [string]$script:WorkflowProgress.currentStatus
                if ($savedGroupId -and $savedStepIndex -ge 0) {
                    $script:ResumeGroupId = $savedGroupId
                    $script:ResumeStepIndex = if ($savedState -eq 'Completed') {
                        $savedStepIndex + 1
                    }
                    else {
                        $savedStepIndex
                    }
                }
                Write-RunLog -Level WARN -Action progress -Message '检测到上次未正常完成的运行，将从已记录进度继续。' -Data @{
                    previousRunId = $script:WorkflowProgress.runId
                    completedCount = $completed.Count
                    pendingCount = $pending.Count
                    lastGroupId = [string]$script:WorkflowProgress.lastGroupId
                    lastStepIndex = [int]$script:WorkflowProgress.lastStepIndex
                }
                Save-WorkflowProgress
                return
            }
            if ($loadedStatus -in @('RunningWithDeferred', 'CompletedWithDeferred')) {
                $carriedPending = @(Get-ConfigValue $loaded 'pendingComments' @())
                $carriedBlocked = @(Get-ConfigValue $loaded 'blockedSteps' @())
                $topicCreation = Get-ConfigValue $script:Config 'TopicCreation' @{}
                if ([bool](Get-ConfigValue $topicCreation 'RetryUncertain' $false)) {
                    $carriedBlocked = @(
                        $carriedBlocked |
                            Where-Object { [string]$_ -notmatch '\|CreateTopic\|' }
                    )
                }
                $script:WorkflowProgress = [pscustomobject]@{
                    runId            = $script:RunId
                    status           = 'Running'
                    startedAt        = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
                    updatedAt        = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
                    completedSteps   = @()
                    unresolvedSteps  = @()
                    blockedSteps     = $carriedBlocked
                    pendingComments  = $carriedPending
                    lastGroupId      = ''
                    lastStepIndex    = -1
                    lastStepType     = ''
                    lastStepKey      = ''
                    currentStatus    = ''
                    currentStartedAt = ''
                }
                Write-RunLog -Level WARN -Action progress -Message '上次主流程已走完但存在延后项，本次将开始新一轮完整执行，不会跳过其余已完成步骤。' -Data @{
                    carriedPendingCount = $carriedPending.Count
                    carriedBlockedCount = $carriedBlocked.Count
                }
                $script:ResumeGroupId = ''
                $script:ResumeStepIndex = -1
                Save-WorkflowProgress
                return
            }
        }
        catch {
            Write-RunLog -Level WARN -Action progress -Message "读取上次进度失败，将开始新的运行：$($_.Exception.Message)"
        }
    }

    $script:WorkflowProgress = [pscustomobject]@{
        runId            = $script:RunId
        status           = 'Running'
        startedAt        = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        updatedAt        = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        completedSteps   = @()
        unresolvedSteps  = @()
        blockedSteps     = @()
        pendingComments  = @()
        lastGroupId      = ''
        lastStepIndex    = -1
        lastStepType     = ''
        lastStepKey      = ''
        currentStatus    = ''
        currentStartedAt = ''
    }
    $script:ResumeGroupId = ''
    $script:ResumeStepIndex = -1
    Save-WorkflowProgress
}

function Test-WorkflowStepRecorded {
    param([Parameter(Mandatory = $true)][string]$Key)
    return (@($script:WorkflowProgress.completedSteps) -contains $Key)
}

function Set-WorkflowStepRecorded {
    param([Parameter(Mandatory = $true)][string]$Key)
    $completed = @($script:WorkflowProgress.completedSteps)
    if ($completed -notcontains $Key) {
        $completed += $Key
    }
    $script:WorkflowProgress.completedSteps = $completed
    $script:WorkflowProgress.unresolvedSteps = @(
        @($script:WorkflowProgress.unresolvedSteps) |
            Where-Object { [string]$_ -ne $Key }
    )
    $script:WorkflowProgress.blockedSteps = @(
        @($script:WorkflowProgress.blockedSteps) |
            Where-Object { [string]$_ -ne $Key }
    )
    Save-WorkflowProgress
}

function Set-WorkflowStepUnresolved {
    param([Parameter(Mandatory = $true)][string]$Key)
    $unresolved = @($script:WorkflowProgress.unresolvedSteps)
    if ($unresolved -notcontains $Key) {
        $unresolved += $Key
    }
    $script:WorkflowProgress.unresolvedSteps = $unresolved
    Save-WorkflowProgress
}

function Test-WorkflowStepBlocked {
    param([Parameter(Mandatory = $true)][string]$Key)
    return (@($script:WorkflowProgress.blockedSteps) -contains $Key)
}

function Set-WorkflowStepBlocked {
    param([Parameter(Mandatory = $true)][string]$Key)
    $blocked = @($script:WorkflowProgress.blockedSteps)
    if ($blocked -notcontains $Key) {
        $blocked += $Key
    }
    $script:WorkflowProgress.blockedSteps = $blocked
    Set-WorkflowStepUnresolved -Key $Key
}

function Get-PendingWorkflowComment {
    param([Parameter(Mandatory = $true)][string]$Key)
    foreach ($entry in @($script:WorkflowProgress.pendingComments)) {
        if ($null -ne $entry -and [string]$entry.key -eq $Key) {
            return $entry
        }
    }
    return $null
}

function Set-PendingWorkflowComment {
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][string]$Comment,
        [bool]$UseLibrary = $false,
        [bool]$Uncertain = $false,
        [string]$Reason = ''
    )
    $items = @(
        @($script:WorkflowProgress.pendingComments) |
            Where-Object { $null -ne $_ -and [string]$_.key -ne $Key }
    )
    $items += [pscustomobject]@{
        key        = $Key
        comment    = $Comment
        useLibrary = $UseLibrary
        uncertain  = $Uncertain
        submittedAt = if ($Uncertain) { Get-Date -Format 'yyyy-MM-dd HH:mm:ss' } else { '' }
        reason      = $Reason
    }
    $script:WorkflowProgress.pendingComments = $items
    Save-WorkflowProgress
}

function Remove-PendingWorkflowComment {
    param([Parameter(Mandatory = $true)][string]$Key)
    $script:WorkflowProgress.pendingComments = @(
        @($script:WorkflowProgress.pendingComments) |
            Where-Object { $null -ne $_ -and [string]$_.key -ne $Key }
    )
    Save-WorkflowProgress
}

function Set-WorkflowProgressStatus {
    param(
        [Parameter(Mandatory = $true)][string]$Status,
        [int]$UnresolvedCount = 0
    )
    if ($null -eq $script:WorkflowProgress) {
        return
    }
    $script:WorkflowProgress.status = $Status
    Save-WorkflowProgress
    Write-RunLog -Action progress -Message "工作流进度已保存：$Status，延后项 $UnresolvedCount 个。"
}

function Test-LikeCompleted {
    param([Parameter(Mandatory = $true)][string]$Url)
    return (@($script:State.likes) -contains $Url)
}

function Test-CommentCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Comment
    )
    $key = $Url + "`n" + $Comment
    return $script:RunCompletedComments.ContainsKey($key)
}

function Test-LibraryCommentCompleted {
    param([Parameter(Mandatory = $true)][string]$Url)
    return $script:RunCompletedLibraryComments.ContainsKey($Url)
}

function Test-CreatedTopicCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$GroupId,
        [Parameter(Mandatory = $true)][string]$Title
    )
    $key = $GroupId + "`n" + $Title
    return $script:RunCompletedCreatedTopics.ContainsKey($key)
}

function Test-CourseCompletedInCurrentRun {
    param([Parameter(Mandatory = $true)][string]$Url)
    return $script:RunCompletedCourses.ContainsKey($Url)
}

function Set-LikeCompleted {
    param([Parameter(Mandatory = $true)][string]$Url)
    $likes = @($script:State.likes)
    if ($likes -notcontains $Url) {
        $likes += $Url
    }
    $script:State.likes = $likes
    Save-State
}

function Set-LikeClicked {
    param([Parameter(Mandatory = $true)][string]$Url)
    $items = @(
        @($script:State.likeClicks) |
            Where-Object { $null -ne $_ -and [string]$_.url -ne $Url }
    )
    $items += [pscustomobject]@{
        url       = $Url
        clickedAt = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    }
    $script:State.likeClicks = $items
    Save-State
}

function Test-LikeClickedToday {
    param([Parameter(Mandatory = $true)][string]$Url)
    $today = Get-Date -Format 'yyyy-MM-dd'
    foreach ($item in @($script:State.likeClicks)) {
        if ($null -ne $item -and
            [string]$item.url -eq $Url -and
            ([string]$item.clickedAt).StartsWith($today)) {
            return $true
        }
    }
    return $false
}

function Test-OtherLikeClickedToday {
    param([Parameter(Mandatory = $true)][string]$CurrentUrl)
    $today = Get-Date -Format 'yyyy-MM-dd'
    foreach ($item in @($script:State.likeClicks)) {
        if ($null -ne $item -and
            ([string]$item.clickedAt).StartsWith($today) -and
            [string]$item.url -ne $CurrentUrl) {
            return $true
        }
    }
    return $false
}

function Set-CommentCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Comment,
        [bool]$Library = $false
    )
    $comments = @($script:State.comments | Where-Object { $null -ne $_ })
    $comments += [pscustomobject]@{
        url      = $Url
        text     = $Comment
        library  = $Library
        postedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
    $script:State.comments = $comments
    if ($Library) {
        $script:RunCompletedLibraryComments[$Url] = $true
    }
    else {
        $script:RunCompletedComments[$Url + "`n" + $Comment] = $true
    }
    Save-State
}

function Set-CreatedTopicCompleted {
    param(
        [Parameter(Mandatory = $true)][string]$GroupId,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Url
    )
    $items = @($script:State.createdTopics)
    $already = $false
    foreach ($entry in $items) {
        if ($null -eq $entry) {
            continue
        }
        if ([string]$entry.groupId -eq $GroupId -and [string]$entry.title -eq $Title) {
            $already = $true
            break
        }
    }
    if (-not $already) {
        $items += [pscustomobject]@{
            groupId    = $GroupId
            title      = $Title
            url        = $Url
            createdAt  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        }
    }
    $script:State.createdTopics = $items
    $script:RunCompletedCreatedTopics[$GroupId + "`n" + $Title] = $true
    Save-State
}

function Set-CourseCompletedInCurrentRun {
    param([Parameter(Mandatory = $true)][string]$Url)
    $script:RunCompletedCourses[$Url] = $true
}

function Reset-RunCompletionState {
    $script:RunCompletedCourses = @{}
    $script:RunCompletedComments = @{}
    $script:RunCompletedLibraryComments = @{}
    $script:RunCompletedCreatedTopics = @{}
}

function Get-CommentLibraryPath {
    $settings = Get-ConfigValue $script:Config 'CommentLibrary' @{}
    $configured = [string](Get-ConfigValue $settings 'Path' 'Config\comments.txt')
    if ([System.IO.Path]::IsPathRooted($configured)) {
        return [System.IO.Path]::GetFullPath($configured)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $script:ProjectRoot $configured))
}

function Get-CommentLibraryEntries {
    $path = Get-CommentLibraryPath
    if (-not (Test-Path -LiteralPath $path)) {
        return @()
    }
    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
    $entries = @()
    $lineNumber = 0
    foreach ($rawLine in @(Get-Content -LiteralPath $path -Encoding UTF8)) {
        $lineNumber++
        $text = ([string]$rawLine).Trim()
        if (-not $text -or $text.StartsWith('#')) {
            continue
        }
        if ($text.Length -lt $minimum) {
            throw "评论库第 $lineNumber 行不足 $minimum 字：$text"
        }
        $entries += $text
    }
    return @($entries)
}

function Get-NextLibraryComment {
    $entries = @(Get-CommentLibraryEntries)
    if ($entries.Count -eq 0) {
        throw ("评论库为空，请先在编辑菜单中选择 [2] 编辑评论库。文件：{0}" -f (Get-CommentLibraryPath))
    }
    $settings = Get-ConfigValue $script:Config 'CommentLibrary' @{}
    $recentWindow = [int](Get-ConfigValue $settings 'RecentWindowSize' 2)
    $pool = @($entries | Where-Object { @($script:RecentLibraryComments) -notcontains $_ })
    if ($pool.Count -eq 0) {
        $pool = $entries
    }
    $selected = Get-Random -InputObject $pool
    $recent = @($script:RecentLibraryComments) + $selected
    if ($recentWindow -lt 0) {
        $recentWindow = 0
    }
    if ($recent.Count -gt $recentWindow) {
        $recent = @($recent | Select-Object -Last $recentWindow)
    }
    $script:RecentLibraryComments = @($recent)
    return [string]$selected
}

function Get-TopicTitleLibraryPath {
    $settings = Get-ConfigValue $script:Config 'TopicTitleLibrary' @{}
    $configured = [string](Get-ConfigValue $settings 'Path' 'Config\titles.txt')
    if ([System.IO.Path]::IsPathRooted($configured)) {
        return [System.IO.Path]::GetFullPath($configured)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $script:ProjectRoot $configured))
}

function Get-TopicTitleLibraryEntries {
    $path = Get-TopicTitleLibraryPath
    if (-not (Test-Path -LiteralPath $path)) {
        return @()
    }
    $entries = @()
    foreach ($rawLine in @(Get-Content -LiteralPath $path -Encoding UTF8)) {
        $text = ([string]$rawLine).Trim()
        if (-not $text -or $text.StartsWith('#')) {
            continue
        }
        $entries += $text
    }
    return @($entries)
}

function Get-NextTopicTitle {
    $entries = @(Get-TopicTitleLibraryEntries)
    if ($entries.Count -eq 0) {
        throw ("话题标题库为空，请先编辑标题库。文件：{0}" -f (Get-TopicTitleLibraryPath))
    }
    $settings = Get-ConfigValue $script:Config 'TopicTitleLibrary' @{}
    $recentWindow = [int](Get-ConfigValue $settings 'RecentWindowSize' 2)
    $pool = @($entries | Where-Object { @($script:RecentTopicTitles) -notcontains $_ })
    if ($pool.Count -eq 0) {
        $pool = $entries
    }
    $selected = Get-Random -InputObject $pool
    $recent = @($script:RecentTopicTitles) + $selected
    if ($recentWindow -lt 0) {
        $recentWindow = 0
    }
    if ($recent.Count -gt $recentWindow) {
        $recent = @($recent | Select-Object -Last $recentWindow)
    }
    $script:RecentTopicTitles = @($recent)
    return [string]$selected
}

function Get-DesktopChildren {
    $root = [System.Windows.Automation.AutomationElement]::RootElement
    return @($root.FindAll(
        [System.Windows.Automation.TreeScope]::Children,
        [System.Windows.Automation.Condition]::TrueCondition
    ))
}

function Get-Descendants {
    param(
        [Parameter(Mandatory = $true)]$Root,
        [Parameter(Mandatory = $true)]$ControlType
    )
    $condition = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
        $ControlType
    )
    return @($Root.FindAll(
        [System.Windows.Automation.TreeScope]::Descendants,
        $condition
    ))
}

function Find-ElementById {
    param(
        [Parameter(Mandatory = $true)]$Root,
        [Parameter(Mandatory = $true)][string]$AutomationId
    )
    $condition = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty,
        $AutomationId
    )
    return $Root.FindFirst(
        [System.Windows.Automation.TreeScope]::Descendants,
        $condition
    )
}

function Wait-ElementById {
    param(
        [Parameter(Mandatory = $true)]$Root,
        [Parameter(Mandatory = $true)][string]$AutomationId,
        [int]$TimeoutSeconds = 15
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $element = Find-ElementById -Root $Root -AutomationId $AutomationId
        if ($null -ne $element) {
            return $element
        }
        Wait-WithControl -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    throw "等待控件超时：AutomationId=$AutomationId"
}

function Get-ElementValue {
    param($Element)
    if ($null -eq $Element) {
        return ''
    }
    $pattern = $null
    if ($Element.TryGetCurrentPattern(
        [System.Windows.Automation.ValuePattern]::Pattern,
        [ref]$pattern
    )) {
        try {
            return [string]$pattern.Current.Value
        }
        catch {
        }
    }
    return [string]$Element.Current.Name
}

function Get-WindowAddress {
    param([Parameter(Mandatory = $true)]$Window)
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $id = [string](Get-ConfigValue $browser 'AddressBarAutomationId' 'address_bar')
    $bar = Find-ElementById -Root $Window -AutomationId $id
    if ($null -eq $bar) {
        return ''
    }
    return (Get-ElementValue -Element $bar).Trim()
}

function Activate-Window {
    param([Parameter(Mandatory = $true)]$Window)
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    if ($handle -eq [IntPtr]::Zero -or -not [NativeUi]::IsWindow($handle)) {
        throw '窗口已关闭或句柄无效。'
    }
    [void][NativeUi]::ShowWindow($handle, 9)
    [void][NativeUi]::BringWindowToTop($handle)
    [void][NativeUi]::SetForegroundWindow($handle)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        Wait-WithControl -Milliseconds 120
        if ([NativeUi]::GetForegroundWindow() -eq $handle) {
            Wait-WithControl -Milliseconds 200
            return
        }
        [void][NativeUi]::BringWindowToTop($handle)
        [void][NativeUi]::SetForegroundWindow($handle)
        if ($attempt -ge 3) {
            [NativeUi]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
            [void][NativeUi]::SetForegroundWindow($handle)
            [NativeUi]::keybd_event(0x12, 0, 0x0002, [UIntPtr]::Zero)
        }
    }
    Write-RunLog -Level WARN -Action window -Message ("目标窗口未能恢复到前台：{0}" -f $Window.Current.Name)
    throw ("无法把目标窗口切到前台：{0}" -f $Window.Current.Name)
}

function Maximize-TargetWindow {
    param([Parameter(Mandatory = $true)]$Window)
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    if ($handle -eq [IntPtr]::Zero -or -not [NativeUi]::IsWindow($handle)) {
        throw '窗口已关闭，无法最大化。'
    }
    [void][NativeUi]::ShowWindow($handle, 3)
    [void][NativeUi]::ForceForeground($handle)
    Wait-WithControl -Milliseconds 800
}

function Click-PointSafely {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][int]$X,
        [Parameter(Mandatory = $true)][int]$Y
    )
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    $deadline = (Get-Date).AddSeconds(10)
    for ($attempt = 1; $attempt -le 40 -and (Get-Date) -lt $deadline; $attempt++) {
        Activate-Window -Window $Window
        if ([NativeUi]::PointBelongsToWindow($handle, $X, $Y)) {
            [NativeUi]::LeftClick($X, $Y)
            Start-Sleep -Milliseconds 250
            return
        }
        if ($attempt -eq 1 -or ($attempt % 20) -eq 0) {
            Write-RunLog -Level WARN -Action mouse -Message "鼠标或窗口被切换，点击点 $X,$Y 暂未命中目标，正在重试。"
        }
        Wait-WithControl -Milliseconds 250
    }
    throw "多次重试后仍无法安全点击坐标 $X,$Y。"
}

function Test-PointHitsElement {
    param(
        [Parameter(Mandatory = $true)]$Element,
        [Parameter(Mandatory = $true)][int]$X,
        [Parameter(Mandatory = $true)][int]$Y
    )
    try {
        $targetId = $Element.GetRuntimeId() -join ','
        $hit = [System.Windows.Automation.AutomationElement]::FromPoint(
            (New-Object System.Windows.Point $X, $Y)
        )
        $current = $hit
        for ($level = 0; $level -lt 12 -and $null -ne $current; $level++) {
            $currentId = $current.GetRuntimeId() -join ','
            if ($currentId -eq $targetId) {
                return $true
            }
            if ($current.Current.ControlType -eq [System.Windows.Automation.ControlType]::Document) {
                break
            }
            $current = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($current)
        }
    }
    catch {
    }
    return $false
}

function Click-Element {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)]$Element
    )
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    $deadline = (Get-Date).AddSeconds(10)
    for ($attempt = 1; $attempt -le 40 -and (Get-Date) -lt $deadline; $attempt++) {
        Activate-Window -Window $Window
        try {
            $controlType = $Element.Current.ControlType
            if ($controlType -eq [System.Windows.Automation.ControlType]::Edit -or
                $controlType -eq [System.Windows.Automation.ControlType]::Document -or
                $controlType -eq [System.Windows.Automation.ControlType]::ComboBox) {
                $Element.SetFocus()
                Start-Sleep -Milliseconds 200
                return
            }
            $invokePattern = $null
            if ($Element.TryGetCurrentPattern(
                [System.Windows.Automation.InvokePattern]::Pattern,
                [ref]$invokePattern
            )) {
                $invokePattern.Invoke()
                Start-Sleep -Milliseconds 200
                return
            }
        }
        catch {
        }
        $rectangle = $Element.Current.BoundingRectangle
        if (-not $rectangle.IsEmpty -and $rectangle.Width -ge 1 -and $rectangle.Height -ge 1) {
            $xFractions = @(0.50, 0.20, 0.80, 0.08, 0.12, 0.30, 0.70, 0.92)
            $yFractions = @(0.50, 0.25, 0.75)
            foreach ($yFraction in $yFractions) {
                foreach ($xFraction in $xFractions) {
                    $x = [int]($rectangle.X + $rectangle.Width * $xFraction)
                    $y = [int]($rectangle.Y + $rectangle.Height * $yFraction)
                    if ([NativeUi]::PointBelongsToWindow($handle, $x, $y) -and
                        (Test-PointHitsElement -Element $Element -X $x -Y $y)) {
                        [NativeUi]::LeftClick($x, $y)
                        Start-Sleep -Milliseconds 250
                        return
                    }
                }
            }
        }
        if ($attempt -eq 1 -or ($attempt % 20) -eq 0) {
            Write-RunLog -Level WARN -Action mouse -Message '控件点击受到鼠标移动或窗口切换干扰，正在重新定位并重试。'
        }
        Wait-WithControl -Milliseconds 250
    }
    throw '多次重试后仍无法安全点击目标控件。'
}

function Set-ElementTextSafely {
    param(
        [Parameter(Mandatory = $true)]$Element,
        [Parameter(Mandatory = $true)][string]$Text
    )
    try {
        $scrollItem = $null
        if ($Element.TryGetCurrentPattern(
            [System.Windows.Automation.ScrollItemPattern]::Pattern,
            [ref]$scrollItem
        )) {
            $scrollItem.ScrollIntoView()
            Start-Sleep -Milliseconds 150
        }
    }
    catch {
    }
    $valuePattern = $null
    if ($Element.TryGetCurrentPattern(
        [System.Windows.Automation.ValuePattern]::Pattern,
        [ref]$valuePattern
    ) -and -not $valuePattern.Current.IsReadOnly) {
        try {
            $valuePattern.SetValue($Text)
            Start-Sleep -Milliseconds 150
            return
        }
        catch {
        }
    }
    $Element.SetFocus()
    [NativeUi]::CtrlKey(0x41)
    [System.Windows.Forms.Clipboard]::SetText($Text)
    [NativeUi]::CtrlKey(0x56)
    Start-Sleep -Milliseconds 150
}

function Invoke-ElementOrAncestor {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)]$Element
    )
    $current = $Element
    for ($level = 0; $level -lt 6 -and $null -ne $current; $level++) {
        try {
            $invoke = $null
            if ($current.TryGetCurrentPattern(
                [System.Windows.Automation.InvokePattern]::Pattern,
                [ref]$invoke
            )) {
                $invoke.Invoke()
                Start-Sleep -Milliseconds 200
                return $true
            }
            if ($current.Current.ControlType -eq [System.Windows.Automation.ControlType]::Document) {
                break
            }
            $current = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($current)
        }
        catch {
            break
        }
    }
    Click-Element -Window $Window -Element $Element
    return $true
}

function Test-WindowTitleMatchesHint {
    param(
        [string]$Title,
        [string]$Hint
    )
    if (-not $Hint) {
        return $false
    }
    foreach ($token in @($Hint -split '\|')) {
        $cleanToken = $token.Trim()
        if ($cleanToken -and $Title -like "*$cleanToken*") {
            return $true
        }
    }
    return $false
}

function Find-TargetWindow {
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $recognizerHint = [string](Get-ConfigValue $captcha 'RecognizerWindowTitleContains' '识图')
    $titleHint = [string](Get-ConfigValue $browser 'TargetWindowTitleContains' '')
    $urlPattern = [string](Get-ConfigValue $browser 'TargetUrlPattern' '^https?://[^/]+/group/\d+/')
    $windowClass = [string](Get-ConfigValue $browser 'WindowClassName' 'Chrome_WidgetWin_1')
    $fallback = $null
    foreach ($window in Get-DesktopChildren) {
        try {
            if ($window.Current.ClassName -ne $windowClass -or
                $window.Current.IsOffscreen) {
                continue
            }
            $name = [string]$window.Current.Name
            if (Test-WindowTitleMatchesHint -Title $name -Hint $recognizerHint) {
                continue
            }
            $address = Get-WindowAddress -Window $window
            if ($address -match $urlPattern) {
                return $window
            }
            if ($titleHint -and $name -like "*$titleHint*") {
                $fallback = $window
            }
        }
        catch {
        }
    }
    return $fallback
}

function Find-RecognizerWindow {
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $hint = [string](Get-ConfigValue $captcha 'RecognizerWindowTitleContains' '识图')
    $windowClass = [string](Get-ConfigValue $captcha 'RecognizerWindowClassName' 'Chrome_WidgetWin_1')
    $matches = @()
    foreach ($window in Get-DesktopChildren) {
        try {
            if ($window.Current.ClassName -ne $windowClass -or
                $window.Current.IsOffscreen) {
                continue
            }
            if (Test-WindowTitleMatchesHint -Title ([string]$window.Current.Name) -Hint $hint) {
                $rectangle = $window.Current.BoundingRectangle
                if ($rectangle.Width -gt 400 -and $rectangle.Height -gt 300) {
                    $matches += $window
                }
            }
        }
        catch {
        }
    }
    if ($matches.Count -gt 0) {
        $foregroundHandle = [NativeUi]::GetForegroundWindow()
        foreach ($match in $matches) {
            try {
                if ([IntPtr]$match.Current.NativeWindowHandle -eq $foregroundHandle) {
                    return $match
                }
            }
            catch {
            }
        }
        return $matches[0]
    }
    return $null
}

function Resolve-BrowserExecutable {
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $configured = [string](Get-ConfigValue $browser 'Executable' 'auto')
    $configured = [Environment]::ExpandEnvironmentVariables($configured)
    if ($configured -and $configured -ne 'auto') {
        if (Test-Path -LiteralPath $configured) {
            return [System.IO.Path]::GetFullPath($configured)
        }
        throw "配置的浏览器程序不存在：$configured"
    }

    $candidates = @()
    $roots = @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA) |
        Where-Object { $_ }
    foreach ($root in $roots) {
        $candidates += Join-Path $root 'Microsoft\Edge\Application\msedge.exe'
        $candidates += Join-Path $root 'Google\Chrome\Application\chrome.exe'
        $candidates += Join-Path $root 'BraveSoftware\Brave-Browser\Application\brave.exe'
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }
    foreach ($commandName in @('msedge.exe', 'chrome.exe', 'brave.exe')) {
        $command = Get-Command $commandName -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $command -and $command.Source) {
            return [string]$command.Source
        }
    }
    throw '未检测到可用的 Chromium 浏览器。请在配置中把 Browser.Executable 设置为浏览器程序的完整路径。'
}

function Open-BrowserWindow {
    param([Parameter(Mandatory = $true)][string]$Url)
    $executable = Resolve-BrowserExecutable
    Start-Process -FilePath $executable -ArgumentList '--new-window', $Url | Out-Null
}

function Ensure-TargetWindow {
    $window = Find-TargetWindow
    if ($null -ne $window) {
        $script:TargetWindow = $window
        return $window
    }
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $startUrl = ''
    if ($script:Groups.Count -gt 0) {
        $startUrl = [string]$script:Groups[0].StartUrl
    }
    if ([string]::IsNullOrWhiteSpace($startUrl)) {
        $startUrl = [string](Get-ConfigValue $browser 'StartupUrl' 'https://example.invalid/group/00000000/topics')
    }
    Write-RunLog -Level WARN -Action windows -Message '未找到已登录的目标网页窗口，正在打开新的浏览器窗口。'
    Open-BrowserWindow -Url $startUrl
    $deadline = (Get-Date).AddSeconds(25)
    do {
        Start-Sleep -Seconds 1
        $window = Find-TargetWindow
    } while ($null -eq $window -and (Get-Date) -lt $deadline)
    if ($null -eq $window) {
        throw '未找到目标网页窗口。请先在浏览器中打开并登录目标群组页面。'
    }
    $script:TargetWindow = $window
    return $window
}

function Ensure-RecognizerWindow {
    if ($null -ne $script:RecognizerWindow) {
        try {
            $existingHandle = [IntPtr]$script:RecognizerWindow.Current.NativeWindowHandle
            if ($existingHandle -ne [IntPtr]::Zero -and [NativeUi]::IsWindow($existingHandle)) {
                return $script:RecognizerWindow
            }
        }
        catch {
            $script:RecognizerWindow = $null
        }
    }
    $window = Find-RecognizerWindow
    if ($null -eq $window) {
        $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
        if (-not [bool](Get-ConfigValue $captcha 'AutoOpenRecognizer' $true)) {
            throw '未找到外部识图窗口。'
        }
        $url = [string](Get-ConfigValue $captcha 'RecognizerChatUrl' 'https://example.invalid/recognizer')
        Write-RunLog -Level WARN -Action recognizer -Message '未找到识图窗口，正在打开配置的识图网页。'
        Open-BrowserWindow -Url $url
        $deadline = (Get-Date).AddSeconds(30)
        do {
            Start-Sleep -Seconds 1
            $window = Find-RecognizerWindow
        } while ($null -eq $window -and (Get-Date) -lt $deadline)
    }
    if ($null -eq $window) {
        throw '未找到识图窗口。请先打开配置的识图网页并完成登录。'
    }
    $script:RecognizerWindow = $window
    return $window
}

function Wait-AddressContains {
    param(
        [Parameter(Mandatory = $true)][string]$Expected,
        [int]$TimeoutSeconds = 25
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $window = Find-TargetWindow
        if ($null -ne $window) {
            $script:TargetWindow = $window
            $address = Get-WindowAddress -Window $window
            if ($address -eq $Expected -or
                $address.StartsWith($Expected + '#') -or
                $address.StartsWith($Expected + '?')) {
                return $window
            }
        }
        Wait-WithControl -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "页面加载超时：$Expected"
}

function Initialize-TargetWindowLayout {
    param([Parameter(Mandatory = $true)]$Window)
    $handle = [IntPtr]$Window.Current.NativeWindowHandle
    if ($handle -eq [IntPtr]::Zero) {
        return
    }
    if ($script:TargetWindowPreparedHandle -eq $handle) {
        return
    }
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    Activate-Window -Window $Window
    if ([bool](Get-ConfigValue $browser 'MaximizeTargetWindow' $true)) {
        Maximize-TargetWindow -Window $Window
    }
    if ([bool](Get-ConfigValue $browser 'ResetZoomBeforeNavigation' $true)) {
        [NativeUi]::CtrlKey(0x30)
        Wait-WithControl -Milliseconds 300
    }
    $script:TargetWindowPreparedHandle = $handle
}

function Navigate-Target {
    param([Parameter(Mandatory = $true)][string]$Url)
    $window = Ensure-TargetWindow
    Initialize-TargetWindowLayout -Window $window
    $current = ''
    try {
        $current = Get-WindowAddress -Window $window
    }
    catch {
    }
    if ($current -eq $Url) {
        return $window
    }
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $addressId = [string](Get-ConfigValue $browser 'AddressBarAutomationId' 'address_bar')
    $timeout = [int](Get-ConfigValue $browser 'PageLoadTimeoutSeconds' 25)
    $expectedPath = ($Url -split '\?', 2)[0]
    $lastError = ''
    for ($navigationAttempt = 1; $navigationAttempt -le 3; $navigationAttempt++) {
        try {
            $window = Ensure-TargetWindow
            Initialize-TargetWindowLayout -Window $window
            $current = ''
            try {
                $current = Get-WindowAddress -Window $window
            }
            catch {
            }
            if ($current -eq $Url) {
                return $window
            }
            Activate-Window -Window $window
            $addressBar = Wait-ElementById -Root $window -AutomationId $addressId
            Click-Element -Window $window -Element $addressBar
            [NativeUi]::CtrlKey(0x41)
            [System.Windows.Forms.Clipboard]::SetText($Url)
            [NativeUi]::CtrlKey(0x56)
            Wait-WithControl -Milliseconds 200
            [NativeUi]::KeyTap(0x0D)
            Wait-WithControl -Milliseconds 800
            $window = Wait-AddressContains -Expected $expectedPath -TimeoutSeconds $timeout
            $script:TargetWindow = $window
            Wait-WithControl -Milliseconds 800
            Close-TransientOverlays -Window $window
            return $window
        }
        catch {
            if ($_.Exception.Message -eq '__USER_ABORT__') {
                throw
            }
            $lastError = $_.Exception.Message
            Write-RunLog -Level WARN -Action navigation -Message "页面导航受到窗口切换或鼠标操作影响（第 $navigationAttempt 次），正在重新定位并重试：$lastError"
            Wait-WithControl -Milliseconds 1000
        }
    }
    throw "页面导航重试 3 次后仍失败：$lastError"
}

function Test-SmallQrCoversControls {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)]$QrRect
    )
    foreach ($controlId in @('captcha_image', 'captcha_input', 'submit_button')) {
        $control = Find-ElementById -Root $Window -AutomationId $controlId
        if ($null -eq $control) {
            continue
        }
        try {
            $rect = $control.Current.BoundingRectangle
            if (-not $rect.IsEmpty -and
                $rect.X -lt $QrRect.Right -and
                $rect.Right -gt $QrRect.Left -and
                $rect.Y -lt $QrRect.Bottom -and
                $rect.Bottom -gt $QrRect.Top) {
                return $true
            }
        }
        catch {
        }
    }
    $textChecks = @(
        @{ Pattern = '回复'; Exact = $true },
        @{ Pattern = '^\s*点赞'; Exact = $false }
    )
    foreach ($check in $textChecks) {
        foreach ($match in @(Find-NamedElement -Window $Window -Pattern $check.Pattern -Exact:$check.Exact)) {
            try {
                $rect = $match.Element.Current.BoundingRectangle
                if (-not $rect.IsEmpty -and
                    $rect.X -lt $QrRect.Right -and
                    $rect.Right -gt $QrRect.Left -and
                    $rect.Y -lt $QrRect.Bottom -and
                    $rect.Bottom -gt $QrRect.Top) {
                    return $true
                }
            }
            catch {
            }
        }
    }
    return $false
}

function Close-TransientOverlays {
    param([Parameter(Mandatory = $true)]$Window)
    $bigOverlay = Find-ElementById -Root $Window -AutomationId 'erweima-bigger'
    if ($null -ne $bigOverlay) {
        try {
            $bigRect = $bigOverlay.Current.BoundingRectangle
            if (-not $bigOverlay.Current.IsOffscreen -and
                $bigRect.Width -gt 300 -and $bigRect.Height -gt 300) {
                Write-RunLog -Action overlay -Message '检测到整页二维码遮罩，先滚动到页面最底部。'
                [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 100)
                Wait-WithControl -Milliseconds 700
                $bigOverlay = Find-ElementById -Root $Window -AutomationId 'erweima-bigger'
                if ($null -ne $bigOverlay -and
                    -not $bigOverlay.Current.IsOffscreen -and
                    $bigOverlay.Current.BoundingRectangle.Width -gt 300) {
                    Write-RunLog -Action overlay -Message '滚动后整页二维码仍存在，点击窗口最大化按钮。'
                    Maximize-TargetWindow -Window $Window
                    Wait-WithControl -Milliseconds 700
                }
            }
        }
        catch {
        }
    }
    for ($round = 1; $round -le 3; $round++) {
        $closed = $false
        foreach ($automationId in @('erweima-bigger')) {
            $overlay = Find-ElementById -Root $Window -AutomationId $automationId
            if ($null -eq $overlay) {
                continue
            }
            try {
                $rect = $overlay.Current.BoundingRectangle
                if (-not $overlay.Current.IsOffscreen -and $rect.Width -gt 300 -and $rect.Height -gt 300) {
                    Write-RunLog -Action overlay -Message '检测到页面二维码推广遮罩，点击遮罩将其关闭。'
                    Click-Element -Window $Window -Element $overlay
                    Wait-WithControl -Milliseconds 700
                    $closed = $true
                }
            }
            catch {
            }
        }
        if (-not $closed) {
            break
        }
    }
    $smallQr = Find-ElementById -Root $Window -AutomationId 'erweima-img'
    if ($null -ne $smallQr) {
        try {
            $qrRect = $smallQr.Current.BoundingRectangle
            if (-not $smallQr.Current.IsOffscreen -and
                $qrRect.Width -ge 100 -and $qrRect.Height -ge 100) {
                $coveredControls = @()
                foreach ($controlId in @('captcha_image', 'captcha_input', 'submit_button')) {
                    $control = Find-ElementById -Root $Window -AutomationId $controlId
                    if ($null -ne $control) {
                        try {
                            $controlRect = $control.Current.BoundingRectangle
                            if (-not $controlRect.IsEmpty -and
                                $controlRect.X -lt $qrRect.Right -and
                                $controlRect.Right -gt $qrRect.Left -and
                                $controlRect.Y -lt $qrRect.Bottom -and
                                $controlRect.Bottom -gt $qrRect.Top) {
                                $coveredControls += $controlId
                            }
                        }
                        catch {
                        }
                    }
                }
                foreach ($replyMatch in @(Find-NamedElement -Window $Window -Pattern '回复' -Exact)) {
                    try {
                        $replyRect = $replyMatch.Element.Current.BoundingRectangle
                        if (-not $replyRect.IsEmpty -and
                            $replyRect.X -lt $qrRect.Right -and
                            $replyRect.Right -gt $qrRect.Left -and
                            $replyRect.Y -lt $qrRect.Bottom -and
                            $replyRect.Bottom -gt $qrRect.Top) {
                            $coveredControls += 'reply'
                            break
                        }
                    }
                    catch {
                    }
                }
                foreach ($likeMatch in @(Find-NamedElement -Window $Window -Pattern '^\s*点赞')) {
                    try {
                        $likeRect = $likeMatch.Element.Current.BoundingRectangle
                        if (-not $likeRect.IsEmpty -and
                            $likeRect.X -lt $qrRect.Right -and
                            $likeRect.Right -gt $qrRect.Left -and
                            $likeRect.Y -lt $qrRect.Bottom -and
                            $likeRect.Bottom -gt $qrRect.Top) {
                            $coveredControls += 'like'
                            break
                        }
                    }
                    catch {
                    }
                }
                if ($coveredControls.Count -gt 0) {
                    Write-RunLog -Action overlay -Message '二维码遮挡操作控件，先将页面滚动到最底部。'
                    [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 100)
                    Wait-WithControl -Milliseconds 700
                    $smallQr = Find-ElementById -Root $Window -AutomationId 'erweima-img'
                    if ($null -eq $smallQr -or $smallQr.Current.IsOffscreen) {
                        return
                    }
                    $qrRect = $smallQr.Current.BoundingRectangle
                    if (Test-SmallQrCoversControls -Window $Window -QrRect $qrRect) {
                        Write-RunLog -Action overlay -Message '滚动到底部后仍被二维码遮挡，点击窗口最大化按钮。'
                        Maximize-TargetWindow -Window $Window
                        Wait-WithControl -Milliseconds 700
                        $smallQr = Find-ElementById -Root $Window -AutomationId 'erweima-img'
                        if ($null -eq $smallQr -or $smallQr.Current.IsOffscreen) {
                            return
                        }
                        $qrRect = $smallQr.Current.BoundingRectangle
                        if (-not (Test-SmallQrCoversControls -Window $Window -QrRect $qrRect)) {
                            return
                        }
                    }
                }
                $closeX = [int]($qrRect.Right - 24)
                $closeY = [int]($qrRect.Top - 15)
                Write-RunLog -Action overlay -Message '检测到右下角悬浮二维码，正在点击其折叠按钮。'
                Click-PointSafely -Window $Window -X $closeX -Y $closeY
                Wait-WithControl -Milliseconds 600
                $stillQr = Find-ElementById -Root $Window -AutomationId 'erweima-img'
                if ($null -ne $stillQr -and -not $stillQr.Current.IsOffscreen) {
                    Click-PointSafely -Window $Window -X $closeX -Y $closeY
                    Wait-WithControl -Milliseconds 600
                }
            }
        }
        catch {
        }
    }
}

function Test-ElementAppearsOrange {
    param([Parameter(Mandatory = $true)]$Element)
    try {
        $rect = $Element.Current.BoundingRectangle
        if ($rect.IsEmpty -or $rect.Width -lt 10 -or $rect.Height -lt 8) {
            return $false
        }
        $width = [int]$rect.Width
        $height = [int]$rect.Height
        $bitmap = New-Object System.Drawing.Bitmap $width, $height
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.CopyFromScreen([int]$rect.X, [int]$rect.Y, 0, 0, $bitmap.Size)
            $orange = 0
            $total = 0
            for ($y = 0; $y -lt $height; $y += 2) {
                for ($x = 0; $x -lt $width; $x += 2) {
                    $pixel = $bitmap.GetPixel($x, $y)
                    $total++
                    if ($pixel.R -gt 175 -and
                        ($pixel.R - $pixel.G) -gt 25 -and
                        ($pixel.R - $pixel.B) -gt 60) {
                        $orange++
                    }
                }
            }
            return ($total -gt 0 -and ($orange / $total) -gt 0.05)
        }
        finally {
            $graphics.Dispose()
            $bitmap.Dispose()
        }
    }
    catch {
        return $false
    }
}

function Get-TextElements {
    param([Parameter(Mandatory = $true)]$Window)
    return @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Text))
}

function Find-NamedElement {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [switch]$Exact,
        [switch]$AllowOffscreen
    )
    $foundItems = @()
    foreach ($element in Get-TextElements -Window $Window) {
        try {
            if (-not $AllowOffscreen -and $element.Current.IsOffscreen) {
                continue
            }
            $name = [string]$element.Current.Name
            $matched = if ($Exact) { $name.Trim() -eq $Pattern } else { $name -match $Pattern }
            if ($matched) {
                $rectangle = $element.Current.BoundingRectangle
                $foundItems += [pscustomobject]@{
                    Element = $element
                    Y       = $rectangle.Y
                    X       = $rectangle.X
                    Name    = $name
                }
            }
        }
        catch {
        }
    }
    return @($foundItems | Sort-Object Y, X)
}

function Wait-NamedElement {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [switch]$Exact,
        [switch]$AllowOffscreen,
        [int]$TimeoutSeconds = 15
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $match = Find-NamedElement -Window $Window -Pattern $Pattern -Exact:$Exact -AllowOffscreen:$AllowOffscreen | Select-Object -First 1
        if ($null -ne $match) {
            return $match.Element
        }
        Wait-WithControl -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    throw "等待页面文字超时：$Pattern"
}

function Test-CommentVisible {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Comment
    )
    $needle = [regex]::Replace($Comment, '\s+', '')
    $types = @(
        [System.Windows.Automation.ControlType]::Text,
        [System.Windows.Automation.ControlType]::Hyperlink
    )
    foreach ($type in $types) {
        foreach ($element in @(Get-Descendants -Root $Window -ControlType $type)) {
            try {
                $name = [regex]::Replace([string]$element.Current.Name, '\s+', '')
                if ($name.Contains($needle)) {
                    return $true
                }
            }
            catch {
            }
        }
    }
    return $false
}

function Get-FormError {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$AutomationId
    )
    $element = Find-ElementById -Root $Window -AutomationId $AutomationId
    if ($null -eq $element) {
        return ''
    }
    $parts = @()
    try {
        $value = Get-ElementValue -Element $element
        if ($value.Trim()) {
            $parts += $value.Trim()
        }
    }
    catch {
    }
    try {
        foreach ($child in @($element.FindAll(
            [System.Windows.Automation.TreeScope]::Descendants,
            [System.Windows.Automation.Condition]::TrueCondition
        ))) {
            $name = [string]$child.Current.Name
            if ($name.Trim() -and $parts -notcontains $name.Trim()) {
                $parts += $name.Trim()
            }
        }
    }
    catch {
    }
    return ($parts -join ' ').Trim()
}

function Navigate-LastReplyPage {
    param([Parameter(Mandatory = $true)]$Window)
    try {
        Activate-Window -Window $Window
        Set-DocumentScrollPercent -Window $Window -VerticalPercent 100
        Close-TransientOverlays -Window $Window
        Wait-WithControl -Milliseconds 700
    }
    catch {
        if ($_.Exception.Message -eq '__USER_ABORT__') {
            throw
        }
    }
    $pageLinks = @()
    foreach ($element in @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Hyperlink))) {
        try {
            $name = ([string]$element.Current.Name).Trim()
            if ($name -match '^\d{1,4}$' -and
                -not $element.Current.IsOffscreen -and
                $element.Current.IsEnabled) {
                $pageLinks += [pscustomobject]@{
                    Number  = [int]$name
                    Element = $element
                }
            }
        }
        catch {
        }
    }
    if ($pageLinks.Count -eq 0) {
        return $false
    }
    $last = $pageLinks | Sort-Object Number -Descending | Select-Object -First 1
    try {
        $invoke = $null
        if ($last.Element.TryGetCurrentPattern(
            [System.Windows.Automation.InvokePattern]::Pattern,
            [ref]$invoke
        )) {
            $invoke.Invoke()
        }
        else {
            Click-Element -Window $Window -Element $last.Element
        }
        Wait-WithControl -Milliseconds 2000
        return $true
    }
    catch {
        return $false
    }
}

function Test-CommentAlreadyPresent {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Comment
    )
    try {
        Activate-Window -Window $Window
        Set-DocumentScrollPercent -Window $Window -VerticalPercent 100
        Close-TransientOverlays -Window $Window
        Wait-WithControl -Milliseconds 900
        if (Test-CommentVisible -Window $Window -Comment $Comment) {
            return $true
        }
        if (Navigate-LastReplyPage -Window $Window) {
            Wait-WithControl -Milliseconds 1200
            Close-TransientOverlays -Window $Window
            return (Test-CommentVisible -Window $Window -Comment $Comment)
        }
    }
    catch {
        if ($_.Exception.Message -eq '__USER_ABORT__') {
            throw
        }
    }
    return $false
}

function Set-DocumentScrollPercent {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][double]$VerticalPercent
    )
    Activate-Window -Window $Window
    $document = @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Document)) |
        Select-Object -First 1
    if ($null -ne $document) {
        $scrollPattern = $null
        if ($document.TryGetCurrentPattern(
            [System.Windows.Automation.ScrollPattern]::Pattern,
            [ref]$scrollPattern
        ) -and $scrollPattern.Current.VerticallyScrollable) {
            try {
                $scrollPattern.SetScrollPercent(-1, $VerticalPercent)
                Wait-WithControl -Milliseconds 800
                return $true
            }
            catch {
            }
        }
    }
    $windowRect = $Window.Current.BoundingRectangle
    $focusTarget = $null
    foreach ($element in Get-TextElements -Window $Window) {
        try {
            $name = [string]$element.Current.Name
            $rect = $element.Current.BoundingRectangle
            if (-not $element.Current.IsOffscreen -and
                $name.Trim().Length -ge 20 -and
                $rect.Width -ge 80 -and
                $rect.Height -ge 12 -and
                $rect.Y -gt ($windowRect.Y + 100) -and
                ($rect.Y + $rect.Height) -lt ($windowRect.Y + $windowRect.Height - 50)) {
                $focusTarget = $element
                break
            }
        }
        catch {
        }
    }
    if ($null -ne $focusTarget) {
        $rect = $focusTarget.Current.BoundingRectangle
        $x = [int]($rect.X + [Math]::Min(80, $rect.Width / 2))
        $y = [int]($rect.Y + [Math]::Min(12, $rect.Height / 2))
        $handle = [IntPtr]$Window.Current.NativeWindowHandle
        if ([NativeUi]::PointBelongsToWindow($handle, $x, $y)) {
            Click-PointSafely -Window $Window -X $x -Y $y
        }
    }
    if ($VerticalPercent -le 0) {
        for ($page = 0; $page -lt 25; $page++) {
            [NativeUi]::KeyTap(0x21)
            Start-Sleep -Milliseconds 35
        }
    }
    else {
        for ($page = 0; $page -lt 25; $page++) {
            [NativeUi]::KeyTap(0x22)
            Start-Sleep -Milliseconds 35
        }
    }
    Wait-WithControl -Milliseconds 1000
    return $true
}

function Wait-ReplyOutcome {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Comment,
        [string]$TopicUrl = '',
        [int]$TimeoutSeconds = 30,
        [string]$PreviousError = ''
    )
    Wait-WithControl -Milliseconds 1500
    $started = Get-Date
    $deadline = $started.AddSeconds($TimeoutSeconds)
    $nextRefresh = $started.AddSeconds(4)
    $refreshes = 0
    $lastError = ''
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $errorId = [string](Get-ConfigValue $captcha 'ErrorAutomationId' 'form_error')
    do {
        try {
            $window = Find-TargetWindow
            if ($null -ne $window) {
                $script:TargetWindow = $window
            }
        }
        catch {
        }
        if (Test-CommentVisible -Window $script:TargetWindow -Comment $Comment) {
            return [pscustomobject]@{ Status = 'Success'; Error = '' }
        }
        if ($TopicUrl) {
            try {
                $pageHtml = Get-WebGroupWebContent -Url $TopicUrl
                $pageText = [System.Net.WebUtility]::HtmlDecode(
                    [regex]::Replace($pageHtml, '<[^>]+>', ' ')
                )
                $compactPageText = [regex]::Replace($pageText, '\s+', '')
                $compactComment = [regex]::Replace($Comment, '\s+', '')
                if ($compactPageText.Contains($compactComment)) {
                    return [pscustomobject]@{ Status = 'Success'; Error = '' }
                }
            }
            catch {
            }
        }
        $lastError = Get-FormError -Window $script:TargetWindow -AutomationId $errorId
        if (-not $lastError) {
            foreach ($textElement in @(Get-TextElements -Window $script:TargetWindow)) {
                try {
                    if (-not $textElement.Current.IsOffscreen -and
                        [string]$textElement.Current.Name -match '验证码错误|验证码不正确|验证码已失效|回帖间隔|稍后再发|提交失败|发布失败|内容不能为空') {
                        $lastError = ([string]$textElement.Current.Name).Trim()
                        break
                    }
                }
                catch {
                }
            }
        }
        $elapsed = ((Get-Date) - $started).TotalSeconds
        if ($lastError -and ($lastError -ne $PreviousError -or $elapsed -ge 8)) {
            return [pscustomobject]@{ Status = 'Failed'; Error = $lastError }
        }
        if ($refreshes -lt 3 -and (Get-Date) -ge $nextRefresh) {
            try {
                [void](Navigate-LastReplyPage -Window $script:TargetWindow)
            }
            catch {
            }
            $refreshes++
            $nextRefresh = (Get-Date).AddSeconds(8)
        }
        Wait-WithControl -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if ($lastError) {
        return [pscustomobject]@{ Status = 'Failed'; Error = $lastError }
    }
    return [pscustomobject]@{
        Status = 'Uncertain'
        Error  = '提交后未检测到评论，也未读取到明确错误。'
    }
}

function Get-RecognizerRows {
    param([Parameter(Mandatory = $true)]$Window)
    $rows = @()
    foreach ($element in Get-TextElements -Window $Window) {
        try {
            $name = ([string]$element.Current.Name).Trim()
            if ($name -and $name.Length -le 180) {
                $rectangle = $element.Current.BoundingRectangle
                $rows += [pscustomobject]@{
                    Text = $name
                    Y    = $rectangle.Y
                }
            }
        }
        catch {
        }
    }
    $counts = @{}
    foreach ($row in $rows) {
        if ($counts.ContainsKey($row.Text)) {
            $counts[$row.Text]++
        }
        else {
            $counts[$row.Text] = 1
        }
    }
    return [pscustomobject]@{ Rows = $rows; Counts = $counts }
}

function ConvertTo-CaptchaCode {
    param([Parameter(Mandatory = $true)][string]$RawText)
    $value = $RawText.Normalize([System.Text.NormalizationForm]::FormKC).ToUpperInvariant()
    $value = [regex]::Replace($value, '\s+', '')
    $value = $value.Replace('>', '7').Replace('<', '7').Replace('!', '1').Replace('|', '1')
    $tokens = [regex]::Matches($value, '(?<![A-Z0-9])[A-Z0-9]{4}(?![A-Z0-9])')
    foreach ($token in $tokens) {
        if ($token.Value -notin @('CODE', 'TEXT', 'THIS', 'THAT', 'WITH', 'FROM', 'IMAGE')) {
            return $token.Value
        }
    }
    $plain = [regex]::Replace($value, '[^A-Z0-9]', '')
    if ($plain.Length -eq 4) {
        return $plain
    }
    throw "无法从识图结果中提取四位验证码：$RawText"
}

function Focus-RecognizerInput {
    param([Parameter(Mandatory = $true)]$Window)
    $windowRect = $Window.Current.BoundingRectangle
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $addressBarId = [string](Get-ConfigValue $browser 'AddressBarAutomationId' 'address_bar')
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $candidates = @()
    foreach ($edit in @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Edit))) {
        try {
            $rect = $edit.Current.BoundingRectangle
            if ($edit.Current.AutomationId -ne $addressBarId -and
                -not $edit.Current.IsOffscreen -and
                $rect.Width -gt 180 -and
                $rect.Height -gt 15 -and
                $rect.Y -gt ($windowRect.Y + $windowRect.Height * 0.25)) {
                $candidates += [pscustomobject]@{
                    Element = $edit
                    Area    = $rect.Width * $rect.Height
                    Y       = $rect.Y
                }
            }
        }
        catch {
        }
    }
    if ($candidates.Count -gt 0) {
        $input = $candidates | Sort-Object Y -Descending | Select-Object -First 1
        $rectangle = $input.Element.Current.BoundingRectangle
        if (-not $rectangle.IsEmpty -and $rectangle.Width -ge 1 -and $rectangle.Height -ge 1) {
            $x = [int]($rectangle.X + $rectangle.Width / 2)
            $y = [int]($rectangle.Y + $rectangle.Height / 2)
            Click-PointSafely -Window $Window -X $x -Y $y
            return
        }
        Click-Element -Window $Window -Element $input.Element
        return
    }
    $placeholderPattern = [string](Get-ConfigValue $captcha 'RecognizerInputPlaceholderPattern' '发消息|按住空格|输入消息|询问|Message|Ask')
    $placeholder = Find-NamedElement -Window $Window -Pattern $placeholderPattern | Select-Object -Last 1
    if ($null -ne $placeholder) {
        try {
            $rectangle = $placeholder.Element.Current.BoundingRectangle
            if (-not $rectangle.IsEmpty -and $rectangle.Width -ge 40 -and $rectangle.Height -ge 10) {
                $x = [int]($rectangle.X + $rectangle.Width / 2)
                $y = [int]($rectangle.Y + $rectangle.Height / 2)
                Click-PointSafely -Window $Window -X $x -Y $y
                return
            }
        }
        catch {
        }
    }
    $xPercent = [double](Get-ConfigValue $captcha 'InputXPercent' 50)
    $yPercent = [double](Get-ConfigValue $captcha 'InputYPercent' 88)
    $x = [int]($windowRect.X + $windowRect.Width * $xPercent / 100)
    $y = [int]($windowRect.Y + $windowRect.Height * $yPercent / 100)
    Click-PointSafely -Window $Window -X $x -Y $y
}

function Save-CaptchaImage {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)]$CaptchaElement,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $rect = $CaptchaElement.Current.BoundingRectangle
    if ($rect.IsEmpty -or $rect.Width -lt 40 -or $rect.Height -lt 20) {
        throw '验证码图片区域无效。'
    }
    try {
        $scrollItem = $null
        if ($CaptchaElement.TryGetCurrentPattern(
            [System.Windows.Automation.ScrollItemPattern]::Pattern,
            [ref]$scrollItem
        )) {
            $scrollItem.ScrollIntoView()
        }
        else {
            [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 100)
        }
    }
    catch {
        try {
            [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 100)
        }
        catch {
        }
    }
    Activate-Window -Window $Window
    Wait-WithControl -Milliseconds 700
    $rect = $CaptchaElement.Current.BoundingRectangle
    if ($rect.IsEmpty -or $rect.Width -lt 40 -or $rect.Height -lt 20) {
        throw '验证码图片滚动到可见区域后仍无法读取区域。'
    }
    $margin = 5
    $sourceX = [int]$rect.X - $margin
    $sourceY = [int]$rect.Y - $margin
    $sourceW = [int]($rect.Width + 2 * $margin)
    $sourceH = [int]($rect.Height + 2 * $margin)
    $sourceBitmap = New-Object System.Drawing.Bitmap $sourceW, $sourceH
    $sourceGraphics = [System.Drawing.Graphics]::FromImage($sourceBitmap)
    try {
        $sourceGraphics.CopyFromScreen($sourceX, $sourceY, 0, 0, $sourceBitmap.Size)
    }
    finally {
        $sourceGraphics.Dispose()
    }
    try {
        $gray = New-Object 'int[,]' $sourceW, $sourceH
        $darkPixels = 0
        $brightPixels = 0
        $sampledPixels = 0
        for ($y = 0; $y -lt $sourceH; $y++) {
            for ($x = 0; $x -lt $sourceW; $x++) {
                $pixel = $sourceBitmap.GetPixel($x, $y)
                $gray[$x, $y] = [int](0.299 * $pixel.R + 0.587 * $pixel.G + 0.114 * $pixel.B)
                if ((($x + $y) % 2) -eq 0) {
                    $sampledPixels++
                    $sum = [int]$pixel.R + [int]$pixel.G + [int]$pixel.B
                    if ($sum -le 24) { $darkPixels++ }
                    if ($sum -ge 741) { $brightPixels++ }
                }
            }
        }
        if ($sampledPixels -gt 0 -and
            ($darkPixels -ge ($sampledPixels * 0.70) -or
             $brightPixels -ge ($sampledPixels * 0.995))) {
            throw '验证码截图区域为纯黑或纯白，已取消识图。'
        }
        $cleaned = New-Object System.Drawing.Bitmap $sourceW, $sourceH
        for ($y = 0; $y -lt $sourceH; $y++) {
            for ($x = 0; $x -lt $sourceW; $x++) {
                $values = New-Object 'int[]' 9
                $index = 0
                for ($dy = -1; $dy -le 1; $dy++) {
                    for ($dx = -1; $dx -le 1; $dx++) {
                        $sx = [Math]::Max(0, [Math]::Min($sourceW - 1, $x + $dx))
                        $sy = [Math]::Max(0, [Math]::Min($sourceH - 1, $y + $dy))
                        $values[$index++] = $gray[$sx, $sy]
                    }
                }
                [Array]::Sort($values)
                $value = if ($values[4] -lt 145) { 0 } else { 255 }
                $cleaned.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($value, $value, $value))
            }
        }
        $borderW = $sourceW + 12
        $borderH = $sourceH + 12
        $bordered = New-Object System.Drawing.Bitmap $borderW, $borderH
        $borderGraphics = [System.Drawing.Graphics]::FromImage($bordered)
        $borderGraphics.Clear([System.Drawing.Color]::White)
        $borderGraphics.DrawImage($cleaned, 6, 6, $sourceW, $sourceH)
        $borderGraphics.Dispose()
        $cleaned.Dispose()
        $scale = 4
        $scaled = New-Object System.Drawing.Bitmap ($borderW * $scale), ($borderH * $scale)
        $scaledGraphics = [System.Drawing.Graphics]::FromImage($scaled)
        $scaledGraphics.Clear([System.Drawing.Color]::White)
        $scaledGraphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $scaledGraphics.DrawImage($bordered, 0, 0, $scaled.Width, $scaled.Height)
        $scaledGraphics.Dispose()
        $bordered.Dispose()
        $scaled.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
        $scaled.Dispose()
    }
    finally {
        $sourceBitmap.Dispose()
    }
}

function Get-NewRecognizerCode {
    param(
        [Parameter(Mandatory = $true)]$Snapshot,
        [Parameter(Mandatory = $true)]$Before
    )
    $newRows = @()
    foreach ($group in @($Snapshot.Rows | Group-Object Text)) {
        $old = 0
        if ($Before.Counts.ContainsKey($group.Name)) {
            $old = [int]$Before.Counts[$group.Name]
        }
        if ($group.Count -gt $old) {
            $newRows += ($group.Group | Sort-Object Y | Select-Object -Last 1)
        }
    }
    $candidates = @(
        $newRows |
            Where-Object {
                $_.Text -notmatch '^(\d{1,2}:\d{2}|今天|昨天|前天)' -and
                $_.Text -notmatch '^(图片|发送|上传|复制|重新生成|停止生成)'
            } |
            Sort-Object Y -Descending
    )
    foreach ($candidate in $candidates) {
        try {
            $code = ConvertTo-CaptchaCode -RawText $candidate.Text
            Write-RunLog -Level SUCCESS -Action captcha -Message "外部识图成功：$code" -Data @{
                raw = $candidate.Text
                code = $code
            }
            return $code
        }
        catch {
        }
    }
    return ''
}

function Get-CodeFromExternal {
    param(
        [Parameter(Mandatory = $true)]$TargetWindow,
        [Parameter(Mandatory = $true)]$CaptchaElement,
        [Parameter(Mandatory = $true)][string]$ImagePath
    )
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $recognizer = Ensure-RecognizerWindow
    $recognizerHandle = [IntPtr]$recognizer.Current.NativeWindowHandle
    if ($null -ne $script:PendingRecognizerBefore -and
        $script:PendingRecognizerHandle -eq $recognizerHandle) {
        $lateSnapshot = Get-RecognizerRows -Window $recognizer
        $lateCode = Get-NewRecognizerCode -Snapshot $lateSnapshot -Before $script:PendingRecognizerBefore
        if ($lateCode) {
            $script:PendingRecognizerBefore = $null
            $script:PendingRecognizerHandle = [IntPtr]::Zero
            Write-RunLog -Action captcha -Message '已复用上一轮迟到返回的验证码。'
            return $lateCode
        }
        $script:PendingRecognizerBefore = $null
        $script:PendingRecognizerHandle = [IntPtr]::Zero
    }
    Save-CaptchaImage -Window $TargetWindow -CaptchaElement $CaptchaElement -Path $ImagePath
    $before = Get-RecognizerRows -Window $recognizer
    $image = [System.Drawing.Image]::FromFile($ImagePath)
    try {
        [System.Windows.Forms.Clipboard]::SetImage($image)
    }
    finally {
        $image.Dispose()
    }
    Activate-Window -Window $recognizer
    Focus-RecognizerInput -Window $recognizer
    [NativeUi]::CtrlKey(0x56)
    $pasteWait = [int](Get-ConfigValue $captcha 'AfterPasteWaitMilliseconds' 2500)
    Wait-WithControl -Milliseconds $pasteWait
    $recognizerPrompt = [string](Get-ConfigValue $captcha 'RecognizerPrompt' '请只输出图片中的四个大写字母或数字，不要解释。')
    if ($recognizerPrompt) {
        [System.Windows.Forms.Clipboard]::SetText($recognizerPrompt)
        [NativeUi]::CtrlKey(0x56)
        Wait-WithControl -Milliseconds 400
    }
    [NativeUi]::KeyTap(0x0D)
    $timeout = [int](Get-ConfigValue $captcha 'TimeoutSeconds' 120)
    $deadline = (Get-Date).AddSeconds($timeout)
    do {
        Wait-WithControl -Milliseconds 500
        $snapshot = Get-RecognizerRows -Window $recognizer
        $code = Get-NewRecognizerCode -Snapshot $snapshot -Before $before
        if ($code) {
            $script:PendingRecognizerBefore = $null
            $script:PendingRecognizerHandle = [IntPtr]::Zero
            return $code
        }
    } while ((Get-Date) -lt $deadline)
    $script:PendingRecognizerBefore = $before
    $script:PendingRecognizerHandle = $recognizerHandle
    throw "等待外部识图返回验证码超时（$timeout 秒）。"
}

function Request-CaptchaCode {
    param(
        [Parameter(Mandatory = $true)]$TargetWindow,
        [Parameter(Mandatory = $true)][string]$AttemptId,
        $CaptchaElement = $null
    )
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    Close-TransientOverlays -Window $TargetWindow
    $imageId = [string](Get-ConfigValue $captcha 'CaptchaImageAutomationId' 'captcha_image')
    if ($null -eq $CaptchaElement) {
        $CaptchaElement = Wait-ElementById -Root $TargetWindow -AutomationId $imageId
    }
    $mode = [string](Get-ConfigValue $captcha 'Mode' 'External')
    if ($mode -eq 'Manual') {
        while ($true) {
            $manualCode = (Read-Host '请输入四位验证码').Trim().ToUpperInvariant()
            if ($manualCode -match '^[A-Z0-9]{4}$') {
                return $manualCode
            }
            Write-Host '验证码格式应为四位字母或数字，请重新输入。' -ForegroundColor Yellow
        }
    }
    $imagePath = Join-Path $script:CaptchaDirectory ("{0}-{1}.png" -f $script:RunId, $AttemptId)
    try {
        return (Get-CodeFromExternal -TargetWindow $TargetWindow -CaptchaElement $CaptchaElement -ImagePath $imagePath)
    }
    catch {
        if ([bool](Get-ConfigValue $captcha 'ManualFallback' $true)) {
            Write-RunLog -Level WARN -Action captcha -Message ("自动识图失败：{0}；改为人工输入。" -f $_.Exception.Message)
            while ($true) {
                $manualCode = (Read-Host '请查看页面验证码并输入四位字符').Trim().ToUpperInvariant()
                if ($manualCode -match '^[A-Z0-9]{4}$') {
                    return $manualCode
                }
                Write-Host '验证码格式应为四位字母或数字，请重新输入。' -ForegroundColor Yellow
            }
        }
        throw
    }
}

function Open-ReplyForm {
    param([Parameter(Mandatory = $true)]$Window)
    Activate-Window -Window $Window
    [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 0)
    $reply = Find-NamedElement -Window $Window -Pattern '回复' -Exact | Select-Object -First 1
    if ($null -eq $reply) {
        throw '未找到话题顶部的回复入口。'
    }
    [void](Invoke-ElementOrAncestor -Window $Window -Element $reply.Element)
    Wait-WithControl -Milliseconds 900
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $formTitle = [string](Get-ConfigValue $posting 'FormTitle' '发布回复')
    [void](Wait-NamedElement -Window $Window -Pattern $formTitle -Exact -AllowOffscreen -TimeoutSeconds 12)
    [void](Set-DocumentScrollPercent -Window $Window -VerticalPercent 95)
    $title = Wait-NamedElement -Window $Window -Pattern $formTitle -Exact -TimeoutSeconds 12
    return $title
}

function Set-CommentContent {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Comment
    )
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $formTitle = [string](Get-ConfigValue $posting 'FormTitle' '发布回复')
    $title = Wait-NamedElement -Window $Window -Pattern $formTitle -Exact -TimeoutSeconds 10
    $offsetX = [int](Get-ConfigValue $posting 'FormEditorOffsetX' 500)
    $offsetY = [int](Get-ConfigValue $posting 'FormEditorOffsetY' 260)
    $rect = $title.Current.BoundingRectangle
    Click-PointSafely -Window $Window -X ([int]($rect.X + $offsetX)) -Y ([int]($rect.Y + $offsetY))
    Wait-WithControl -Milliseconds 300
    [NativeUi]::CtrlKey(0x41)
    [NativeUi]::KeyTap(0x08)
    [System.Windows.Forms.Clipboard]::SetText($Comment)
    [NativeUi]::CtrlKey(0x56)
    Wait-WithControl -Milliseconds 350
}

function Submit-CommentCode {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Code
    )
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $inputId = [string](Get-ConfigValue $captcha 'CaptchaInputAutomationId' 'captcha_input')
    $submitId = [string](Get-ConfigValue $captcha 'SubmitButtonAutomationId' 'submit_button')
    $input = Wait-ElementById -Root $Window -AutomationId $inputId
    $submit = Wait-ElementById -Root $Window -AutomationId $submitId
    Set-ElementTextSafely -Element $input -Text $Code
    [void](Invoke-ElementOrAncestor -Window $Window -Element $submit)
}

function Wait-CommentInterval {
    if ($null -eq $script:LastCommentSucceededAt) {
        return
    }
    $settings = Get-ResilienceSettings
    $required = Get-RandomIntegerInRange `
        -Minimum $settings.CommentIntervalMinSeconds `
        -Maximum $settings.CommentIntervalMaxSeconds
    $elapsed = ((Get-Date) - $script:LastCommentSucceededAt).TotalSeconds
    $remaining = [Math]::Ceiling($required - $elapsed)
    if ($remaining -gt 0) {
        Write-RunLog -Action interval -Message "上一条评论后已过 $([int]$elapsed) 秒，随机间隔要求 $required 秒，再等待 $remaining 秒后继续。" -Data @{
            requiredSeconds = $required
            elapsedSeconds  = [int]$elapsed
            waitSeconds     = $remaining
            minimumSeconds  = $settings.CommentIntervalMinSeconds
            maximumSeconds  = $settings.CommentIntervalMaxSeconds
        }
        Wait-WithIdleActivity `
            -Milliseconds ($remaining * 1000) `
            -Window $script:TargetWindow
    }
}

function Start-CourseVideoPlayback {
    param([Parameter(Mandatory = $true)]$Window)
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Test-UserControl
        $buttons = @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Button))
        foreach ($button in $buttons) {
            try {
                if (-not $button.Current.IsOffscreen -and
                    [string]$button.Current.Name -match '^(暂停|Pause)$') {
                    return $true
                }
            }
            catch {
            }
        }
        $playButton = $null
        foreach ($button in $buttons) {
            try {
                if (-not $button.Current.IsOffscreen -and
                    [string]$button.Current.Name -match '^(播放|Play)$') {
                    $playButton = $button
                    break
                }
            }
            catch {
            }
        }
        if ($null -ne $playButton) {
            try {
                $invoke = $null
                if ($playButton.TryGetCurrentPattern(
                    [System.Windows.Automation.InvokePattern]::Pattern,
                    [ref]$invoke
                )) {
                    $invoke.Invoke()
                }
                else {
                    Click-Element -Window $Window -Element $playButton
                }
            }
            catch {
                try {
                    Click-Element -Window $Window -Element $playButton
                }
                catch {
                }
            }
            Wait-WithControl -Milliseconds 1200
            $updatedButtons = @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Button))
            foreach ($button in $updatedButtons) {
                try {
                    $name = [string]$button.Current.Name
                    if (-not $button.Current.IsOffscreen -and $name -match '^(暂停|Pause)$') {
                        return $true
                    }
                    if (-not $button.Current.IsOffscreen -and $name -match '^(播放|Play)$') {
                        $playButton = $button
                        break
                    }
                }
                catch {
                }
            }
        }
        Wait-WithControl -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    return $false
}

function Run-CourseStep {
    param(
        [Parameter(Mandatory = $true)]$Step,
        [int]$Index
    )
    $title = [string](Get-ConfigValue $Step 'Title' '未命名课程')
    $url = [string](Get-ConfigValue $Step 'Url')
    $seconds = [int](Get-ConfigValue $Step 'DwellSeconds' 10)
    $skipCompleted = [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true)
    if (-not $ForceRepeat -and $skipCompleted -and (Test-CourseCompletedInCurrentRun -Url $url)) {
        Write-RunLog -Action course -Message "课程《$title》在本次运行中已执行过，跳过重复步骤。" -Data @{
            url  = $url
        }
        return
    }
    Write-RunLog -Action course -Message "步骤 $Index：打开课程《$title》。" -Data @{ url = $url; dwellSeconds = $seconds }
    [void](Navigate-Target -Url $url)
    Test-UserControl
    if (Start-CourseVideoPlayback -Window $script:TargetWindow) {
        Write-RunLog -Level SUCCESS -Action course -Message "课程《$title》的视频已开始播放。"
    }
    else {
        Write-RunLog -Level WARN -Action course -Message "课程《$title》未检测到可自动点击的视频播放按钮，将继续停留 $seconds 秒。"
    }
    Write-RunLog -Action course -Message "课程《$title》开始停留 $seconds 秒（暂停期间不计时）。"
    Wait-WithControl -Milliseconds ($seconds * 1000)
    Set-CourseCompletedInCurrentRun -Url $url
    Write-RunLog -Level SUCCESS -Action course -Message "课程《$title》停留完成。" -Data @{
        url             = $url
        dwellSeconds    = $seconds
        completedAt     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        dailyCompletion = $true
    }
}

function Get-LikeControlState {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$LikePattern,
        [Parameter(Mandatory = $true)][string]$LikedPattern,
        [Parameter(Mandatory = $true)][string]$DuplicateText
    )
    $alert = Find-NamedElement -Window $Window -Pattern $DuplicateText -AllowOffscreen | Select-Object -First 1
    if ($null -ne $alert) {
        return [pscustomobject]@{ Status = 'Liked'; Count = 0; Element = $null; Alert = $alert }
    }
    $likedControl = $null
    $likeControl = $null
    $likeControlScore = -1
    foreach ($controlType in @(
        [System.Windows.Automation.ControlType]::Button,
        [System.Windows.Automation.ControlType]::Hyperlink
    )) {
        foreach ($element in @(Get-Descendants -Root $Window -ControlType $controlType)) {
            try {
                $name = ([string]$element.Current.Name).Trim()
                if (-not $name -or $element.Current.IsOffscreen -or -not $element.Current.IsEnabled) {
                    continue
                }
                if ($name -match $LikedPattern) {
                    $likedControl = [pscustomobject]@{ Element = $element; Name = $name }
                    break
                }
                if ($name -match $LikePattern) {
                    $score = if ($name -in @('点赞', '赞')) { 100 } else { 10 }
                    if ($score -gt $likeControlScore) {
                        $likeControl = [pscustomobject]@{ Element = $element; Name = $name }
                        $likeControlScore = $score
                    }
                }
            }
            catch {
            }
        }
        if ($null -ne $likedControl) {
            break
        }
    }
    if ($null -ne $likedControl) {
        $count = 0
        if ($likedControl.Name -match '(\d+)') {
            $count = [int]$Matches[1]
        }
        return [pscustomobject]@{ Status = 'Liked'; Count = $count; Element = $likedControl.Element; Alert = $null }
    }
    if ($null -ne $likeControl) {
        $count = 0
        if ($likeControl.Name -match '(\d+)') {
            $count = [int]$Matches[1]
        }
        if (Test-ElementAppearsOrange -Element $likeControl.Element) {
            return [pscustomobject]@{ Status = 'Liked'; Count = $count; Element = $likeControl.Element; Alert = $null }
        }
        return [pscustomobject]@{ Status = 'NotLiked'; Count = $count; Element = $likeControl.Element; Alert = $null }
    }
    $likedMatch = Find-NamedElement -Window $Window -Pattern $LikedPattern | Select-Object -First 1
    if ($null -ne $likedMatch) {
        $count = 0
        if ($likedMatch.Name -match '(\d+)') {
            $count = [int]$Matches[1]
        }
        return [pscustomobject]@{ Status = 'Liked'; Count = $count; Element = $likedMatch.Element; Alert = $null }
    }
    $likeMatch = Find-NamedElement -Window $Window -Pattern $LikePattern | Select-Object -First 1
    if ($null -eq $likeMatch) {
        return [pscustomobject]@{ Status = 'Unknown'; Count = 0; Element = $null; Alert = $null }
    }
    $count = 0
    if ($likeMatch.Name -match '(\d+)') {
        $count = [int]$Matches[1]
    }
    if (Test-ElementAppearsOrange -Element $likeMatch.Element) {
        return [pscustomobject]@{ Status = 'Liked'; Count = $count; Element = $likeMatch.Element; Alert = $null }
    }
    return [pscustomobject]@{ Status = 'NotLiked'; Count = $count; Element = $likeMatch.Element; Alert = $null }
}

function Refresh-TargetPageForReview {
    param([Parameter(Mandatory = $true)]$Window)
    Activate-Window -Window $Window
    [NativeUi]::KeyTap(0x74)
    Wait-WithControl -Milliseconds 2600
    $updated = Ensure-TargetWindow
    Close-TransientOverlays -Window $updated
    Wait-WithControl -Milliseconds 600
    return $updated
}

function Run-LikeAction {
    param(
        [Parameter(Mandatory = $true)]$Step
    )
    Test-UserControl
    $url = [string](Get-ConfigValue $Step 'Url')
    $title = [string](Get-ConfigValue $Step 'Title' $url)
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $likePattern = [string](Get-ConfigValue $posting 'LikeButtonPattern' '^\s*点赞\s*[（(]?\d*[)）]?\s*$')
    $likedPattern = [string](Get-ConfigValue $posting 'LikedButtonPattern' '取消点赞|已点赞|已赞|取消赞')
    $duplicateLikeText = [string](Get-ConfigValue $posting 'DuplicateLikeText' '请勿重复点赞|抱歉.*已点过赞|已点过赞|已经点过赞|已经点赞|已赞过|重复点赞')
    if ([bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true) -and
        (Test-LikeCompleted -Url $url)) {
        Write-RunLog -Action like -Message "话题《$title》已完成过点赞，按完成记录跳过。"
        return 'SkippedState'
    }
    $window = $script:TargetWindow
    Close-TransientOverlays -Window $window
    for ($watch = 0; $watch -lt 8; $watch++) {
        Wait-WithControl -Milliseconds 350
        Close-TransientOverlays -Window $window
    }
    $state = Get-LikeControlState `
        -Window $window `
        -LikePattern $likePattern `
        -LikedPattern $likedPattern `
        -DuplicateText $duplicateLikeText
    if ($state.Status -eq 'Unknown') {
        Write-RunLog -Level WARN -Action like -Message "话题《$title》未识别到点赞状态，将保留待复核并继续评论。"
        return 'MissingLike'
    }
    if ($state.Status -eq 'Liked') {
        if ($null -ne $state.Alert) {
            [NativeUi]::KeyTap(0x0D)
            Wait-WithControl -Milliseconds 500
        }
        Set-LikeCompleted -Url $url
        Write-RunLog -Level SUCCESS -Action like -Message "话题《$title》已处于已点赞状态，已记录为完成并继续。"
        if (Test-LikeClickedToday -Url $url) {
            return 'AlreadyLikedPage'
        }
        return 'AlreadyLikedBeforeClick'
    }
    $before = $state.Count
    $likeMatch = $state.Element
    Write-RunLog -Action like -Message "点击话题《$title》的点赞按钮，当前计数 $before。"
    Set-LikeClicked -Url $url
    [void](Invoke-ElementOrAncestor -Window $window -Element $likeMatch)
    Wait-WithControl -Milliseconds 1400
    $state = Get-LikeControlState `
        -Window $window `
        -LikePattern $likePattern `
        -LikedPattern $likedPattern `
        -DuplicateText $duplicateLikeText
    if ($null -ne $state.Alert) {
        [NativeUi]::KeyTap(0x0D)
        Wait-WithControl -Milliseconds 500
        Set-LikeCompleted -Url $url
        Write-RunLog -Level WARN -Action like -Message "话题《$title》提示已经点过赞；不计为新增点赞，继续寻找其他未点赞话题补足。"
        return 'AlreadyLikedBeforeClick'
    }
    if ($state.Status -eq 'Liked' -or $state.Count -gt $before) {
        Set-LikeCompleted -Url $url
        Write-RunLog -Level SUCCESS -Action like -Message "话题《$title》点赞成功：$before → $($state.Count)。"
        return 'NewLike'
    }
    $window = Refresh-TargetPageForReview -Window $window
    $state = Get-LikeControlState `
        -Window $window `
        -LikePattern $likePattern `
        -LikedPattern $likedPattern `
        -DuplicateText $duplicateLikeText
    if ($state.Status -eq 'Liked') {
        Set-LikeCompleted -Url $url
        Write-RunLog -Level SUCCESS -Action like -Message "刷新话题页面后确认点赞成功。"
        return 'AlreadyLikedPage'
    }
    if ($state.Status -eq 'NotLiked') {
        Write-RunLog -Level WARN -Action like -Message "刷新后明确显示尚未点赞；本次不重复点击，保留为待重试。"
        return 'NotLikedAfterRefresh'
    }
    Write-RunLog -Level WARN -Action like -Message "刷新后仍无法确认点赞状态；不会重复点击，保留为待复核。"
    return 'UncertainLike'
}

function Invoke-ReplacementLikes {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [int]$Needed = 0
    )
    if ($Needed -le 0) {
        return
    }
    if (Test-DailyActivityCompleted -GroupId ([string]$Group.GroupId) -Action 'like') {
        Write-RunLog -Action like -Message "群组 [$($Group.Name)] 今天已经完成一次有效点赞，不再寻找补赞话题。"
        return
    }
    Write-RunLog -Action like -Message "群组 [$($Group.Name)] 有 $Needed 个点赞未新增或无法确认，开始寻找同群组的未点赞话题补足。" -Data @{
        groupId = [string]$Group.GroupId
        needed  = $Needed
    }
    try {
        $discovery = Get-WebGroupGroupDiscovery -GroupUrl ([string]$Group.StartUrl)
    }
    catch {
        Write-RunLog -Level WARN -Action like -Message "扫描补赞候选话题失败：$($_.Exception.Message)"
        return
    }
    $stateLikes = @($script:State.likes | Where-Object { $_ })
    $configuredTopicUrls = @($Group.Workflow | Where-Object { [string]$_.Type -eq 'Topic' } | ForEach-Object { [string]$_.Url })
    $candidates = @($discovery.Topics | Where-Object {
        $candidateUrl = [string]$_.Url
        $stateLikes -notcontains $candidateUrl -and $configuredTopicUrls -notcontains $candidateUrl
    })
    $completed = 0
    $tried = 0
    foreach ($candidate in $candidates) {
        Test-UserControl
        $tried++
        $title = [string](Get-ConfigValue $candidate 'Title' '补赞话题')
        $url = [string]$candidate.Url
        Write-RunLog -Action like -Message "补赞候选 $tried：打开话题《$title》。"
        try {
            [void](Navigate-Target -Url $url)
            $step = [pscustomobject]@{
                Type  = 'Topic'
                Title = $title
                Url   = $url
                Like  = $true
            }
            $likeResult = Run-LikeAction -Step $step
            if ($likeResult -in @('NewLike', 'AlreadyLikedPage')) {
                $completed++
                Set-DailyActivityCompleted -GroupId ([string]$Group.GroupId) -Action 'like'
                Write-RunLog -Level SUCCESS -Action like -Message "补赞成功 $completed/$Needed：话题《$title》。"
                if ([bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'DailyActivityLimit' $true)) {
                    break
                }
            }
            elseif ($likeResult -in @('AlreadyLikedBeforeClick', 'SkippedState')) {
                Write-RunLog -Level WARN -Action like -Message "候选话题《$title》此前已点赞，继续寻找下一个未点赞话题。"
            }
            elseif ($likeResult -in @('NotLikedAfterRefresh', 'UncertainLike')) {
                Write-RunLog -Level WARN -Action like -Message "候选话题《$title》点赞后尚未确认，暂停继续补赞并保留待复核。"
                $script:UnresolvedDeferredSteps++
                $script:UnresolvedDeferredItems += [pscustomobject]@{
                    Group = $Group
                    Step  = $step
                    Index = -1
                    Key   = "like-recheck|$url"
                    Pass  = 0
                    SkipRetry = $true
                    PendingComment = $null
                    LastError = $likeResult
                }
                return
            }
        }
        catch {
            if ($_.Exception.Message -eq '__USER_ABORT__') {
                throw
            }
            Write-RunLog -Level WARN -Action like -Message "补赞候选《$title》失败：$($_.Exception.Message)"
            if (Test-LikeClickedToday -Url $url) {
                $script:UnresolvedDeferredSteps++
                return
            }
            continue
        }
        if ($completed -ge $Needed) {
            break
        }
    }
    if ($completed -lt $Needed) {
        Write-RunLog -Level WARN -Action like -Message "补赞不足：需要 $Needed 个，实际补赞 $completed 个。"
    }
    else {
        Write-RunLog -Level SUCCESS -Action like -Message "群组 [$($Group.Name)] 补赞完成：$completed/$Needed。"
    }
}

function New-DeferredWorkflowException {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Comment = '',
        [bool]$UseLibrary = $false,
        [bool]$Uncertain = $false,
        [bool]$SkipDeferredRetry = $false,
        [string]$Reason = ''
    )
    $exception = [System.InvalidOperationException]::new($Message)
    $exception.Data['DeferWorkflowStep'] = $true
    $exception.Data['PendingComment'] = $Comment
    $exception.Data['PendingCommentUseLibrary'] = $UseLibrary
    $exception.Data['PendingCommentUncertain'] = $Uncertain
    $exception.Data['SkipDeferredRetry'] = $SkipDeferredRetry
    $exception.Data['DeferredReason'] = $Reason
    return $exception
}

function Test-UserAbortException {
    param([Parameter(Mandatory = $true)]$ErrorRecord)
    return (
        $ErrorRecord.Exception.Message -eq '__USER_ABORT__' -or
        [bool]$ErrorRecord.Exception.Data['UserAbort']
    )
}

function Get-CommentRetryDelaySeconds {
    $settings = Get-ResilienceSettings
    return Get-RandomIntegerInRange `
        -Minimum $settings.FailedRetryMinSeconds `
        -Maximum $settings.FailedRetryMaxSeconds
}

function Get-CreateTopicRetryDelaySeconds {
    $creation = Get-ConfigValue $script:Config 'TopicCreation' @{}
    $minimum = [Math]::Max(
        30,
        [int](Get-ConfigValue $creation 'FailedRetryMinSeconds' 35)
    )
    $maximum = [Math]::Max(
        $minimum,
        [int](Get-ConfigValue $creation 'FailedRetryMaxSeconds' 90)
    )
    return Get-RandomIntegerInRange -Minimum $minimum -Maximum $maximum
}

function Invoke-CaptchaRefresh {
    param([Parameter(Mandatory = $true)]$Window)
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $imageId = [string](Get-ConfigValue $captcha 'CaptchaImageAutomationId' 'captcha_image')
    try {
        $captchaImage = Find-ElementById -Root $Window -AutomationId $imageId
        if ($null -ne $captchaImage) {
            $rectangle = $captchaImage.Current.BoundingRectangle
            if (-not $rectangle.IsEmpty) {
                $x = [int]($rectangle.X + $rectangle.Width / 2)
                $y = [int]($rectangle.Y + $rectangle.Height / 2)
                Activate-Window -Window $Window
                [NativeUi]::LeftClick($x, $y)
                Start-Sleep -Milliseconds 250
            }
            Wait-WithControl -Milliseconds 1000
        }
    }
    catch {
        if ($_.Exception.Message -eq '__USER_ABORT__') {
            throw
        }
    }
}

function Run-CommentAction {
    param(
        [Parameter(Mandatory = $true)]$Step,
        [string]$StepKey = '',
        $PendingComment = $null
    )
    Test-UserControl
    $url = [string](Get-ConfigValue $Step 'Url')
    $title = [string](Get-ConfigValue $Step 'Title' $url)
    $useLibrary = [bool](Get-ConfigValue $Step 'UseCommentLibrary' $false)
    $skipCompleted = [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true)
    $pendingFromProgress = $false

    if ($null -ne $PendingComment -and
        -not [string]::IsNullOrWhiteSpace([string](Get-ConfigValue $PendingComment 'comment' ''))) {
        $comment = [string]$PendingComment.comment
        $useLibrary = [bool](Get-ConfigValue $PendingComment 'useLibrary' $false)
        $pendingFromProgress = $true
        Write-RunLog -Level WARN -Action comment -Message "话题《$title》存在待复核评论，将沿用原评论内容，避免随机更换内容后重复发布。"
    }
    elseif ($useLibrary) {
        if (-not $ForceRepeat -and $skipCompleted -and (Test-LibraryCommentCompleted -Url $url)) {
            Write-RunLog -Action comment -Message "话题《$title》已记录完成过评论库评论，跳过以避免重复。"
            if ($StepKey) {
                Remove-PendingWorkflowComment -Key $StepKey
            }
            return 'Skipped'
        }
        $comment = Get-NextLibraryComment
    }
    else {
        $comment = [string](Get-ConfigValue $Step 'Comment' '')
        if ([string]::IsNullOrWhiteSpace($comment)) {
            Write-RunLog -Action comment -Message "话题《$title》未配置评论，跳过。"
            return ''
        }
    }

    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
    if ($comment.Length -lt $minimum) {
        throw "话题《$title》的评论不足 $minimum 字。"
    }
    if (-not $useLibrary -and
        -not $ForceRepeat -and
        $skipCompleted -and
        (Test-CommentCompleted -Url $url -Comment $comment)) {
        Write-RunLog -Action comment -Message "话题《$title》已记录发布过相同评论，跳过以避免重复。"
        if ($StepKey) {
            Remove-PendingWorkflowComment -Key $StepKey
        }
        return 'Skipped'
    }

    $window = Ensure-TargetWindow
    if ($pendingFromProgress) {
        Activate-Window -Window $window
        $alreadyPresent = Test-CommentAlreadyPresent -Window $window -Comment $comment
        if ($alreadyPresent) {
            $now = Get-Date
            $script:LastCommentSucceededAt = $now
            Set-CommentCompleted -Url $url -Comment $comment -Library $useLibrary
            if ($StepKey) {
                Remove-PendingWorkflowComment -Key $StepKey
            }
            Write-RunLog -Level SUCCESS -Action comment -Message "话题《$title》复核时发现了原评论，已恢复记录，不再重复发布。" -Data @{
                url       = $url
                comment   = $comment
                useLibrary = $useLibrary
            }
            $submittedAt = [string](Get-ConfigValue $PendingComment 'submittedAt' '')
            if ($submittedAt.StartsWith((Get-Date -Format 'yyyy-MM-dd'))) {
                return 'AlreadyPresentToday'
            }
            return 'AlreadyPresent'
        }

        $safety = Get-ConfigValue $script:Config 'Safety' @{}
        if ([bool](Get-ConfigValue $PendingComment 'uncertain' $false) -and
            [bool](Get-ConfigValue $safety 'StopOnUncertainComment' $false)) {
            $exception = New-DeferredWorkflowException `
                -Message "话题《$title》的上一条评论仍无法确认，保留为待人工复核。" `
                -Comment $comment `
                -UseLibrary $useLibrary `
                -Uncertain $true `
                -SkipDeferredRetry $true `
                -Reason '上次提交结果不确定，安全设置禁止自动重发。'
            throw $exception
        }
    }

    if ($StepKey) {
        Set-PendingWorkflowComment `
            -Key $StepKey `
            -Comment $comment `
            -UseLibrary $useLibrary `
            -Uncertain $false `
            -Reason '已选择评论，准备提交。'
    }

    Wait-CommentInterval
    $window = Ensure-TargetWindow
    Close-TransientOverlays -Window $window
    Write-RunLog -Action comment -Message "话题《$title》开始发布评论（$($comment.Length) 字，来源：$(if ($useLibrary) { '评论库随机' } else { '固定评论' })）。" -Data @{
        url        = $url
        comment    = $comment
        useLibrary = $useLibrary
    }

    $settings = Get-ResilienceSettings
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $configuredMaxAttempts = [int](Get-ConfigValue $captcha 'MaxAttempts' 0)
    $maxAttempts = $settings.MaxCommentAttempts
    if ($configuredMaxAttempts -gt 0) {
        $maxAttempts = [Math]::Min($maxAttempts, $configuredMaxAttempts)
    }
    if ($maxAttempts -lt 1) {
        $maxAttempts = 1
    }
    $postingSettings = Get-ConfigValue $script:Config 'Posting' @{}
    $formTitle = [string](Get-ConfigValue $postingSettings 'FormTitle' '发布回复')
    $lastError = ''

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $submitted = $false
        try {
            $window = Ensure-TargetWindow
            Activate-Window -Window $window
            Close-TransientOverlays -Window $window
            [void](Set-DocumentScrollPercent -Window $window -VerticalPercent 100)
            Wait-WithControl -Milliseconds 700

            $formElement = Find-NamedElement -Window $window -Pattern $formTitle -Exact | Select-Object -First 1
            if ($null -eq $formElement) {
                Write-RunLog -Action comment -Message '回复表单暂不可用，正在重新打开回复区。'
                [void](Open-ReplyForm -Window $window)
                $window = Ensure-TargetWindow
            }

            Set-CommentContent -Window $window -Comment $comment
            $errorId = [string](Get-ConfigValue $captcha 'ErrorAutomationId' 'form_error')
            $previousError = Get-FormError -Window $window -AutomationId $errorId
            $code = Request-CaptchaCode `
                -TargetWindow $window `
                -AttemptId ("{0}-{1}" -f $url.GetHashCode(), $attempt)
            Write-RunLog -Action comment -Message "第 $attempt 次提交，验证码：$code。"

            if ($StepKey) {
                Set-PendingWorkflowComment `
                    -Key $StepKey `
                    -Comment $comment `
                    -UseLibrary $useLibrary `
                    -Uncertain $true `
                    -Reason '评论已进入提交阶段，如果中断将先复核页面。'
            }
            $submitted = $true
            Submit-CommentCode -Window $window -Code $code
            $timeout = [int](Get-ConfigValue $postingSettings 'OutcomeTimeoutSeconds' 30)
            $result = Wait-ReplyOutcome `
                -Window $window `
                -Comment $comment `
                -TopicUrl $url `
                -TimeoutSeconds $timeout `
                -PreviousError $previousError
            $lastError = [string]$result.Error

            if ($result.Status -eq 'Success') {
                $now = Get-Date
                $script:LastCommentSucceededAt = $now
                Set-CommentCompleted -Url $url -Comment $comment -Library $useLibrary
                if ($StepKey) {
                    Remove-PendingWorkflowComment -Key $StepKey
                }
                Write-RunLog -Level SUCCESS -Action comment -Message "话题《$title》评论发布成功。" -Data @{
                    url        = $url
                    comment    = $comment
                    postedAt   = $now.ToString('yyyy-MM-dd HH:mm:ss')
                    attempt    = $attempt
                    captcha    = $code
                    useLibrary = $useLibrary
                }
                return 'NewComment'
            }

            if ($result.Status -eq 'Uncertain') {
                Write-RunLog -Level WARN -Action comment -Message "第 $attempt 次提交结果不确定：$($result.Error)；不会立即重复提交，将延后复核页面。"
                $exception = New-DeferredWorkflowException `
                    -Message "话题《$title》评论提交结果不确定，已延后复核。" `
                    -Comment $comment `
                    -UseLibrary $useLibrary `
                    -Uncertain $true `
                    -Reason $result.Error
                throw $exception
            }

            Write-RunLog -Level WARN -Action comment -Message "第 $attempt 次提交失败：$($result.Error)"
            if ($StepKey) {
                Set-PendingWorkflowComment `
                    -Key $StepKey `
                    -Comment $comment `
                    -UseLibrary $useLibrary `
                    -Uncertain $false `
                    -Reason "明确提交失败：$($result.Error)"
            }
        }
        catch {
            if (Test-UserAbortException -ErrorRecord $_) {
                throw
            }
            if ([bool]$_.Exception.Data['DeferWorkflowStep']) {
                throw
            }
            $lastError = $_.Exception.Message
            if ($submitted) {
                $exception = New-DeferredWorkflowException `
                    -Message "话题《$title》提交阶段发生异常，已延后复核：$lastError" `
                    -Comment $comment `
                    -UseLibrary $useLibrary `
                    -Uncertain $true `
                    -Reason $lastError
                throw $exception
            }
            Write-RunLog -Level WARN -Action comment -Message "第 $attempt 次评论操作异常：$lastError"
        }

        if ($attempt -lt $maxAttempts) {
            $retryDelay = Get-CommentRetryDelaySeconds
            Write-RunLog -Action comment -Message "评论操作未完成，随机等待 $retryDelay 秒后重新准备表单和验证码。"
            Wait-WithIdleActivity `
                -Milliseconds ($retryDelay * 1000) `
                -Window (Ensure-TargetWindow)
            Invoke-CaptchaRefresh -Window (Ensure-TargetWindow)
        }
    }

    $exception = New-DeferredWorkflowException `
        -Message "话题《$title》评论在本轮重试 $maxAttempts 次后仍未完成，已加入延后队列。" `
        -Comment $comment `
        -UseLibrary $useLibrary `
        -Uncertain $false `
        -Reason $(if ($lastError) { $lastError } else { '未知评论操作错误' })
    throw $exception
}

function Get-VisibleTextInputs {
    param([Parameter(Mandatory = $true)]$Window)
    $windowRect = $Window.Current.BoundingRectangle
    $items = @()
    foreach ($edit in @(Get-Descendants -Root $Window -ControlType ([System.Windows.Automation.ControlType]::Edit))) {
        try {
            $rect = $edit.Current.BoundingRectangle
            if (-not $edit.Current.IsOffscreen -and
                $edit.Current.ClassName -eq 'text' -and
                $rect.Y -gt ($windowRect.Y + 100) -and
                $rect.Width -gt 180) {
                $items += [pscustomobject]@{
                    Element = $edit
                    Y       = $rect.Y
                    X       = $rect.X
                    Name    = [string]$edit.Current.Name
                }
            }
        }
        catch {
        }
    }
    return @($items | Sort-Object Y, X)
}

function Set-CreateTopicFieldText {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)]$Element,
        [Parameter(Mandatory = $true)][string]$Text
    )
    Set-ElementTextSafely -Element $Element -Text $Text
}

function Get-CurrentTopicCreateUrl {
    param([Parameter(Mandatory = $true)][string]$GroupId)
    $window = Find-TargetWindow
    if ($null -eq $window) {
        return $null
    }
    $address = Get-WindowAddress -Window $window
    if ($address -match "/group/$GroupId/topics/(\d+)-\d+") {
        return [pscustomobject]@{
            Window   = $window
            TopicId  = $Matches[1]
            Url      = $address
        }
    }
    return $null
}

function Run-CreateTopicAction {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)]$Step
    )
    Test-UserControl
    $groupId = [string]$Group.GroupId
    $useTitleLibrary = [bool](Get-ConfigValue $Step 'UseTitleLibrary' $false)
    $useContentLibrary = [bool](Get-ConfigValue $Step 'UseContentLibrary' $false)
    $title = ([string](Get-ConfigValue $Step 'Title' '')).Trim()
    $content = ([string](Get-ConfigValue $Step 'Content' '')).Trim()
    $creation = Get-ConfigValue $script:Config 'TopicCreation' @{}
    $repeatEveryRun = [bool](Get-ConfigValue $creation 'RepeatEveryRun' $false)
    $retryUncertain = [bool](Get-ConfigValue $creation 'RetryUncertain' $false)
    $skipCompleted = [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true)
    if (-not $repeatEveryRun -and
        -not $useTitleLibrary -and
        -not $ForceRepeat -and
        $skipCompleted -and
        (Test-CreatedTopicCompleted -GroupId $groupId -Title $title)) {
        Write-RunLog -Action topic_submit_button -Message "群组 [$($Group.Name)] 话题《$title》已创建过，跳过以避免重复。" -Data @{
            groupId = $groupId
            title   = $title
        }
        return 'Skipped'
    }
    if ($useTitleLibrary) {
        $title = Get-NextTopicTitle
    }
    if ($useContentLibrary) {
        $content = Get-NextLibraryComment
    }
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId $groupId
    $createUrl = "$baseUrl/topic/create"
    Write-RunLog -Action topic_submit_button -Message "准备在群组 [$($Group.Name)] 发布新话题《$title》。" -Data @{
        groupId = $groupId
        title   = $title
        content = $content
    }
    [void](Navigate-Target -Url $createUrl)
    $window = $script:TargetWindow
    Close-TransientOverlays -Window $window
    $bodyId = [string](Get-ConfigValue $creation 'BodyAutomationId' 'topic_body_frame')
    $agreementId = [string](Get-ConfigValue $creation 'AgreementAutomationId' 'agreement-checkbox')
    $captchaImageId = [string](Get-ConfigValue $creation 'CaptchaImageAutomationId' 'topic_captcha_image')
    $captchaInputId = [string](Get-ConfigValue $creation 'CaptchaInputAutomationId' '')
    $submitId = [string](Get-ConfigValue $creation 'SubmitButtonAutomationId' 'topic_submit_button')
    $maxAttempts = [int](Get-ConfigValue $creation 'MaxAttempts' 3)
    if ($maxAttempts -lt 1) {
        $maxAttempts = 3
    }
    $outcomeTimeout = [int](Get-ConfigValue $creation 'OutcomeTimeoutSeconds' 30)
    $lastFailure = ''
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        Test-UserControl
        $window = $script:TargetWindow
        $inputs = @(Get-VisibleTextInputs -Window $window)
        $titleInput = @($inputs | Where-Object { $_.Name -notmatch '验证码' -and $_.Element.Current.BoundingRectangle.Width -gt 400 }) |
            Sort-Object Y |
            Select-Object -First 1
        if ($captchaInputId) {
            $captchaInputElement = Find-ElementById -Root $window -AutomationId $captchaInputId
        }
        else {
            $captchaInputRow = @($inputs | Where-Object { $_.Name -match '验证码' }) | Select-Object -Last 1
            $captchaInputElement = if ($captchaInputRow) { $captchaInputRow.Element } else { $null }
        }
        if ($null -eq $titleInput -or $null -eq $captchaInputElement) {
            throw '发布新话题页面的标题输入框或验证码输入框未找到。'
        }
        Set-CreateTopicFieldText -Window $window -Element $titleInput.Element -Text $title
        $body = Wait-ElementById -Root $window -AutomationId $bodyId
        $bodyRect = $body.Current.BoundingRectangle
        Click-Element -Window $window -Element $body
        [NativeUi]::CtrlKey(0x41)
        [NativeUi]::KeyTap(0x08)
        [System.Windows.Forms.Clipboard]::SetText($content)
        [NativeUi]::CtrlKey(0x56)
        Wait-WithControl -Milliseconds 300
        $agreement = Find-ElementById -Root $window -AutomationId $agreementId
        if ($null -ne $agreement) {
            $toggle = $null
            if ($agreement.TryGetCurrentPattern(
                [System.Windows.Automation.TogglePattern]::Pattern,
                [ref]$toggle
            ) -and $toggle.Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) {
                $toggle.Toggle()
                Wait-WithControl -Milliseconds 200
            }
        }
        $captchaElement = Find-ElementById -Root $window -AutomationId $captchaImageId
        if ($null -eq $captchaElement) {
            $imageCandidates = @(Get-Descendants -Root $window -ControlType ([System.Windows.Automation.ControlType]::Image))
            $captchaElement = $imageCandidates | Where-Object {
                try {
                    -not $_.Current.IsOffscreen -and [string]$_.Current.Name -match '图片|captcha'
                }
                catch {
                    $false
                }
            } | Sort-Object { $_.Current.BoundingRectangle.Y } | Select-Object -Last 1
        }
        if ($null -eq $captchaElement) {
            throw '未找到发布新话题页面的验证码图片。'
        }
        try {
            $code = Request-CaptchaCode -TargetWindow $window -AttemptId ("create-{0}-{1}" -f $groupId, $attempt) -CaptchaElement $captchaElement
        }
        catch {
            if ($_.Exception.Message -eq '__USER_ABORT__') {
                throw
            }
            $lastFailure = "自动识图失败：$($_.Exception.Message)"
            Write-RunLog -Level WARN -Action topic_submit_button -Message $lastFailure
            $retryDelay = Get-CreateTopicRetryDelaySeconds
            Wait-WithIdleActivity `
                -Milliseconds ($retryDelay * 1000) `
                -Window $window
            try {
                [void](Invoke-ElementOrAncestor -Window $window -Element $captchaElement)
                Wait-WithControl -Milliseconds 1000
            }
            catch {
            }
            continue
        }
        Set-ElementTextSafely -Element $captchaInputElement -Text $code
        $submit = Wait-ElementById -Root $window -AutomationId $submitId
        $lastFailure = ''
        Write-RunLog -Action topic_submit_button -Message "第 $attempt 次提交新话题，验证码：$code。"
        [void](Invoke-ElementOrAncestor -Window $window -Element $submit)
        $deadline = (Get-Date).AddSeconds($outcomeTimeout)
        $created = $null
        do {
            Wait-WithControl -Milliseconds 500
            $created = Get-CurrentTopicCreateUrl -GroupId $groupId
            if ($null -ne $created) {
                break
            }
            $visibleTexts = @(Get-TextElements -Window $script:TargetWindow | ForEach-Object {
                try { [string]$_.Current.Name } catch { '' }
            })
            $failureText = $visibleTexts | Where-Object {
                $_ -match '验证码错误|验证码不正确|验证码已失效|标题不能为空|正文不能为空|发布失败|提交失败'
            } | Select-Object -First 1
            if ($failureText) {
                $lastFailure = $failureText
                break
            }
        } while ((Get-Date) -lt $deadline)
        if ($null -ne $created) {
            Set-CreatedTopicCompleted -GroupId $groupId -Title $title -Url $created.Url
            Write-RunLog -Level SUCCESS -Action topic_submit_button -Message "话题《$title》创建成功。" -Data @{
                groupId  = $groupId
                title    = $title
                topicId  = $created.TopicId
                url      = $created.Url
                attempt  = $attempt
                captcha  = $code
            }
            return 'Created'
        }
        if ($lastFailure) {
            Write-RunLog -Level WARN -Action topic_submit_button -Message "新话题提交失败：$lastFailure"
            try {
                if ($null -ne $captchaElement) {
                    $captchaRectangle = $captchaElement.Current.BoundingRectangle
                    if (-not $captchaRectangle.IsEmpty) {
                        $captchaX = [int]($captchaRectangle.X + $captchaRectangle.Width / 2)
                        $captchaY = [int]($captchaRectangle.Y + $captchaRectangle.Height / 2)
                        Activate-Window -Window $window
                        [NativeUi]::LeftClick($captchaX, $captchaY)
                        Start-Sleep -Milliseconds 250
                    }
                    Wait-WithControl -Milliseconds 1000
                }
            }
            catch {
                if ($_.Exception.Message -eq '__USER_ABORT__') {
                    throw
                }
            }
            $retryDelay = Get-CreateTopicRetryDelaySeconds
            Write-RunLog -Action topic_submit_button -Message "随机等待 $retryDelay 秒后刷新验证码并重新提交。"
            Wait-WithIdleActivity `
                -Milliseconds ($retryDelay * 1000) `
                -Window $window
            continue
        }
        if ($retryUncertain) {
            Write-RunLog -Level WARN -Action topic_submit_button -Message '提交后未能确认成功，但已允许重复发布；将刷新页面状态后继续重试。'
            $lastFailure = '提交后未检测到成功跳转，按允许重复设置继续重试。'
            $retryDelay = Get-CreateTopicRetryDelaySeconds
            Write-RunLog -Action topic_submit_button -Message "随机等待 $retryDelay 秒后重新提交新话题。"
            Wait-WithIdleActivity `
                -Milliseconds ($retryDelay * 1000) `
                -Window $window
            try {
                [void](Invoke-ElementOrAncestor -Window $window -Element $captchaElement)
                Wait-WithControl -Milliseconds 1000
            }
            catch {
                if ($_.Exception.Message -eq '__USER_ABORT__') {
                    throw
                }
            }
            continue
        }
        $exception = New-DeferredWorkflowException `
            -Message "提交新话题《$title》后无法确认结果，已保留为待人工复核，后续步骤继续。" `
            -SkipDeferredRetry $true `
            -Reason '提交后未检测到成功跳转，也未读取到明确错误；为避免重复发帖，不自动重试。'
        throw $exception
    }
    throw "新话题《$title》重试 $maxAttempts 次后仍未成功：$lastFailure"
}

function Find-NamedActionMatch {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Pattern
    )
    $actionMatches = @()
    foreach ($controlType in @(
        [System.Windows.Automation.ControlType]::Hyperlink,
        [System.Windows.Automation.ControlType]::Button,
        [System.Windows.Automation.ControlType]::Text
    )) {
        foreach ($element in @(Get-Descendants -Root $Window -ControlType $controlType)) {
            try {
                $name = ([string]$element.Current.Name).Trim()
                if (-not $name -or $name -notmatch $Pattern) {
                    continue
                }
                $rectangle = $element.Current.BoundingRectangle
                $actionMatches += [pscustomobject]@{
                    Element = $element
                    Name    = $name
                    Y       = $rectangle.Y
                    X       = $rectangle.X
                }
            }
            catch {
            }
        }
    }
    $ordered = @($actionMatches | Sort-Object Y, X)
    if ($ordered.Count -eq 0) {
        return $null
    }
    return $ordered[0]
}

function Find-FirstDocumentContentLink {
    param([Parameter(Mandatory = $true)]$Window)
    $windowRect = $Window.Current.BoundingRectangle
    $candidates = @()
    foreach ($controlType in @(
        [System.Windows.Automation.ControlType]::Hyperlink,
        [System.Windows.Automation.ControlType]::Button
    )) {
        foreach ($element in @(Get-Descendants -Root $Window -ControlType $controlType)) {
            try {
                $name = ([string]$element.Current.Name).Trim()
                if ($name.Length -lt 4 -or $name.Length -gt 160) {
                    continue
                }
                if ($name -match '首页|课程|话题|考试|作业|投票|公告|登录|注册|资料|成绩|小组|下载|返回') {
                    continue
                }
                $rectangle = $element.Current.BoundingRectangle
                if ($rectangle.IsEmpty -or $rectangle.Y -lt ($windowRect.Y + 140)) {
                    continue
                }
                $candidates += [pscustomobject]@{
                    Element = $element
                    Name    = $name
                    Y       = $rectangle.Y
                    X       = $rectangle.X
                }
            }
            catch {
            }
        }
    }
    $ordered = @($candidates | Sort-Object Y, X)
    if ($ordered.Count -eq 0) {
        return $null
    }
    return $ordered[0]
}

function Invoke-NamedAction {
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [Parameter(Mandatory = $true)][string]$Description
    )
    $match = @(Find-NamedActionMatch -Window $Window -Pattern $Pattern | Select-Object -First 1)[0]
    if ($null -eq $match) {
        throw "当前页面未找到 [$Description] 入口。"
    }
    [void](Invoke-ElementOrAncestor -Window $Window -Element $match.Element)
    Wait-WithControl -Milliseconds 1400
    Close-TransientOverlays -Window $Window
}

function Run-DocumentPreviewAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/documents")
    $window = Ensure-TargetWindow
    Close-TransientOverlays -Window $window
    Wait-WithControl -Milliseconds 1200
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $pattern = [string](Get-ConfigValue $posting 'DocumentPreviewPattern' '预览|查看资料|打开资料')
    $previewMatch = @(Find-NamedActionMatch -Window $window -Pattern $pattern | Select-Object -First 1)[0]
    if ($null -eq $previewMatch) {
        $previewMatch = Find-FirstDocumentContentLink -Window $window
    }
    if ($null -eq $previewMatch) {
        throw '当前页面未找到学习资料内容入口。'
    }
    [void](Invoke-ElementOrAncestor -Window $window -Element $previewMatch.Element)
    Wait-WithControl -Milliseconds 1400
    Close-TransientOverlays -Window $window
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 已打开学习资料预览。"
}

function Get-BrowserDownloadSourceDirectory {
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $configured = [string](Get-ConfigValue $browser 'DownloadSourceDirectory' '')
    if ($configured) {
        $configured = [Environment]::ExpandEnvironmentVariables($configured)
        if (Test-Path -LiteralPath $configured) {
            return [System.IO.Path]::GetFullPath($configured)
        }
    }
    $browserRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'),
        (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data')
    )
    foreach ($browserRoot in $browserRoots) {
        if (-not (Test-Path -LiteralPath $browserRoot)) {
            continue
        }
        $profiles = @(Get-ChildItem -LiteralPath $browserRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })
        foreach ($profile in $profiles) {
            $preferencesPath = Join-Path $profile.FullName 'Preferences'
            if (-not (Test-Path -LiteralPath $preferencesPath)) {
                continue
            }
            try {
                $preferences = Get-Content -Raw -Encoding UTF8 -LiteralPath $preferencesPath | ConvertFrom-Json
                $downloadDirectory = [string]$preferences.download.default_directory
                if ($downloadDirectory -and (Test-Path -LiteralPath $downloadDirectory)) {
                    return [System.IO.Path]::GetFullPath($downloadDirectory)
                }
            }
            catch {
            }
        }
    }
    $userProfile = [Environment]::GetFolderPath('UserProfile')
    return (Join-Path $userProfile 'Downloads')
}

function Get-DownloadDirectorySnapshot {
    param([Parameter(Mandatory = $true)][string]$Directory)
    $snapshot = @{}
    if (-not (Test-Path -LiteralPath $Directory)) {
        return $snapshot
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $Directory -File -Force -ErrorAction SilentlyContinue)) {
        try {
            $snapshot[$file.FullName] = '{0}|{1}' -f $file.Length, $file.LastWriteTimeUtc.Ticks
        }
        catch {
        }
    }
    return $snapshot
}

function Get-NewDownloadedFiles {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][hashtable]$Before
    )
    $items = @()
    if (-not (Test-Path -LiteralPath $Directory)) {
        return $items
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $Directory -File -Force -ErrorAction SilentlyContinue)) {
        if ($file.Extension -in @('.crdownload', '.part', '.tmp', '.download')) {
            continue
        }
        try {
            $signature = '{0}|{1}' -f $file.Length, $file.LastWriteTimeUtc.Ticks
            if (-not $Before.ContainsKey($file.FullName) -or $Before[$file.FullName] -ne $signature) {
                $items += [pscustomobject]@{
                    File      = $file
                    FullName  = $file.FullName
                    Signature = $signature
                }
            }
        }
        catch {
        }
    }
    return $items
}

function Wait-ForNewDownloadFiles {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][hashtable]$Before,
        [int]$TimeoutSeconds = 60
    )
    $deadline = (Get-Date).AddSeconds([Math]::Max(5, $TimeoutSeconds))
    $lastLayout = ''
    $stableMilliseconds = 0
    do {
        Test-UserControl
        $newFiles = @(Get-NewDownloadedFiles -Directory $Directory -Before $Before)
        $layout = (@(
            $newFiles |
                Sort-Object FullName |
                ForEach-Object { "$($_.FullName)|$($_.Signature)" }
        ) -join "`n")
        if ($newFiles.Count -gt 0 -and $layout -eq $lastLayout) {
            $stableMilliseconds += 300
            if ($stableMilliseconds -ge 1000) {
                return @($newFiles | ForEach-Object { $_.File })
            }
        }
        else {
            $lastLayout = $layout
            $stableMilliseconds = 0
        }
        Wait-WithControl -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    return @()
}

function Move-DownloadsToCache {
    param([Parameter(Mandatory = $true)][object[]]$Files)
    if (-not (Test-Path -LiteralPath $script:DownloadCacheDirectory)) {
        New-Item -ItemType Directory -Path $script:DownloadCacheDirectory -Force | Out-Null
    }
    $cacheFiles = @()
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    foreach ($file in $Files) {
        $sourcePath = [System.IO.Path]::GetFullPath($file.FullName)
        if ($sourcePath.StartsWith(
            [System.IO.Path]::GetFullPath($script:DownloadCacheDirectory),
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            $cacheFiles += $sourcePath
            continue
        }
        $destinationPath = Join-Path $script:DownloadCacheDirectory ("{0}-{1}" -f $timestamp, $file.Name)
        $suffix = 1
        while (Test-Path -LiteralPath $destinationPath) {
            $destinationPath = Join-Path $script:DownloadCacheDirectory (
                "{0}-{1}-{2}" -f $timestamp, $suffix, $file.Name
            )
            $suffix++
        }
        Move-Item -LiteralPath $sourcePath -Destination $destinationPath -Force
        $cacheFiles += $destinationPath
    }
    return $cacheFiles
}

function Clear-DownloadCache {
    if (-not (Test-Path -LiteralPath $script:DownloadCacheDirectory)) {
        return
    }
    Get-ChildItem -LiteralPath $script:DownloadCacheDirectory -File -Force -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

function Run-DocumentDownloadAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/documents")
    $window = Ensure-TargetWindow
    Close-TransientOverlays -Window $window
    Wait-WithControl -Milliseconds 1200
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $downloadPattern = [string](Get-ConfigValue $posting 'DocumentDownloadPattern' '下载')
    $sourceDirectory = Get-BrowserDownloadSourceDirectory
    $beforeDownload = Get-DownloadDirectorySnapshot -Directory $sourceDirectory
    $downloadMatch = Find-NamedActionMatch -Window $window -Pattern $downloadPattern
    if ($null -eq $downloadMatch) {
        $previewPattern = [string](Get-ConfigValue $posting 'DocumentPreviewPattern' '预览|查看资料|打开资料')
        Invoke-NamedAction -Window $window -Pattern $previewPattern -Description '学习资料预览'
        $window = Ensure-TargetWindow
        $downloadMatch = Find-NamedActionMatch -Window $window -Pattern $downloadPattern
    }
    if ($null -eq $downloadMatch) {
        throw '已打开资料页面，但未找到下载入口。'
    }
    [void](Invoke-ElementOrAncestor -Window $window -Element $downloadMatch.Element)
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $timeout = [int](Get-ConfigValue $browser 'DownloadWaitTimeoutSeconds' 60)
    $downloaded = @(Wait-ForNewDownloadFiles `
        -Directory $sourceDirectory `
        -Before $beforeDownload `
        -TimeoutSeconds $timeout)
    if ($downloaded.Count -eq 0) {
        throw "已点击资料下载，但在 $timeout 秒内没有检测到下载完成的文件。"
    }
    $cacheFiles = @(Move-DownloadsToCache -Files $downloaded)
    foreach ($cacheFile in $cacheFiles) {
        Write-RunLog -Level SUCCESS -Action view -Message "学习资料已保存到临时下载目录：$cacheFile"
    }
    Clear-DownloadCache
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 学习资料下载任务完成，临时文件已自动清理。"
}

function Run-ViewExamAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/exams")
    Wait-WithControl -Milliseconds 1200
    Close-TransientOverlays -Window $script:TargetWindow
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 已查看在线考试列表。"
}

function Run-ViewHomeworkAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/homeworks")
    $window = Ensure-TargetWindow
    Close-TransientOverlays -Window $window
    Wait-WithControl -Milliseconds 1200
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $pattern = [string](Get-ConfigValue $posting 'HomeworkOpenPattern' '进入作业|查看作业')
    Invoke-NamedAction -Window $window -Pattern $pattern -Description '作业查看'
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 已查看作业详情。"
}

function Run-ViewNoticeAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/notices")
    Wait-WithControl -Milliseconds 1200
    Close-TransientOverlays -Window $script:TargetWindow
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 已查看群组公告。"
}

function Run-ViewSurveyAction {
    param([Parameter(Mandatory = $true)]$Group)
    $baseUrl = Get-WebGroupBaseUrl -Url ([string]$Group.StartUrl) -GroupId ([string]$Group.GroupId)
    [void](Navigate-Target -Url "$baseUrl/surveys")
    $window = Ensure-TargetWindow
    Close-TransientOverlays -Window $window
    Wait-WithControl -Milliseconds 1200
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $pattern = [string](Get-ConfigValue $posting 'SurveyOpenPattern' '进入投票|查看投票')
    Invoke-NamedAction -Window $window -Pattern $pattern -Description '投票查看'
    Write-RunLog -Level SUCCESS -Action view -Message "群组 [$($Group.Name)] 已查看课群投票详情。"
}

function Invoke-WorkflowStep {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)]$Step,
        [Parameter(Mandatory = $true)][int]$Index,
        [string]$StepKey = '',
        $PendingComment = $null
    )
    $type = [string](Get-ConfigValue $Step 'Type')
    $groupId = [string]$Group.GroupId
    switch ($type) {
        'Course' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'course') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经完成一次课程开始行为，跳过其余课程。"
                return 'DailySkipped'
            }
            Run-CourseStep -Step $Step -Index ($Index + 1)
            Set-DailyActivityCompleted -GroupId $groupId -Action 'course'
            return 'DailyCompleted'
        }
        'Topic' {
            $title = [string](Get-ConfigValue $Step 'Title' (Get-ConfigValue $Step 'Url'))
            $url = [string](Get-ConfigValue $Step 'Url')
            $shouldLike = [bool](Get-ConfigValue $Step 'Like' $false)
            $shouldComment = [string](Get-ConfigValue $Step 'Comment' '') -or
                [bool](Get-ConfigValue $Step 'UseCommentLibrary' $false)
            $likeCompletedToday = Test-DailyActivityCompleted -GroupId $groupId -Action 'like'
            $likePendingForOtherTopic = Test-OtherLikeClickedToday -CurrentUrl $url
            $needsLike = $shouldLike -and
                -not $likeCompletedToday -and
                -not $likePendingForOtherTopic
            $needsComment = $shouldComment -and
                -not (Test-DailyActivityCompleted -GroupId $groupId -Action 'comment')
            if (-not $needsLike -and -not $needsComment) {
                Write-RunLog -Action daily -Message "话题《$title》所需的点赞和评论今天都已完成，跳过其余话题步骤。"
                return 'DailySkipped'
            }
            Write-RunLog -Action topic -Message "步骤 $($Index + 1)：打开话题《$title》。"
            [void](Navigate-Target -Url $url)
            $likeResult = ''
            if ($needsLike) {
                try {
                    $likeResult = Run-LikeAction -Step $Step
                    if ($likeResult -in @('NewLike', 'AlreadyLikedPage')) {
                        Set-DailyActivityCompleted -GroupId $groupId -Action 'like'
                    }
                }
                catch {
                    if (Test-UserAbortException -ErrorRecord $_) {
                        throw
                    }
                    Write-RunLog -Level WARN -Action like -Message "话题《$title》点赞操作异常，但不阻断评论：$($_.Exception.Message)"
                    $likeResult = 'FailedLike'
                }
            }
            elseif ($shouldLike -and -not $likeCompletedToday -and $likePendingForOtherTopic) {
                Write-RunLog -Level WARN -Action like -Message "群组 [$($Group.Name)] 今天已有一项点赞等待复核，暂不点击其他话题。"
            }
            if ($needsComment) {
                $commentResult = Run-CommentAction `
                    -Step $Step `
                    -StepKey $StepKey `
                    -PendingComment $PendingComment
                if ($commentResult -in @('NewComment', 'AlreadyPresentToday')) {
                    Set-DailyActivityCompleted -GroupId $groupId -Action 'comment'
                }
            }
            if ($needsLike -and $likeResult -in @(
                'MissingLike',
                'NotLikedAfterRefresh',
                'UncertainLike',
                'FailedLike'
            )) {
                $exception = New-DeferredWorkflowException `
                    -Message "话题《$title》今日点赞尚未确认，已保留待复核，不会继续点击其他话题。" `
                    -SkipDeferredRetry $false `
                    -Reason $likeResult
                throw $exception
            }
            return $likeResult
        }
        'CreateTopic' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'createTopic') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经成功发布一条新话题，跳过其余发话题步骤。"
                return 'DailySkipped'
            }
            $createResult = Run-CreateTopicAction -Group $Group -Step $Step
            if ($createResult -eq 'Created') {
                Set-DailyActivityCompleted -GroupId $groupId -Action 'createTopic'
                return 'DailyCompleted'
            }
            return [string]$createResult
        }
        'DocumentPreview' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'previewDocument') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经预览过学习资料，跳过。"
                return 'DailySkipped'
            }
            Run-DocumentPreviewAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'previewDocument'
            return 'DailyCompleted'
        }
        'DocumentDownload' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'downloadDocument') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经下载过学习资料，跳过。"
                return 'DailySkipped'
            }
            Run-DocumentDownloadAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'downloadDocument'
            return 'DailyCompleted'
        }
        'ViewExam' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'viewExam') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经查看过在线考试，跳过。"
                return 'DailySkipped'
            }
            Run-ViewExamAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'viewExam'
            return 'DailyCompleted'
        }
        'ViewHomework' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'viewHomework') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经查看过作业，跳过。"
                return 'DailySkipped'
            }
            Run-ViewHomeworkAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'viewHomework'
            return 'DailyCompleted'
        }
        'ViewNotice' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'viewNotice') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经查看过群组公告，跳过。"
                return 'DailySkipped'
            }
            Run-ViewNoticeAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'viewNotice'
            return 'DailyCompleted'
        }
        'ViewSurvey' {
            if (Test-DailyActivityCompleted -GroupId $groupId -Action 'viewSurvey') {
                Write-RunLog -Action daily -Message "群组 [$($Group.Name)] 今天已经查看过课群投票，跳过。"
                return 'DailySkipped'
            }
            Run-ViewSurveyAction -Group $Group
            Set-DailyActivityCompleted -GroupId $groupId -Action 'viewSurvey'
            return 'DailyCompleted'
        }
        'Wait' {
            $seconds = [int](Get-ConfigValue $Step 'Seconds' 0)
            Write-RunLog -Action wait -Message "额外等待 $seconds 秒。"
            Wait-WithIdleActivity `
                -Milliseconds ($seconds * 1000) `
                -Window $script:TargetWindow
        }
        default {
            throw "不支持的流程类型：$type"
        }
    }
    return ''
}

function New-DeferredWorkflowItem {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)]$Step,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)]$ErrorRecord,
        [int]$Pass = 0
    )
    $pending = Get-PendingWorkflowComment -Key $Key
    $pendingText = [string]$ErrorRecord.Exception.Data['PendingComment']
    if (-not [string]::IsNullOrWhiteSpace($pendingText)) {
        $pending = [pscustomobject]@{
            key        = $Key
            comment    = $pendingText
            useLibrary = [bool]$ErrorRecord.Exception.Data['PendingCommentUseLibrary']
            uncertain  = [bool]$ErrorRecord.Exception.Data['PendingCommentUncertain']
            reason     = [string]$ErrorRecord.Exception.Data['DeferredReason']
        }
        Set-PendingWorkflowComment `
            -Key $Key `
            -Comment $pending.comment `
            -UseLibrary ([bool]$pending.useLibrary) `
            -Uncertain ([bool]$pending.uncertain) `
            -Reason ([string]$pending.reason)
    }
    return [pscustomobject]@{
        Group          = $Group
        Step           = $Step
        Index          = $Index
        Key            = $Key
        Pass           = $Pass
        SkipRetry      = [bool]$ErrorRecord.Exception.Data['SkipDeferredRetry']
        PendingComment = $pending
        LastError      = $ErrorRecord.Exception.Message
    }
}

function Invoke-GroupStart {
    param(
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)][int]$Attempts
    )
    $lastError = ''
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            [void](Navigate-Target -Url $Group.StartUrl)
            $currentAddress = Get-WindowAddress -Window $script:TargetWindow
            if ($currentAddress -notmatch "/group/$($Group.GroupId)/") {
                throw "当前页面没有进入群组 [$($Group.Name)]。"
            }
            return
        }
        catch {
            if (Test-UserAbortException -ErrorRecord $_) {
                throw
            }
            $lastError = $_.Exception.Message
            Write-RunLog -Level WARN -Action group -Message "进入群组 [$($Group.Name)] 第 $attempt 次失败：$lastError"
            if ($attempt -lt $Attempts) {
                Wait-WithIdleActivity -Milliseconds 4000 -Window $script:TargetWindow
            }
        }
    }
    throw "进入群组 [$($Group.Name)] 连续失败 $Attempts 次：$lastError"
}

function Run-Workflow {
    Reset-RunCompletionState
    Initialize-WorkflowProgress
    $settings = Get-ResilienceSettings
    $groups = @(Get-SelectedGroups)
    $resumeGroupId = $script:ResumeGroupId
    $resumeStepIndex = $script:ResumeStepIndex
    if ($resumeGroupId -and
        @($groups | Where-Object { [string]$_.GroupId -eq $resumeGroupId }).Count -eq 0) {
        $resumeGroupId = ''
        $resumeStepIndex = -1
    }
    $script:UnresolvedDeferredSteps = 0
    $script:UnresolvedDeferredItems = @()

    foreach ($group in $groups) {
        $firstStepIndex = 0
        if ($resumeGroupId) {
            if ([string]$group.GroupId -ne $resumeGroupId) {
                continue
            }
            $firstStepIndex = [Math]::Max(0, $resumeStepIndex)
            Write-RunLog -Level WARN -Action progress -Message ("根据恢复游标，从群组 {0} 的步骤 {1} 开始。" -f $group.GroupId, ($firstStepIndex + 1))
            $resumeGroupId = ''
            $resumeStepIndex = -1
        }
        $replacementLikeCount = 0
        $deferredItems = @()
        Write-RunLog -Action group -Message ("开始群组 [{0}]，GroupId={1}，共 {2} 个步骤。" -f $group.Name, $group.GroupId, $group.Workflow.Count) -Data @{
            groupId   = $group.GroupId
            name      = $group.Name
            startUrl  = $group.StartUrl
            stepCount = $group.Workflow.Count
        }

        try {
            Invoke-GroupStart -Group $group -Attempts $settings.GroupStartAttempts
        }
        catch {
            if (Test-UserAbortException -ErrorRecord $_) {
                throw
            }
            $placeholder = [pscustomobject]@{
                Group = $group
                Step  = [pscustomobject]@{ Type = 'GroupStart'; Title = $group.Name }
                Index = -1
                Key   = "$($group.GroupId)|group-start"
            }
            $groupFailure = [pscustomobject]@{
                Group          = $group
                Step           = $placeholder.Step
                Index          = -1
                Key            = $placeholder.Key
                Pass           = 0
                SkipRetry      = $true
                PendingComment = $null
                LastError      = $_.Exception.Message
            }
            $script:UnresolvedDeferredItems += $groupFailure
            $script:UnresolvedDeferredSteps++
            Set-WorkflowStepUnresolved -Key $groupFailure.Key
            Write-RunLog -Level WARN -Action group -Message "群组 [$($group.Name)] 仍无法进入，已延后并继续后续群组。"
            continue
        }

        for ($index = $firstStepIndex; $index -lt $group.Workflow.Count; $index++) {
            Test-UserControl
            $step = $group.Workflow[$index]
            $stepKey = Get-WorkflowStepKey -Group $group -Index $index -Step $step
            if (Test-WorkflowStepRecorded -Key $stepKey) {
                Write-RunLog -Action progress -Message "步骤 $($index + 1) 已在未完成运行中记录完成，跳过重复执行。"
                continue
            }
            $pending = Get-PendingWorkflowComment -Key $stepKey
            if (Test-WorkflowStepBlocked -Key $stepKey) {
                $blockedItem = [pscustomobject]@{
                    Group          = $group
                    Step           = $step
                    Index          = $index
                    Key            = $stepKey
                    Pass           = 0
                    SkipRetry      = $true
                    PendingComment = $pending
                    LastError      = '上次结果无法确认；为避免重复发布，本步骤不会自动再次提交。'
                }
                $deferredItems += $blockedItem
                Write-RunLog -Level WARN -Action progress -Message "步骤 $($index + 1) 上次结果无法确认，已保留为待人工复核，不自动重复提交。"
                continue
            }
            $script:WorkflowProgress.lastGroupId = [string]$group.GroupId
            $script:WorkflowProgress.lastStepIndex = $index
            $script:WorkflowProgress.lastStepType = [string]$step.Type
            $script:WorkflowProgress.lastStepKey = $stepKey
            $script:WorkflowProgress.currentStatus = 'InProgress'
            $script:WorkflowProgress.currentStartedAt = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
            Save-WorkflowProgress
            try {
                $likeResult = Invoke-WorkflowStep `
                    -Group $group `
                    -Step $step `
                    -Index $index `
                    -StepKey $stepKey `
                    -PendingComment $pending
                $script:WorkflowProgress.currentStatus = 'Completed'
                Set-WorkflowStepRecorded -Key $stepKey
                if ($likeResult -in @('SkippedState', 'AlreadyLikedBeforeClick', 'MissingLike', 'UncertainLike', 'FailedLike')) {
                    $replacementLikeCount++
                }
            }
            catch {
                if (Test-UserAbortException -ErrorRecord $_) {
                    throw
                }
                if (-not $settings.ContinueAfterStepFailure) {
                    throw
                }
                $item = New-DeferredWorkflowItem `
                    -Group $group `
                    -Step $step `
                    -Index $index `
                    -Key $stepKey `
                    -ErrorRecord $_
                $deferredItems += $item
                $script:WorkflowProgress.currentStatus = 'Deferred'
                Set-WorkflowStepUnresolved -Key $stepKey
                Write-RunLog -Level WARN -Action workflow -Message "步骤 $($index + 1) 未完成，已延后并继续后续步骤：$($item.LastError)" -Data @{
                    stepKey = $stepKey
                    type    = [string]$step.Type
                }
            }
        }

        for ($pass = 1; $pass -le $settings.DeferredPasses -and $deferredItems.Count -gt 0; $pass++) {
            $delay = Get-RandomIntegerInRange `
                -Minimum $settings.DeferredRetryDelayMinSeconds `
                -Maximum $settings.DeferredRetryDelayMaxSeconds
            Write-RunLog -Action workflow -Message "群组 [$($group.Name)] 有 $($deferredItems.Count) 个延后步骤，随机等待 $delay 秒后执行第 $pass/$($settings.DeferredPasses) 轮复核。"
            Wait-WithIdleActivity -Milliseconds ($delay * 1000) -Window $script:TargetWindow

            $remainingItems = @()
            foreach ($item in @($deferredItems)) {
                Test-UserControl
                if ($item.SkipRetry) {
                    $remainingItems += $item
                    continue
                }
                $pending = Get-PendingWorkflowComment -Key $item.Key
                $script:WorkflowProgress.lastGroupId = [string]$item.Group.GroupId
                $script:WorkflowProgress.lastStepIndex = [int]$item.Index
                $script:WorkflowProgress.lastStepType = [string]$item.Step.Type
                $script:WorkflowProgress.lastStepKey = [string]$item.Key
                $script:WorkflowProgress.currentStatus = 'Rechecking'
                $script:WorkflowProgress.currentStartedAt = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
                Save-WorkflowProgress
                try {
                    $likeResult = Invoke-WorkflowStep `
                        -Group $item.Group `
                        -Step $item.Step `
                        -Index $item.Index `
                        -StepKey $item.Key `
                        -PendingComment $pending
                    $script:WorkflowProgress.currentStatus = 'Completed'
                    Set-WorkflowStepRecorded -Key $item.Key
                    if ($likeResult -in @('SkippedState', 'AlreadyLikedBeforeClick', 'MissingLike', 'UncertainLike', 'FailedLike')) {
                        $replacementLikeCount++
                    }
                    Write-RunLog -Level SUCCESS -Action workflow -Message "延后步骤在复核第 $pass 轮完成。" -Data @{
                        stepKey = $item.Key
                    }
                }
                catch {
                    if (Test-UserAbortException -ErrorRecord $_) {
                        throw
                    }
                    $updated = New-DeferredWorkflowItem `
                        -Group $item.Group `
                        -Step $item.Step `
                        -Index $item.Index `
                        -Key $item.Key `
                        -ErrorRecord $_ `
                        -Pass $pass
                    $remainingItems += $updated
                    $script:WorkflowProgress.currentStatus = 'Deferred'
                    Save-WorkflowProgress
                    Write-RunLog -Level WARN -Action workflow -Message "延后步骤复核第 $pass 轮仍未完成：$($updated.LastError)"
                }
            }
            $deferredItems = $remainingItems
        }

        if ($replacementLikeCount -gt 0) {
            try {
                Invoke-ReplacementLikes -Group $group -Needed $replacementLikeCount
            }
            catch {
                if (Test-UserAbortException -ErrorRecord $_) {
                    throw
                }
                Write-RunLog -Level WARN -Action like -Message "补赞步骤未完成，但不会中断后续群组：$($_.Exception.Message)"
            }
        }

        if ($deferredItems.Count -gt 0) {
            $script:UnresolvedDeferredSteps += $deferredItems.Count
            $script:UnresolvedDeferredItems += $deferredItems
            foreach ($item in @($deferredItems)) {
                Set-WorkflowStepUnresolved -Key $item.Key
                if ($item.SkipRetry) {
                    Set-WorkflowStepBlocked -Key $item.Key
                }
            }
            Write-RunLog -Level WARN -Action group -Message ("群组 [{0}] 主流程已执行完毕，但仍有 {1} 个步骤待人工复核或下次处理。" -f $group.Name, $deferredItems.Count)
        }
        else {
            Write-RunLog -Level SUCCESS -Action group -Message ("群组 [{0}] 全部步骤完成。" -f $group.Name) -Data @{
                groupId = $group.GroupId
            }
        }
    }

    if ($script:UnresolvedDeferredSteps -gt 0) {
        Set-WorkflowProgressStatus -Status 'CompletedWithDeferred' -UnresolvedCount $script:UnresolvedDeferredSteps
    }
    else {
        Set-WorkflowProgressStatus -Status 'Completed' -UnresolvedCount 0
    }
    Clear-DownloadCache
    Reset-RunCompletionState
}

function Get-SelectedGroups {
    $groups = @($script:Groups)
    if ($null -ne $GroupFilter -and $GroupFilter.Count -gt 0) {
        $wanted = @($GroupFilter | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $groups = @($groups | Where-Object { $wanted -contains $_.GroupId })
        if ($groups.Count -eq 0) {
            throw "GroupFilter 没有匹配到群组：$($wanted -join ', ')"
        }
    }
    return $groups
}

function Show-FormalRunSummary {
    $groups = @(Get-SelectedGroups)
    Write-Host ''
    Write-Host '================ 本次正式任务 ================' -ForegroundColor Cyan
    $dailyLimit = [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'DailyActivityLimit' $true)
    if ($dailyLimit) {
        Write-Host '每日限制：每个群组的课程、点赞、评论、发新话题和六类查看任务今天各成功后，其余同类步骤自动跳过。' -ForegroundColor DarkYellow
    }
    for ($groupIndex = 0; $groupIndex -lt $groups.Count; $groupIndex++) {
        $group = $groups[$groupIndex]
        Write-Host ("群组 {0}/{1}：{2}（ID：{3}），{4} 个步骤" -f ($groupIndex + 1), $groups.Count, $group.Name, $group.GroupId, $group.Workflow.Count) -ForegroundColor Yellow
        for ($stepIndex = 0; $stepIndex -lt $group.Workflow.Count; $stepIndex++) {
            $step = $group.Workflow[$stepIndex]
            $type = [string](Get-ConfigValue $step 'Type')
            $title = [string](Get-ConfigValue $step 'Title' '')
            switch ($type) {
                'Course' {
                    $seconds = [int](Get-ConfigValue $step 'DwellSeconds' 10)
                    Write-Host ("  {0:D2}. [课程] {1}，停留 {2} 秒" -f ($stepIndex + 1), $title, $seconds)
                }
                'Topic' {
                    $like = [bool](Get-ConfigValue $step 'Like' $false)
                    $comment = [string](Get-ConfigValue $step 'Comment' '')
                    $useLibrary = [bool](Get-ConfigValue $step 'UseCommentLibrary' $false)
                    $safetySkip = [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true)
                    $skipCompleted = $safetySkip -and -not $ForceRepeat
                    $skipLike = $like -and $safetySkip -and (Test-LikeCompleted -Url $step.Url)
                    $skipComment = $skipCompleted -and $(if ($useLibrary) {
                        Test-LibraryCommentCompleted -Url $step.Url
                    } else {
                        $comment -and (Test-CommentCompleted -Url $step.Url -Comment $comment)
                    })
                    $commentText = if (-not $useLibrary -and -not $comment) {
                        '不评论'
                    }
                    elseif ($skipComment) {
                        '跳过评论（已完成）'
                    }
                    elseif ($useLibrary) {
                        '内容库随机抽取'
                    }
                    else {
                        "发布评论（$($comment.Length) 字）"
                    }
                    $likeText = if (-not $like) {
                        '不点赞'
                    }
                    elseif ($skipLike) {
                        '跳过已点赞目标（将自动补点其他未点赞话题）'
                    }
                    else {
                        '点赞'
                    }
                    Write-Host ("  {0:D2}. [话题] {1}；{2}，{3}" -f ($stepIndex + 1), $title, $likeText, $commentText)
                }
                'CreateTopic' {
                    $titleFromLibrary = [bool](Get-ConfigValue $step 'UseTitleLibrary' $false)
                    $contentFromLibrary = [bool](Get-ConfigValue $step 'UseContentLibrary' $false)
                    $titleText = if ($titleFromLibrary) { '话题标题库随机' } else { $title }
                    $contentText = if ($contentFromLibrary) { '正文内容库随机' } else { '正文固定' }
                    $skipCreated = -not $titleFromLibrary -and
                        [bool](Get-ConfigValue (Get-ConfigValue $script:Config 'Safety' @{}) 'SkipCompleted' $true) -and
                        -not $ForceRepeat -and
                        (Test-CreatedTopicCompleted -GroupId ([string]$group.GroupId) -Title $title)
                    $stateText = if ($skipCreated) { '跳过（已创建）' } else { '发布新话题' }
                    Write-Host ("  {0:D2}. [创建话题] {1}；{2}；{3}" -f ($stepIndex + 1), $titleText, $contentText, $stateText)
                }
                'DocumentPreview' {
                    Write-Host ("  {0:D2}. [预览学习资料]" -f ($stepIndex + 1))
                }
                'DocumentDownload' {
                    Write-Host ("  {0:D2}. [下载学习资料]" -f ($stepIndex + 1))
                }
                'ViewExam' {
                    Write-Host ("  {0:D2}. [查看在线考试]" -f ($stepIndex + 1))
                }
                'ViewHomework' {
                    Write-Host ("  {0:D2}. [查看作业]" -f ($stepIndex + 1))
                }
                'ViewNotice' {
                    Write-Host ("  {0:D2}. [查看群组公告]" -f ($stepIndex + 1))
                }
                'ViewSurvey' {
                    Write-Host ("  {0:D2}. [查看群组投票]" -f ($stepIndex + 1))
                }
                'Wait' {
                    Write-Host ("  {0:D2}. [等待] {1} 秒" -f ($stepIndex + 1), (Get-ConfigValue $step 'Seconds' 0))
                }
            }
        }
    }
    Write-Host '============================================' -ForegroundColor Cyan
    Write-Host '程序会按以上群组顺序连续执行。'
}

function Test-EnvironmentCompatibility {
    $browserPath = ''
    $browserError = ''
    try {
        $browserPath = Resolve-BrowserExecutable
        Write-RunLog -Level SUCCESS -Action self-check -Message "浏览器可用：$browserPath"
    }
    catch {
        $browserError = $_.Exception.Message
        Write-RunLog -Level WARN -Action self-check -Message "浏览器检测失败：$browserError"
    }

    $isWindows = $env:OS -eq 'Windows_NT'
    $powerShellVersion = $PSVersionTable.PSVersion
    $apartment = [System.Threading.Thread]::CurrentThread.GetApartmentState().ToString()
    $checks = @(
        [pscustomobject]@{ Name = 'Windows 系统'; Ok = $isWindows; Detail = [System.Environment]::OSVersion.VersionString },
        [pscustomobject]@{ Name = 'PowerShell 5.1 或更高版本'; Ok = ($powerShellVersion.Major -ge 5); Detail = $powerShellVersion.ToString() },
        [pscustomobject]@{ Name = 'STA 输入模式'; Ok = ($apartment -eq 'STA'); Detail = $apartment },
        [pscustomobject]@{ Name = '浏览器程序'; Ok = [bool]$browserPath; Detail = $(if ($browserPath) { $browserPath } else { $browserError }) },
        [pscustomobject]@{ Name = '配置文件'; Ok = (Test-Path -LiteralPath $ConfigPath); Detail = $ConfigPath },
        [pscustomobject]@{ Name = '已加载群组'; Ok = ($script:Groups.Count -gt 0); Detail = "$($script:Groups.Count) 个" }
    )
    foreach ($check in $checks) {
        $level = if ($check.Ok) { 'SUCCESS' } else { 'WARN' }
        Write-RunLog -Level $level -Action compatibility -Message ("{0}：{1}" -f $check.Name, $check.Detail)
    }
    $failedChecks = @($checks | Where-Object { -not $_.Ok })
    return $failedChecks.Count -eq 0
}

function Invoke-SelfCheck {
    Write-RunLog -Action self-check -Message '开始环境自检。'
    [void](Test-EnvironmentCompatibility)
    $selectedGroups = @(Get-SelectedGroups)
    $hasPlaceholder = @(
        $selectedGroups |
            Where-Object {
                [string]$_.GroupId -eq '00000000' -or
                [string]$_.StartUrl -match 'example\.invalid'
            }
    ).Count -gt 0
    if ($hasPlaceholder) {
        Write-RunLog -Level WARN -Action self-check -Message '当前仍是示例配置，不能用于正式运行。请先返回主菜单选择 [2] 一键配置向导。'
        return
    }
    $target = Ensure-TargetWindow
    Write-RunLog -Level SUCCESS -Action self-check -Message ("目标窗口正常：{0}" -f $target.Current.Name) -Data @{
        handle = $target.Current.NativeWindowHandle
        address = (Get-WindowAddress -Window $target)
    }
    $captchaMode = [string](Get-ConfigValue (Get-ConfigValue $script:Config 'Captcha' @{}) 'Mode' 'External')
    if ($captchaMode -eq 'External') {
        $recognizer = Ensure-RecognizerWindow
        [void](Get-RecognizerRows -Window $recognizer)
        Write-RunLog -Level SUCCESS -Action self-check -Message ("识图窗口正常：{0}" -f $recognizer.Current.Name) -Data @{
            handle = $recognizer.Current.NativeWindowHandle
        }
    }
    Write-RunLog -Level SUCCESS -Action self-check -Message '环境自检完成。'
}

function Invoke-CaptchaTest {
    $window = Ensure-TargetWindow
    $testGroups = @(Get-SelectedGroups)
    $target = $testGroups[0].Workflow |
        Where-Object { (Get-ConfigValue $_ 'Type') -eq 'Topic' } |
        Select-Object -First 1
    if ($null -ne $target) {
        [void](Navigate-Target -Url ([string]$target.Url))
        $window = $script:TargetWindow
        [void](Open-ReplyForm -Window $window)
    }
    else {
        $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
        $imageId = [string](Get-ConfigValue $captcha 'CaptchaImageAutomationId' 'captcha_image')
        if ($null -eq (Find-ElementById -Root $window -AutomationId $imageId)) {
            throw '当前页面没有回复表单。请先打开话题并点击回复。'
        }
    }
    $code = Request-CaptchaCode -TargetWindow $script:TargetWindow -AttemptId 'test'
    Write-Host ''
    Write-RunLog -Level SUCCESS -Action captcha-test -Message "验证码识别测试成功：$code（未提交评论）。" -Data @{ code = $code }
}

function Invoke-CommentLibraryTest {
    $samples = @()
    for ($i = 1; $i -le 6; $i++) {
        $samples += Get-NextLibraryComment
    }
    Write-Host ("评论库可用评论数：{0}" -f @(Get-CommentLibraryEntries).Count)
    Write-Host ("连续随机抽取结果：{0}" -f ($samples -join ' / '))
    Write-RunLog -Level SUCCESS -Action comment-library-test -Message '评论库随机抽取测试成功。' -Data @{ samples = $samples }
}

function Get-CurrentGroupDisplay {
    try {
        $window = Find-TargetWindow
        if ($null -eq $window) {
            return '未检测到已打开的网页群组窗口'
        }
        $address = Get-WindowAddress -Window $window
        if ($address -notmatch '/group/(\d+)/') {
            return '当前 Edge 窗口未处于群组页面'
        }
        $currentId = $Matches[1]
        foreach ($group in @($script:Groups)) {
            if ([string]$group.GroupId -eq $currentId) {
                return ("{0}（GroupId：{1}）" -f $group.Name, $currentId)
            }
        }
        return ("未在配置中登记的新群组（GroupId：{0}）" -f $currentId)
    }
    catch {
        return '暂未检测到当前群组'
    }
}

function Show-Banner {
    $currentGroupDisplay = Get-CurrentGroupDisplay
    Write-Host ''
    Write-Host '==============================================' -ForegroundColor DarkCyan
    Write-Host ' 网页群组桌面任务助手' -ForegroundColor Cyan
    Write-Host ' 配置驱动 · 课程停留 · 点赞 · 评论 · 验证码识别' -ForegroundColor Gray
    Write-Host '==============================================' -ForegroundColor DarkCyan
    Write-Host ("配置：{0}" -f $ConfigPath)
    Write-Host ("日志：{0}" -f $script:LogPath)
    Write-Host ("当前群组：{0}" -f $currentGroupDisplay) -ForegroundColor Yellow
    if (Test-Path -LiteralPath $script:WorkflowProgressPath) {
        try {
            $savedProgress = Read-JsonFile -Path $script:WorkflowProgressPath
            if ([string](Get-ConfigValue $savedProgress 'status' '') -eq 'Running') {
                $lastIndex = [int](Get-ConfigValue $savedProgress 'lastStepIndex' -1)
                $currentState = [string](Get-ConfigValue $savedProgress 'currentStatus' '')
                $nextIndex = if ($currentState -eq 'Completed') { $lastIndex + 2 } else { $lastIndex + 1 }
                if ($nextIndex -lt 1) { $nextIndex = 1 }
                Write-Host (
                    "上次未完成进度：群组 {0}，下次从步骤 {1} 开始（已记录完成 {2} 步）" -f
                    [string](Get-ConfigValue $savedProgress 'lastGroupId' '未知'),
                    $nextIndex,
                    @(Get-ConfigValue $savedProgress 'completedSteps' @()).Count
                ) -ForegroundColor Yellow
            }
        }
        catch {
        }
    }
    Write-Host ''
}

function Read-RequiredText {
    param([Parameter(Mandatory = $true)][string]$Prompt)
    while ($true) {
        $value = (Read-Host $Prompt).Trim()
        if ($value) {
            return $value
        }
        Write-Host '内容不能为空，请重新输入。' -ForegroundColor Yellow
    }
}

function Read-TextOrDefault {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [Parameter(Mandatory = $true)][string]$Default
    )
    $value = (Read-Host ("{0} [{1}]" -f $Prompt, $Default)).Trim()
    if (-not $value) {
        return $Default
    }
    return $value
}

function Read-YesNo {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [bool]$Default = $true
    )
    $suffix = if ($Default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $value = (Read-Host ("{0} [{1}]" -f $Prompt, $suffix)).Trim().ToLowerInvariant()
        if (-not $value) {
            return $Default
        }
        if ($value -in @('y', 'yes', '是', '要')) {
            return $true
        }
        if ($value -in @('n', 'no', '否', '不要')) {
            return $false
        }
        Write-Host '请输入 y 或 n。' -ForegroundColor Yellow
    }
}

function Read-IntegerValue {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [int]$Default,
        [int]$Minimum = 0,
        [int]$Maximum = [int]::MaxValue
    )
    while ($true) {
        $text = Read-TextOrDefault -Prompt $Prompt -Default ([string]$Default)
        $parsed = 0
        if ([int]::TryParse($text, [ref]$parsed) -and $parsed -ge $Minimum -and $parsed -le $Maximum) {
            return $parsed
        }
        Write-Host ("请输入 {0}-{1} 之间的整数。" -f $Minimum, $Maximum) -ForegroundColor Yellow
    }
}

function Get-EditableGroups {
    return @(Get-ConfigValue $script:Config 'Groups' @())
}

function Set-EditableGroups {
    param([Parameter(Mandatory = $true)][object[]]$Groups)
    $property = $script:Config.PSObject.Properties['Groups']
    if ($null -eq $property) {
        $script:Config | Add-Member -NotePropertyName Groups -NotePropertyValue @($Groups) -Force
    }
    else {
        $script:Config.Groups = @($Groups)
    }
}

function Show-EditableTaskPreview {
    $groups = @(Get-EditableGroups)
    Write-Host ''
    Write-Host '================ 当前任务配置 ================' -ForegroundColor Cyan
    if ($groups.Count -eq 0) {
        Write-Host '当前没有群组。'
        return
    }
    for ($g = 0; $g -lt $groups.Count; $g++) {
        $group = $groups[$g]
        $workflow = @(Get-ConfigValue $group 'Workflow' @())
        Write-Host ("{0}. {1}（GroupId：{2}），{3} 个步骤" -f ($g + 1), $group.Name, $group.GroupId, $workflow.Count) -ForegroundColor Yellow
        for ($s = 0; $s -lt $workflow.Count; $s++) {
            $step = $workflow[$s]
            $type = [string]$step.Type
            if ($type -eq 'Course') {
                Write-Host ("   {0:D2}. [课程] {1}，停留 {2} 秒" -f ($s + 1), $step.Title, $step.DwellSeconds)
            }
            elseif ($type -eq 'Topic') {
                $likeText = if ([bool](Get-ConfigValue $step 'Like' $false)) { '点赞' } else { '不点赞' }
                $comment = [string](Get-ConfigValue $step 'Comment' '')
                $useLibrary = [bool](Get-ConfigValue $step 'UseCommentLibrary' $false)
                $commentText = if ($useLibrary) { '评论：内容库随机抽取' } elseif ($comment) { "评论：$comment" } else { '不评论' }
                Write-Host ("   {0:D2}. [话题] {1}；{2}；{3}" -f ($s + 1), $step.Title, $likeText, $commentText)
            }
            elseif ($type -eq 'CreateTopic') {
                $titleText = if ([bool](Get-ConfigValue $step 'UseTitleLibrary' $false)) { '话题标题库随机' } else { [string]$step.Title }
                $contentText = if ([bool](Get-ConfigValue $step 'UseContentLibrary' $false)) { '内容库随机' } else { [string]$step.Content }
                Write-Host ("   {0:D2}. [创建话题] 标题：{1}；正文：{2}" -f ($s + 1), $titleText, $contentText)
            }
            elseif ($type -eq 'DocumentPreview') {
                Write-Host ("   {0:D2}. [预览学习资料]" -f ($s + 1))
            }
            elseif ($type -eq 'DocumentDownload') {
                Write-Host ("   {0:D2}. [下载学习资料]" -f ($s + 1))
            }
            elseif ($type -eq 'ViewExam') {
                Write-Host ("   {0:D2}. [查看在线考试]" -f ($s + 1))
            }
            elseif ($type -eq 'ViewHomework') {
                Write-Host ("   {0:D2}. [查看作业]" -f ($s + 1))
            }
            elseif ($type -eq 'ViewNotice') {
                Write-Host ("   {0:D2}. [查看群组公告]" -f ($s + 1))
            }
            elseif ($type -eq 'ViewSurvey') {
                Write-Host ("   {0:D2}. [查看群组投票]" -f ($s + 1))
            }
            else {
                Write-Host ("   {0:D2}. [等待] {1} 秒" -f ($s + 1), $step.Seconds)
            }
        }
    }
    Write-Host '==============================================' -ForegroundColor Cyan
}

function Select-EditableGroupIndex {
    $groups = @(Get-EditableGroups)
    if ($groups.Count -eq 0) {
        Write-Host '当前没有群组，请先添加群组。' -ForegroundColor Yellow
        return -1
    }
    Write-Host ''
    for ($i = 0; $i -lt $groups.Count; $i++) {
        Write-Host ("[{0}] {1}（GroupId：{2}）" -f ($i + 1), $groups[$i].Name, $groups[$i].GroupId)
    }
    Write-Host '[0] 取消'
    while ($true) {
        $value = (Read-Host '请选择群组编号').Trim()
        if ($value -eq '0') {
            return -1
        }
        $number = 0
        if ([int]::TryParse($value, [ref]$number) -and $number -ge 1 -and $number -le $groups.Count) {
            return ($number - 1)
        }
        Write-Host ("请输入 0-{0}。" -f $groups.Count) -ForegroundColor Yellow
    }
}

function Select-EditableStepIndex {
    param([Parameter(Mandatory = $true)]$Group)
    $workflow = @($Group.Workflow)
    if ($workflow.Count -eq 0) {
        Write-Host '该群组还没有步骤。' -ForegroundColor Yellow
        return -1
    }
    Write-Host ''
    for ($i = 0; $i -lt $workflow.Count; $i++) {
        $step = $workflow[$i]
        $typeName = switch ([string]$step.Type) {
            'Course' { '课程' }
            'Topic' { '话题' }
            'CreateTopic' { '创建话题' }
            'DocumentPreview' { '预览学习资料' }
            'DocumentDownload' { '下载学习资料' }
            'ViewExam' { '查看在线考试' }
            'ViewHomework' { '查看作业' }
            'ViewNotice' { '查看群组公告' }
            'ViewSurvey' { '查看群组投票' }
            default { '等待' }
        }
        $stepDetail = if ([string]$step.Type -in @(
            'DocumentPreview',
            'DocumentDownload',
            'ViewExam',
            'ViewHomework',
            'ViewNotice',
            'ViewSurvey'
        )) {
            '自动'
        }
        else {
            Get-ConfigValue $step 'Title' ("{0} 秒" -f (Get-ConfigValue $step 'Seconds' 0))
        }
        Write-Host ("[{0}] {1}：{2}" -f ($i + 1), $typeName, $stepDetail)
    }
    Write-Host '[0] 取消'
    while ($true) {
        $value = (Read-Host '请选择步骤编号').Trim()
        if ($value -eq '0') {
            return -1
        }
        $number = 0
        if ([int]::TryParse($value, [ref]$number) -and $number -ge 1 -and $number -le $workflow.Count) {
            return ($number - 1)
        }
        Write-Host ("请输入 0-{0}。" -f $workflow.Count) -ForegroundColor Yellow
    }
}

function Read-GroupUrl {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [Parameter(Mandatory = $true)][string]$GroupId,
        [string]$Default = ''
    )
    while ($true) {
        $url = if ($Default) {
            Read-TextOrDefault -Prompt $Prompt -Default $Default
        }
        else {
            Read-RequiredText -Prompt $Prompt
        }
        if ($url -match '^https?://' -and $url -match "/group/$GroupId/") {
            return $url
        }
        Write-Host ("网址必须以 http:// 或 https:// 开头，并且包含 /group/{0}/。" -f $GroupId) -ForegroundColor Yellow
    }
}

function Add-EditableGroup {
    $groups = @(Get-EditableGroups)
    $name = Read-RequiredText -Prompt '新群组名称'
    while ($true) {
        $groupId = (Read-RequiredText -Prompt '群组 ID（网址 group/ 后面的数字）').Trim()
        if ($groupId -notmatch '^\d+$') {
            Write-Host '群组 ID 必须全部是数字。' -ForegroundColor Yellow
            continue
        }
        $exists = @($groups | Where-Object { [string]$_.GroupId -eq $groupId }).Count -gt 0
        if ($exists) {
            Write-Host '该群组 ID 已经存在于配置中。' -ForegroundColor Yellow
            continue
        }
        $browser = Get-ConfigValue $script:Config 'Browser' @{}
        $urlTemplate = [string](Get-ConfigValue $browser 'GroupUrlTemplate' 'https://example.invalid/group/{0}/topics')
        $defaultStartUrl = if ($urlTemplate -match '\{0\}') {
            $urlTemplate -f $groupId
        }
        else {
            "https://example.invalid/group/$groupId/topics"
        }
        $startUrl = Read-GroupUrl -Prompt '群组起始页 URL' -GroupId $groupId -Default $defaultStartUrl
        $newGroup = [pscustomobject]@{
            Name     = $name
            GroupId  = $groupId
            StartUrl = $startUrl
            Workflow = @()
        }
        $groups += $newGroup
        Set-EditableGroups -Groups $groups
        Write-Host ("已添加群组 [{0}]。请继续使用 [5 添加课程] 或 [6 添加话题] 为它配置任务。" -f $name) -ForegroundColor Green
        return
    }
}

function Edit-EditableGroupInfo {
    $groups = @(Get-EditableGroups)
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    Write-Host ("群组 ID 固定为 {0}；如需更换 ID，请删除后重新添加，以保证网址一致。" -f $group.GroupId) -ForegroundColor DarkYellow
    $group.Name = Read-TextOrDefault -Prompt '群组名称' -Default ([string]$group.Name)
    $group.StartUrl = Read-GroupUrl -Prompt '群组起始页 URL' -GroupId ([string]$group.GroupId) -Default ([string]$group.StartUrl)
    Set-EditableGroups -Groups $groups
    Write-Host '群组信息已更新。' -ForegroundColor Green
}

function Remove-EditableGroup {
    $groups = @(Get-EditableGroups)
    if ($groups.Count -le 1) {
        Write-Host '至少需要保留一个群组，不能删除最后一个群组。' -ForegroundColor Yellow
        return
    }
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    if (-not (Read-YesNo -Prompt ("确认删除群组 [{0}] 及其全部步骤吗？" -f $group.Name) -Default $false)) {
        return
    }
    $remaining = @()
    for ($i = 0; $i -lt $groups.Count; $i++) {
        if ($i -ne $index) {
            $remaining += $groups[$i]
        }
    }
    Set-EditableGroups -Groups $remaining
    Write-Host '群组已删除。' -ForegroundColor Green
}

function Add-EditableCourse {
    $groups = @(Get-EditableGroups)
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    $title = Read-RequiredText -Prompt '课程名称'
    $url = Read-GroupUrl -Prompt '课程网址（点击课程后复制地址栏）' -GroupId ([string]$group.GroupId)
    $dwell = Read-IntegerValue -Prompt '课程加载后停留秒数' -Default 10 -Minimum 0
    $workflow = @($group.Workflow)
    $workflow += [pscustomobject]@{
        Type         = 'Course'
        Title        = $title
        Url          = $url
        DwellSeconds = $dwell
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host '课程步骤已添加。' -ForegroundColor Green
}

function Add-EditableTopic {
    $groups = @(Get-EditableGroups)
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    $title = Read-RequiredText -Prompt '话题标题'
    $url = Read-GroupUrl -Prompt '话题网址（点击具体话题后复制地址栏）' -GroupId ([string]$group.GroupId)
    $like = Read-YesNo -Prompt '是否点赞？' -Default $true
    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
    $comment = ''
    while ($true) {
        $comment = (Read-Host ("话题评论（至少 {0} 字；直接回车表示不评论）" -f $minimum)).Trim()
        if (-not $comment -or $comment.Length -ge $minimum) {
            break
        }
        Write-Host ("评论不足 {0} 字，请重新输入。" -f $minimum) -ForegroundColor Yellow
    }
    $workflow = @($group.Workflow)
    $workflow += [pscustomobject]@{
        Type    = 'Topic'
        Title   = $title
        Url     = $url
        Like    = $like
        Comment = $comment
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host '话题步骤已添加。' -ForegroundColor Green
}

function Add-EditableWait {
    $groups = @(Get-EditableGroups)
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    $seconds = Read-IntegerValue -Prompt '等待秒数' -Default 20 -Minimum 0
    $workflow = @($group.Workflow)
    $workflow += [pscustomobject]@{
        Type    = 'Wait'
        Seconds = $seconds
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host '等待步骤已添加。' -ForegroundColor Green
}

function Add-EditableCreateTopic {
    $groups = @(Get-EditableGroups)
    $index = Select-EditableGroupIndex
    if ($index -lt 0) {
        return
    }
    $group = $groups[$index]
    $useTitleLibrary = Read-YesNo -Prompt '是否从话题标题库随机抽取标题？' -Default $true
    $title = if ($useTitleLibrary) { '' } else { Read-RequiredText -Prompt '固定话题标题' }
    $useContentLibrary = Read-YesNo -Prompt '正文是否从内容库随机抽取（与评论共用）？' -Default $true
    $content = if ($useContentLibrary) { '' } else { Read-RequiredText -Prompt '固定话题正文' }
    $workflow = @($group.Workflow)
    $workflow += [pscustomobject]@{
        Type              = 'CreateTopic'
        Title             = $title
        Content           = $content
        UseTitleLibrary   = $useTitleLibrary
        UseContentLibrary = $useContentLibrary
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host '创建话题任务已添加，保存后正式运行。' -ForegroundColor Green
}

function Edit-EditableStep {
    $groups = @(Get-EditableGroups)
    $groupIndex = Select-EditableGroupIndex
    if ($groupIndex -lt 0) {
        return
    }
    $group = $groups[$groupIndex]
    $stepIndex = Select-EditableStepIndex -Group $group
    if ($stepIndex -lt 0) {
        return
    }
    $workflow = @($group.Workflow)
    $step = $workflow[$stepIndex]
    if ([string]$step.Type -in @(
        'DocumentPreview',
        'DocumentDownload',
        'ViewExam',
        'ViewHomework',
        'ViewNotice',
        'ViewSurvey'
    )) {
        Write-Host '该查看类任务没有可修改参数。' -ForegroundColor Yellow
        return
    }
    if ($step.Type -eq 'Course') {
        $step.Title = Read-TextOrDefault -Prompt '课程名称' -Default ([string]$step.Title)
        $step.Url = Read-GroupUrl -Prompt '课程网址' -GroupId ([string]$group.GroupId) -Default ([string]$step.Url)
        $step.DwellSeconds = Read-IntegerValue -Prompt '课程停留秒数' -Default ([int]$step.DwellSeconds) -Minimum 0
    }
    elseif ($step.Type -eq 'Topic') {
        $step.Title = Read-TextOrDefault -Prompt '话题标题' -Default ([string]$step.Title)
        $step.Url = Read-GroupUrl -Prompt '话题网址' -GroupId ([string]$group.GroupId) -Default ([string]$step.Url)
        $step.Like = Read-YesNo -Prompt '是否点赞？' -Default ([bool]$step.Like)
        $currentComment = [string](Get-ConfigValue $step 'Comment' '')
        $currentLibrary = [bool](Get-ConfigValue $step 'UseCommentLibrary' $false)
        $currentDisplay = if ($currentLibrary) { '评论库随机抽取' } elseif ($currentComment) { $currentComment } else { '不评论' }
        Write-Host ("当前评论方式：{0}" -f $currentDisplay)
        Write-Host '直接回车保持；输入 L 改为评论库随机；输入 - 清空评论；输入其他文字设为固定评论。'
        $comment = (Read-Host '新设置').Trim()
        if ($comment -eq '-') {
            $step | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue $false -Force
            $step.Comment = ''
        }
        elseif ($comment -ieq 'L') {
            $step | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue $true -Force
            $step.Comment = ''
        }
        elseif ($comment) {
            $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
            if ($comment.Length -lt $minimum) {
                Write-Host ("新评论不足 {0} 字，本次未修改评论。" -f $minimum) -ForegroundColor Yellow
            }
            else {
                $step | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue $false -Force
                $step.Comment = $comment
            }
        }
    }
    elseif ($step.Type -eq 'CreateTopic') {
        $titleFromLibrary = [bool](Get-ConfigValue $step 'UseTitleLibrary' $false)
        $contentFromLibrary = [bool](Get-ConfigValue $step 'UseContentLibrary' $false)
        $titleDisplay = if ($titleFromLibrary) { '话题标题库随机抽取' } else { [string]$step.Title }
        $contentDisplay = if ($contentFromLibrary) { '内容库随机抽取' } else { [string]$step.Content }
        Write-Host ("当前标题方式：{0}" -f $titleDisplay)
        Write-Host '直接回车保持；输入 L 改为话题标题库随机；输入其他文字设为固定标题。'
        $newTitle = (Read-Host '标题设置').Trim()
        if ($newTitle -ieq 'L') {
            $step | Add-Member -NotePropertyName UseTitleLibrary -NotePropertyValue $true -Force
            $step.Title = ''
        }
        elseif ($newTitle) {
            $step | Add-Member -NotePropertyName UseTitleLibrary -NotePropertyValue $false -Force
            $step.Title = $newTitle
        }
        Write-Host ("当前正文方式：{0}" -f $contentDisplay)
        Write-Host '直接回车保持；输入 L 改为内容库随机；输入其他文字设为固定正文。'
        $newContent = (Read-Host '正文设置').Trim()
        if ($newContent -ieq 'L') {
            $step | Add-Member -NotePropertyName UseContentLibrary -NotePropertyValue $true -Force
            $step.Content = ''
        }
        elseif ($newContent) {
            $step | Add-Member -NotePropertyName UseContentLibrary -NotePropertyValue $false -Force
            $step.Content = $newContent
        }
    }
    else {
        $step.Seconds = Read-IntegerValue -Prompt '等待秒数' -Default ([int]$step.Seconds) -Minimum 0
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host '步骤已更新。' -ForegroundColor Green
}

function Remove-EditableStep {
    $groups = @(Get-EditableGroups)
    $groupIndex = Select-EditableGroupIndex
    if ($groupIndex -lt 0) {
        return
    }
    $group = $groups[$groupIndex]
    $stepIndex = Select-EditableStepIndex -Group $group
    if ($stepIndex -lt 0) {
        return
    }
    $workflow = @($group.Workflow)
    if (-not (Read-YesNo -Prompt ("确认删除步骤 [{0}] 吗？" -f (Get-ConfigValue $workflow[$stepIndex] 'Title' ($stepIndex + 1))) -Default $false)) {
        return
    }
    $remaining = @()
    for ($i = 0; $i -lt $workflow.Count; $i++) {
        if ($i -ne $stepIndex) {
            $remaining += $workflow[$i]
        }
    }
    $group.Workflow = $remaining
    Set-EditableGroups -Groups $groups
    Write-Host '步骤已删除。' -ForegroundColor Green
}

function Save-EditedConfiguration {
    $groups = @(Get-EditableGroups)
    if ($groups.Count -eq 0) {
        Write-Host '至少需要一个群组，无法保存。' -ForegroundColor Yellow
        return $false
    }
    $empty = @($groups | Where-Object { @(Get-ConfigValue $_ 'Workflow' @()).Count -eq 0 })
    if ($empty.Count -gt 0) {
        Write-Host ("以下群组还没有任务步骤，请至少添加一个步骤：{0}" -f (($empty | ForEach-Object { $_.Name }) -join '、')) -ForegroundColor Yellow
        return $false
    }
    try {
        Set-EditableGroups -Groups $groups
        Save-JsonFile -Path $ConfigPath -Value $script:Config
        Initialize-Config
        Write-Host '配置已保存并重新加载。' -ForegroundColor Green
        return $true
    }
    catch {
        Write-Host ("配置校验失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        return $false
    }
}

function Get-WebGroupPageTitle {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$Fallback
    )
    $previousProgressPreference = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 12
        if ($response.Content -match '(?is)<title[^>]*>(.*?)</title>') {
            $title = [System.Net.WebUtility]::HtmlDecode($Matches[1])
            $title = [regex]::Replace($title, '\s+', ' ').Trim()
            $title = [regex]::Replace($title, '\s+[-|—]\s+[^-|—]{1,40}$', '').Trim()
            $title = [regex]::Replace($title, '\s*[-|—]\s*目标平台\s*$', '').Trim()
            if ($title -and
                $title -notmatch '登录|注册|个人中心|我的群组' -and
                $title -notmatch '^目标平台$' -and
                $title.Length -le 120) {
                return $title
            }
        }
    }
    catch {
    }
    finally {
        $ProgressPreference = $previousProgressPreference
    }
    return $Fallback
}

function Get-WebGroupWebContent {
    param([Parameter(Mandatory = $true)][string]$Url)
    $previousProgressPreference = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        return (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20).Content
    }
    finally {
        $ProgressPreference = $previousProgressPreference
    }
}

function Get-WebGroupBaseUrl {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$GroupId
    )
    if ($Url -notmatch '^(?<origin>https?://[^/]+)/group/(?<groupId>\d+)') {
        throw "无法从网址识别群组地址：$Url"
    }
    if ($Matches.groupId -ne $GroupId) {
        throw "网址中的群组 ID 与当前群组不一致：$Url"
    }
    return "$($Matches.origin)/group/$GroupId"
}

function Get-WebGroupGroupDiscovery {
    param([Parameter(Mandatory = $true)][string]$GroupUrl)
    if ($GroupUrl -notmatch '^https?://[^/]+/group/(\d+)') {
        throw "无法从网址识别群组 ID：$GroupUrl"
    }
    $groupId = $Matches[1]
    $base = Get-WebGroupBaseUrl -Url $GroupUrl -GroupId $groupId
    $courseHtml = Get-WebGroupWebContent -Url "$base/courses"
    $topicHtml = Get-WebGroupWebContent -Url "$base/topics"
    $examHtml = Get-WebGroupWebContent -Url "$base/exams"
    $homeworkHtml = Get-WebGroupWebContent -Url "$base/homeworks"
    $surveyHtml = Get-WebGroupWebContent -Url "$base/surveys"

    $courses = @()
    $seenCourses = @{}
    foreach ($match in [regex]::Matches(
        $courseHtml,
        '(?is)<a[^>]+href=["'']?(?:https?://[^/"'']+)?/group/' + $groupId +
        '/course/(\d+)/?["'']?[^>]*>\s*<p[^>]+title=["'']([^"'']+)["'']',
        'IgnoreCase'
    )) {
        $courseId = $match.Groups[1].Value
        if ($seenCourses.ContainsKey($courseId)) {
            continue
        }
        $seenCourses[$courseId] = $true
        $title = [System.Net.WebUtility]::HtmlDecode($match.Groups[2].Value).Trim()
        if ($title) {
            $courses += [pscustomobject]@{
                Id    = $courseId
                Title = $title
                Url   = "$base/course/$courseId"
            }
        }
    }

    $topics = @()
    $seenTopics = @{}
    foreach ($match in [regex]::Matches(
        $topicHtml,
        '(?is)<a[^>]+href=["'']?(?:https?://[^/"'']+)?/group/' + $groupId +
        '/topics/(\d+)-\d+["'']?[^>]*>([\s\S]*?)</a>',
        'IgnoreCase'
    )) {
        $topicId = $match.Groups[1].Value
        if ($seenTopics.ContainsKey($topicId)) {
            continue
        }
        $title = [System.Net.WebUtility]::HtmlDecode(
            [regex]::Replace($match.Groups[2].Value, '<[^>]+>', ' ')
        )
        $title = [regex]::Replace($title, '\s+', ' ').Trim()
        if (-not $title -or $title -in @('活动通知', '回复', '点赞')) {
            continue
        }
        $seenTopics[$topicId] = $true
        $topics += [pscustomobject]@{
            Id    = $topicId
            Title = $title
            Url   = "$base/topics/$topicId-1"
        }
    }

    function Get-PageCount {
        param([string]$Html, [string]$Pattern)
        $match = [regex]::Match($Html, $Pattern)
        if ($match.Success) {
            return [int]$match.Groups[1].Value
        }
        return 0
    }

    $groupName = Get-WebGroupPageTitle -Url "$base/topics" -Fallback ("群组 $groupId")
    return [pscustomobject]@{
        GroupId         = $groupId
        Name            = $groupName
        StartUrl        = "$base/topics"
        Courses         = @($courses)
        Topics          = @($topics)
        CourseCount     = Get-PageCount -Html $courseHtml -Pattern '课程：\s*(\d+)'
        TopicCount      = Get-PageCount -Html $topicHtml -Pattern '话题：\s*(\d+)'
        ExamCount       = Get-PageCount -Html $examHtml -Pattern '考试：\s*(\d+)'
        HomeworkCount   = Get-PageCount -Html $homeworkHtml -Pattern '作业总数：\s*(\d+)'
        SurveyCount     = Get-PageCount -Html $surveyHtml -Pattern '投票总数：\s*(\d+)'
    }
}

function Add-WebGroupUrlsInOneStep {
    $inputLines = @()
    Write-Host ''
    Write-Host '把群组首页网址粘贴到下面，程序会自动扫描课程和最新话题。' -ForegroundColor Cyan
    Write-Host '也可以粘贴具体课程或话题网址。每条一行，输入空行后开始。' -ForegroundColor Gray
    while ($true) {
        $line = (Read-Host '粘贴网址').Trim()
        if (-not $line) {
            break
        }
        $inputLines += $line
    }
    if ($inputLines.Count -eq 0) {
        Write-Host '没有输入网址。' -ForegroundColor Yellow
        return
    }
    $descriptors = @()
    foreach ($line in $inputLines) {
        foreach ($token in @($line -split '[\s;；,，]+')) {
            $url = $token.Trim()
            if (-not $url) {
                continue
            }
            if ($url -match '^https?://[^/\s]+/group/(\d+)/(course|topics)/(\d+)(?:-\d+)?(?:[/?#]|$)') {
                $groupId = $Matches[1]
                $kind = $Matches[2]
                $itemId = $Matches[3]
                $type = if ($kind -eq 'course') { 'Course' } else { 'Topic' }
                $descriptors += [pscustomobject]@{
                    Type     = $type
                    GroupId  = $groupId
                    ItemId   = $itemId
                    Url      = $url
                    IsCourse = ($type -eq 'Course')
                    Title    = ''
                }
            }
            elseif ($url -match '^https?://[^/\s]+/group/(\d+)(?:/topics)?/?(?:[?#].*)?$') {
                $groupId = $Matches[1]
                $descriptors += [pscustomobject]@{
                    Type     = 'Group'
                    GroupId  = $groupId
                    ItemId   = ''
                    Url      = $url
                    IsCourse = $false
                    Title    = ''
                }
            }
            else {
                Write-Host ("无法识别，已忽略：{0}" -f $url) -ForegroundColor Yellow
            }
        }
    }
    if ($descriptors.Count -eq 0) {
        Write-Host '没有可识别的网页群组、课程或话题网址。' -ForegroundColor Yellow
        return
    }

    $groupDescriptors = @($descriptors | Where-Object { $_.Type -eq 'Group' })
    $discoveries = @{}
    $replaceScannedGroupTasks = $false
    if ($groupDescriptors.Count -gt 0) {
        foreach ($groupDescriptor in $groupDescriptors) {
            $groupId = [string]$groupDescriptor.GroupId
            if ($discoveries.ContainsKey($groupId)) {
                continue
            }
            Write-Host ("正在扫描群组 {0} 的课程、话题、考试、作业和投票..." -f $groupId) -ForegroundColor Cyan
            try {
                $discovery = Get-WebGroupGroupDiscovery -GroupUrl $groupDescriptor.Url
                $discoveries[$groupId] = $discovery
                $groupDescriptor.Title = $discovery.Name
                Write-Host ("  识别到：{0} 门课程、{1} 个话题、{2} 场考试、{3} 个作业、{4} 个投票" -f $discovery.CourseCount, $discovery.TopicCount, $discovery.ExamCount, $discovery.HomeworkCount, $discovery.SurveyCount) -ForegroundColor Green
            }
            catch {
                Write-Host ("  自动扫描失败：{0}" -f $_.Exception.Message) -ForegroundColor Yellow
            }
        }
        $includeAllCourses = Read-YesNo -Prompt '自动把扫描到的全部课程加入任务吗？' -Default $true
        $maxDiscoveredTopics = 0
        foreach ($discovery in @($discoveries.Values)) {
            $maxDiscoveredTopics = [Math]::Max($maxDiscoveredTopics, @($discovery.Topics).Count)
        }
        $autoLikeCount = if ($maxDiscoveredTopics -gt 0) {
            Read-IntegerValue -Prompt '每个扫描群组选择多少个话题执行点赞' -Default 3 -Minimum 0
        }
        else {
            0
        }
        $autoCommentCount = if ($maxDiscoveredTopics -gt 0) {
            Read-IntegerValue -Prompt '每个扫描群组选择多少个话题执行评论（从评论库随机抽取）' -Default $autoLikeCount -Minimum 0
        }
        else {
            0
        }
        if ($autoCommentCount -gt 0) {
            $libraryEntries = @(Get-CommentLibraryEntries)
            if ($libraryEntries.Count -eq 0) {
                throw "评论库为空，无法创建评论任务。请先在编辑菜单中选择 [2] 编辑评论库。"
            }
            Write-Host ("评论库当前有 {0} 条可用评论，程序运行时随机抽取。" -f $libraryEntries.Count) -ForegroundColor Green
        }
        if ($autoLikeCount -ne $autoCommentCount) {
            Write-Host '注意：点赞数量和评论数量不同，因此部分话题只会执行其中一种操作。需要每条任务都同时点赞和评论时，请把两个数量设为相同。' -ForegroundColor DarkYellow
        }
        $replaceScannedGroupTasks = Read-YesNo -Prompt '按本次数量重建扫描到的群组任务吗？选择 Y 会先清除这些群组的原有步骤，再按本次课程、点赞和评论数量重新生成' -Default $true
        Write-Host '说明：课程和普通话题会生成可执行步骤；考试、作业、投票只识别数量，不会代答、代填或投票。' -ForegroundColor DarkYellow
        $autoTopicCount = [Math]::Max($autoLikeCount, $autoCommentCount)
        $expandedDescriptors = @()
        foreach ($descriptor in $descriptors) {
            $expandedDescriptors += $descriptor
            if ($descriptor.Type -ne 'Group' -or -not $discoveries.ContainsKey([string]$descriptor.GroupId)) {
                continue
            }
            $discovery = $discoveries[[string]$descriptor.GroupId]
            if ($includeAllCourses) {
                foreach ($course in @($discovery.Courses)) {
                    $expandedDescriptors += [pscustomobject]@{
                        Type     = 'Course'
                        GroupId  = [string]$discovery.GroupId
                        ItemId   = [string]$course.Id
                        Url      = [string]$course.Url
                        IsCourse = $true
                        Title    = [string]$course.Title
                        AutoManaged = $true
                    }
                }
            }
            $selectedTopics = @(@($discovery.Topics) | Select-Object -First $autoTopicCount)
            for ($topicIndex = 0; $topicIndex -lt $selectedTopics.Count; $topicIndex++) {
                $topic = $selectedTopics[$topicIndex]
                $expandedDescriptors += [pscustomobject]@{
                    Type     = 'Topic'
                    GroupId  = [string]$discovery.GroupId
                    ItemId   = [string]$topic.Id
                    Url      = [string]$topic.Url
                    IsCourse = $false
                    Title    = [string]$topic.Title
                    AutoManaged = $true
                    AutoLike = ($topicIndex -lt $autoLikeCount)
                    AutoUseCommentLibrary = ($topicIndex -lt $autoCommentCount)
                }
            }
        }
        $descriptors = $expandedDescriptors
    }

    $hasCourse = @($descriptors | Where-Object { $_.Type -eq 'Course' }).Count -gt 0
    $hasTopic = @($descriptors | Where-Object { $_.Type -eq 'Topic' }).Count -gt 0
    $explicitTopics = @($descriptors | Where-Object { $_.Type -eq 'Topic' -and -not [bool](Get-ConfigValue $_ 'AutoManaged' $false) })
    $courseDwell = 10
    $explicitTopicLike = $true
    $explicitTopicUseLibrary = $false
    $explicitTopicComment = ''
    if ($hasCourse) {
        $courseDwell = Read-IntegerValue -Prompt '这批课程统一停留秒数' -Default 10 -Minimum 0
    }
    if ($explicitTopics.Count -gt 0) {
        $explicitTopicLike = Read-YesNo -Prompt '手动指定的话题是否点赞？' -Default $true
        $explicitTopicUseLibrary = Read-YesNo -Prompt '手动指定的话题是否使用评论库随机评论？' -Default $true
        if ($explicitTopicUseLibrary) {
            $entries = @(Get-CommentLibraryEntries)
            if ($entries.Count -eq 0) {
                throw '评论库为空，无法为手动指定的话题创建随机评论任务。'
            }
        }
        else {
            $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
            while ($true) {
                $explicitTopicComment = (Read-Host ("统一固定评论（至少 {0} 字；直接回车不评论）" -f $minimum)).Trim()
                if (-not $explicitTopicComment -or $explicitTopicComment.Length -ge $minimum) {
                    break
                }
                Write-Host ("评论不足 {0} 字，请重新输入。" -f $minimum) -ForegroundColor Yellow
            }
        }
    }

    $groups = @(Get-EditableGroups)
    if ($replaceScannedGroupTasks) {
        foreach ($group in $groups) {
            if ($discoveries.ContainsKey([string]$group.GroupId)) {
                $group.Workflow = @()
                Write-Host ("已清除群组 [{0}] 的旧步骤，将按本次数量重新生成。" -f $group.Name) -ForegroundColor DarkYellow
            }
        }
    }
    $addedSteps = 0
    $addedGroups = 0
    $updatedSteps = 0
    $skipped = 0
    foreach ($descriptor in $descriptors) {
        $groupIndex = -1
        for ($i = 0; $i -lt $groups.Count; $i++) {
            if ([string]$groups[$i].GroupId -eq [string]$descriptor.GroupId) {
                $groupIndex = $i
                break
            }
        }
        if ($groupIndex -lt 0) {
            $groupId = [string]$descriptor.GroupId
            $startUrl = if ($descriptor.Type -eq 'Group') {
                $descriptor.Url
            }
            else {
                $originMatch = [regex]::Match([string]$descriptor.Url, '^(https?://[^/]+)')
                if (-not $originMatch.Success) {
                    throw "无法从网址识别目标站点：$($descriptor.Url)"
                }
                "$($originMatch.Groups[1].Value)/group/$groupId/topics"
            }
            $groupName = if ($discoveries.ContainsKey($groupId)) {
                [string]$discoveries[$groupId].Name
            }
            else {
                Get-WebGroupPageTitle -Url $startUrl -Fallback ("群组 $groupId")
            }
            $newGroup = [pscustomobject]@{
                Name     = $groupName
                GroupId  = $groupId
                StartUrl = $startUrl
                Workflow = @()
            }
            $groups += $newGroup
            $groupIndex = $groups.Count - 1
            $addedGroups++
            Write-Host ("自动创建群组 [{0}]（ID：{1}）" -f $groupName, $groupId) -ForegroundColor DarkYellow
        }
        if ($descriptor.Type -eq 'Group') {
            continue
        }
        $group = $groups[$groupIndex]
        $workflow = @($group.Workflow)
        $exists = @($workflow | Where-Object {
            [string]$_.Type -eq [string]$descriptor.Type -and [string]$_.Url -eq [string]$descriptor.Url
        }).Count -gt 0
        if ($exists) {
            if ([bool](Get-ConfigValue $descriptor 'AutoManaged' $false)) {
                $existingStep = @($workflow | Where-Object {
                    [string]$_.Type -eq [string]$descriptor.Type -and [string]$_.Url -eq [string]$descriptor.Url
                }) | Select-Object -First 1
                if ($descriptor.Type -eq 'Course') {
                    $existingStep.DwellSeconds = $courseDwell
                }
                else {
                    $existingStep.Like = [bool]$descriptor.AutoLike
                    $existingStep | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue ([bool]$descriptor.AutoUseCommentLibrary) -Force
                    $existingStep.Comment = ''
                }
                $updatedSteps++
                Write-Host ("已按本次扫描设置更新：{0}" -f $descriptor.Url) -ForegroundColor DarkYellow
                continue
            }
            $skipped++
            Write-Host ("已存在，跳过：{0}" -f $descriptor.Url) -ForegroundColor DarkYellow
            continue
        }
        if ($descriptor.Type -eq 'Course') {
            $title = if ($descriptor.Title) {
                [string]$descriptor.Title
            }
            else {
                Get-WebGroupPageTitle -Url $descriptor.Url -Fallback ("课程 {0}" -f $descriptor.ItemId)
            }
            $workflow += [pscustomobject]@{
                Type         = 'Course'
                Title        = $title
                Url          = $descriptor.Url
                DwellSeconds = $courseDwell
            }
            Write-Host ("已添加课程：{0}" -f $title) -ForegroundColor Green
        }
        else {
            $title = if ($descriptor.Title) {
                [string]$descriptor.Title
            }
            else {
                Get-WebGroupPageTitle -Url $descriptor.Url -Fallback ("话题 {0}" -f $descriptor.ItemId)
            }
            $workflow += [pscustomobject]@{
                Type    = 'Topic'
                Title   = $title
                Url     = $descriptor.Url
                Like    = if ([bool](Get-ConfigValue $descriptor 'AutoManaged' $false)) { [bool]$descriptor.AutoLike } else { $explicitTopicLike }
                Comment = if ([bool](Get-ConfigValue $descriptor 'AutoManaged' $false)) { '' } else { $explicitTopicComment }
                UseCommentLibrary = if ([bool](Get-ConfigValue $descriptor 'AutoManaged' $false)) { [bool]$descriptor.AutoUseCommentLibrary } else { $explicitTopicUseLibrary }
            }
            $modeText = if ([bool](Get-ConfigValue $descriptor 'AutoManaged' $false)) {
                $tags = @()
                if ([bool]$descriptor.AutoLike) { $tags += '点赞' }
                if ([bool]$descriptor.AutoUseCommentLibrary) { $tags += '评论库随机评论' }
                if ($tags.Count -eq 0) { '不操作' } else { $tags -join ' + ' }
            }
            else {
                if ($explicitTopicUseLibrary) { '点赞设置 + 评论库随机评论' } elseif ($explicitTopicComment) { '固定评论' } else { '仅按点赞设置' }
            }
            Write-Host ("已添加话题：{0}（{1}）" -f $title, $modeText) -ForegroundColor Green
        }
        $group.Workflow = $workflow
        $addedSteps++
    }
    Set-EditableGroups -Groups $groups
    Write-Host ''
    Write-Host ("解析完成：新增 {0} 个群组、{1} 个步骤，更新 {2} 个步骤，跳过 {3} 个重复项。" -f $addedGroups, $addedSteps, $updatedSteps, $skipped) -ForegroundColor Cyan
    if ($addedSteps -gt 0 -or $updatedSteps -gt 0) {
        [void](Save-EditedConfiguration)
    }
}

function Find-ExistingStepLocation {
    param(
        [Parameter(Mandatory = $true)][object[]]$Groups,
        [Parameter(Mandatory = $true)][string]$Url
    )
    for ($g = 0; $g -lt $Groups.Count; $g++) {
        $workflow = @($Groups[$g].Workflow)
        for ($s = 0; $s -lt $workflow.Count; $s++) {
            if ([string](Get-ConfigValue $workflow[$s] 'Url' '') -eq $Url) {
                return [pscustomobject]@{
                    GroupIndex = $g
                    StepIndex  = $s
                    Step       = $workflow[$s]
                }
            }
        }
    }
    return $null
}

function ConvertTo-OptionalBoolean {
    param(
        [string]$Text,
        [bool]$Default
    )
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $Default
    }
    $value = $Text.Trim().ToLowerInvariant()
    if ($value -in @('1', 'y', 'yes', 'true', '是', '要', '点赞')) {
        return $true
    }
    if ($value -in @('0', 'n', 'no', 'false', '否', '不要', '不点赞')) {
        return $false
    }
    throw "无法识别布尔值：$Text（请用 Y 或 N）"
}

function Invoke-BatchTaskTextEdit {
    if (@(Get-EditableGroups).Count -eq 0) {
        Write-Host '当前没有群组，请先一键添加群组或网址。' -ForegroundColor Yellow
        return
    }
    Write-Host ''
    Write-Host '================ 批量文本设置 ================' -ForegroundColor Cyan
    Write-Host '每行输入一条命令，全部输入完后再按一次回车。' -ForegroundColor Gray
    Write-Host '格式一（完整）：'
    Write-Host '  课程|标题|网址|停留秒数'
    Write-Host '  话题|标题|网址|Y或N|评论'
    Write-Host '格式二（网址优先，适合批量改已有任务）：'
    Write-Host '  课程|网址|新的停留秒数'
    Write-Host '  话题|网址|新的Y或N|新评论'
    Write-Host '  话题|网址|Y|评论       （标题自动沿用）'
    Write-Host '格式三（批量修改所有已有任务）：'
    Write-Host '  全部话题|Y或N|统一评论'
    Write-Host '  全部课程|统一停留秒数'
    Write-Host '  评论位置输入 - 表示清空；留空表示保持原值。'
    Write-Host '网址对应的任务已存在时会原位修改；不存在时会追加。' -ForegroundColor DarkYellow
    Write-Host '===============================================' -ForegroundColor Cyan

    $lines = @()
    while ($true) {
        $line = (Read-Host '批量命令').Trim()
        if (-not $line) {
            break
        }
        $lines += $line
    }
    if ($lines.Count -eq 0) {
        Write-Host '没有输入命令。' -ForegroundColor Yellow
        return
    }

    $groups = @(Get-EditableGroups)
    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
    $updated = 0
    $added = 0
    $errors = 0

    foreach ($line in $lines) {
        try {
            $parts = @($line -split '\s*[|｜\t]\s*')
            $kind = $parts[0].Trim().ToUpperInvariant()
            if ($kind -in @('全部话题', 'ALLTOPIC', 'ATOPIC')) {
                $likeText = if ($parts.Count -ge 2) { $parts[1].Trim() } else { '' }
                $commentText = if ($parts.Count -ge 3) { $parts[2].Trim() } else { '' }
                if ($commentText -and $commentText -ne '-' -and $commentText.Length -lt $minimum) {
                    throw "统一评论不足 $minimum 字。"
                }
                foreach ($group in $groups) {
                    $workflow = @($group.Workflow)
                    foreach ($step in $workflow) {
                        if ([string]$step.Type -ne 'Topic') {
                            continue
                        }
                        if ($likeText) {
                            $step.Like = ConvertTo-OptionalBoolean -Text $likeText -Default ([bool]$step.Like)
                        }
                        if ($commentText -eq '-') {
                            $step.Comment = ''
                        }
                        elseif ($commentText) {
                            $step.Comment = $commentText
                        }
                        $updated++
                    }
                }
                continue
            }
            if ($kind -in @('全部课程', 'ALLCOURSE', 'ACOURSE')) {
                if ($parts.Count -lt 2) {
                    throw '缺少统一停留秒数。'
                }
                $seconds = 0
                if (-not [int]::TryParse($parts[1].Trim(), [ref]$seconds) -or $seconds -lt 0) {
                    throw '停留秒数必须是不小于 0 的整数。'
                }
                foreach ($group in $groups) {
                    foreach ($step in @($group.Workflow)) {
                        if ([string]$step.Type -eq 'Course') {
                            $step.DwellSeconds = $seconds
                            $updated++
                        }
                    }
                }
                continue
            }
            if ($kind -in @('等待', 'WAIT', 'W')) {
                if ($parts.Count -lt 3) {
                    throw '等待格式：等待|群组ID|秒数'
                }
                $groupId = $parts[1].Trim()
                $seconds = 0
                if (-not [int]::TryParse($parts[2].Trim(), [ref]$seconds) -or $seconds -lt 0) {
                    throw '等待秒数必须是不小于 0 的整数。'
                }
                $target = @($groups | Where-Object { [string]$_.GroupId -eq $groupId }) | Select-Object -First 1
                if ($null -eq $target) {
                    throw "找不到 GroupId=$groupId 的群组。"
                }
                $target.Workflow = @($target.Workflow) + [pscustomobject]@{
                    Type    = 'Wait'
                    Seconds = $seconds
                }
                $added++
                continue
            }
            if ($kind -notin @('课程', 'COURSE', 'C', '话题', 'TOPIC', 'T')) {
                throw "无法识别命令类型：$($parts[0])"
            }
            $isCourse = $kind -in @('课程', 'COURSE', 'C')
            $urlFirst = $parts.Count -ge 2 -and $parts[1].Trim() -match '^https?://'
            if ($urlFirst) {
                $url = $parts[1].Trim()
                $existing = Find-ExistingStepLocation -Groups $groups -Url $url
                if ($isCourse) {
                    $title = if ($existing) { [string]$existing.Step.Title } else { '' }
                    $dwell = if ($existing) { [int]$existing.Step.DwellSeconds } else { 10 }
                    if ($parts.Count -ge 3 -and $parts[2].Trim()) {
                        if (-not [int]::TryParse($parts[2].Trim(), [ref]$dwell) -or $dwell -lt 0) {
                            throw '课程停留秒数必须是不小于 0 的整数。'
                        }
                    }
                }
                else {
                    $title = if ($existing) { [string]$existing.Step.Title } else { '' }
                    $like = if ($existing) { [bool]$existing.Step.Like } else { $true }
                    $comment = if ($existing) { [string](Get-ConfigValue $existing.Step 'Comment' '') } else { '' }
                    if ($parts.Count -ge 3 -and $parts[2].Trim()) {
                        $like = ConvertTo-OptionalBoolean -Text $parts[2] -Default $like
                    }
                    if ($parts.Count -ge 4) {
                        $newComment = $parts[3].Trim()
                        if ($newComment -eq '-') {
                            $comment = ''
                        }
                        elseif ($newComment) {
                            if ($newComment.Length -lt $minimum) {
                                throw "话题评论不足 $minimum 字。"
                            }
                            $comment = $newComment
                        }
                    }
                }
            }
            else {
                if ($isCourse) {
                    if ($parts.Count -lt 4) {
                        throw '完整课程格式：课程|标题|网址|停留秒数'
                    }
                    $title = $parts[1].Trim()
                    $url = $parts[2].Trim()
                    $dwell = 0
                    if (-not [int]::TryParse($parts[3].Trim(), [ref]$dwell) -or $dwell -lt 0) {
                        throw '课程停留秒数必须是不小于 0 的整数。'
                    }
                }
                else {
                    if ($parts.Count -lt 4) {
                        throw '完整话题格式：话题|标题|网址|Y或N|评论'
                    }
                    $title = $parts[1].Trim()
                    $url = $parts[2].Trim()
                    $like = ConvertTo-OptionalBoolean -Text $parts[3] -Default $true
                    $comment = if ($parts.Count -ge 5) { $parts[4].Trim() } else { '' }
                    if ($comment -eq '-') {
                        $comment = ''
                    }
                    elseif ($comment -and $comment.Length -lt $minimum) {
                        throw "话题评论不足 $minimum 字。"
                    }
                }
            }
            if ($url -notmatch '^https?://[^/\s]+/group/(\d+)/') {
                throw "网址中没有有效群组 ID：$url"
            }
            $groupId = $Matches[1]
            $groupIndex = -1
            for ($i = 0; $i -lt $groups.Count; $i++) {
                if ([string]$groups[$i].GroupId -eq $groupId) {
                    $groupIndex = $i
                    break
                }
            }
            if ($groupIndex -lt 0) {
                $originMatch = [regex]::Match([string]$url, '^(https?://[^/]+)')
                if (-not $originMatch.Success) {
                    throw "无法从网址识别目标站点：$url"
                }
                $startUrl = "$($originMatch.Groups[1].Value)/group/$groupId/topics"
                $groups += [pscustomobject]@{
                    Name     = Get-WebGroupPageTitle -Url $startUrl -Fallback ("群组 $groupId")
                    GroupId  = $groupId
                    StartUrl = $startUrl
                    Workflow = @()
                }
                $groupIndex = $groups.Count - 1
            }
            if (-not $title) {
                $fallback = if ($isCourse) { "课程 $groupId" } else { "话题 $groupId" }
                $title = Get-WebGroupPageTitle -Url $url -Fallback $fallback
            }
            $existing = Find-ExistingStepLocation -Groups $groups -Url $url
            if ($isCourse) {
                $newStep = [pscustomobject]@{
                    Type         = 'Course'
                    Title        = $title
                    Url          = $url
                    DwellSeconds = $dwell
                }
            }
            else {
                $newStep = [pscustomobject]@{
                    Type    = 'Topic'
                    Title   = $title
                    Url     = $url
                    Like    = $like
                    Comment = $comment
                }
            }
            if ($null -ne $existing) {
                $workflow = @($groups[$existing.GroupIndex].Workflow)
                $workflow[$existing.StepIndex] = $newStep
                $groups[$existing.GroupIndex].Workflow = $workflow
                $updated++
            }
            else {
                $groups[$groupIndex].Workflow = @($groups[$groupIndex].Workflow) + $newStep
                $added++
            }
        }
        catch {
            $errors++
            Write-Host ("该行未应用：{0}；原因：{1}" -f $line, $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    Set-EditableGroups -Groups $groups
    Write-Host ''
    Write-Host ("批量设置完成：修改 {0} 项，新增 {1} 项，失败 {2} 项。" -f $updated, $added, $errors) -ForegroundColor Cyan
    if ($updated -gt 0 -or $added -gt 0) {
        [void](Save-EditedConfiguration)
    }
}

function Save-CommentLibraryEntries {
    param([Parameter(Mandatory = $true)][string[]]$Entries)
    $path = Get-CommentLibraryPath
    $parent = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $lines = @(
        '# 每行一条评论。空行和以 # 开头的行会被忽略。'
        '# 每条评论必须达到配置中的最小字数。'
        ''
    ) + @($Entries)
    $lines | Set-Content -LiteralPath $path -Encoding UTF8
}

function Invoke-CommentLibraryEditor {
    while ($true) {
        $path = Get-CommentLibraryPath
        try {
            $entries = @(Get-CommentLibraryEntries)
            $loadError = ''
        }
        catch {
            $entries = @()
            $loadError = $_.Exception.Message
        }
        Write-Host ''
        Write-Host '======= 内容库（话题正文与评论共用） =======' -ForegroundColor Cyan
        Write-Host ("文件：{0}" -f $path)
        Write-Host ("可用内容：{0} 条" -f $entries.Count)
        if ($loadError) {
            Write-Host ("读取错误：{0}" -f $loadError) -ForegroundColor Red
        }
        Write-Host '[1] 查看全部内容'
        Write-Host '[2] 批量添加内容文本（每行一条）'
        Write-Host '[3] 修改指定内容文本'
        Write-Host '[4] 删除指定内容文本'
        Write-Host '[5] 清空内容库'
        Write-Host '[6] 将现有全部话题设为：点赞 + 从评论库随机评论'
        Write-Host '[0] 返回'
        Write-Host '========================================' -ForegroundColor Cyan
        $choice = (Read-Host '请选择').Trim()
        try {
            switch ($choice) {
                '1' {
                    if ($entries.Count -eq 0) {
                        Write-Host '评论库为空。' -ForegroundColor Yellow
                    }
                    else {
                        for ($i = 0; $i -lt $entries.Count; $i++) {
                            Write-Host ("{0:D2}. {1}" -f ($i + 1), $entries[$i])
                        }
                    }
                }
                '2' {
                    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
                    $added = 0
                    Write-Host '每行输入一条评论，输入空行结束。'
                    while ($true) {
                        $line = (Read-Host '新评论').Trim()
                        if (-not $line) {
                            break
                        }
                        if ($line.Length -lt $minimum) {
                            Write-Host ("不足 {0} 字，已忽略：{1}" -f $minimum, $line) -ForegroundColor Yellow
                            continue
                        }
                        $entries += $line
                        $added++
                    }
                    if ($added -gt 0) {
                        Save-CommentLibraryEntries -Entries $entries
                        Write-Host ("已添加 {0} 条评论。" -f $added) -ForegroundColor Green
                    }
                }
                '3' {
                    if ($entries.Count -eq 0) {
                        throw '评论库为空。'
                    }
                    $index = Read-IntegerValue -Prompt ("要修改的评论编号（1-{0}）" -f $entries.Count) -Default 1 -Minimum 1 -Maximum $entries.Count
                    $index--
                    Write-Host ("原评论：{0}" -f $entries[$index])
                    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)
                    while ($true) {
                        $newText = Read-RequiredText -Prompt '修改后的评论'
                        if ($newText.Length -ge $minimum) {
                            break
                        }
                        Write-Host ("评论不足 {0} 字。" -f $minimum) -ForegroundColor Yellow
                    }
                    $entries[$index] = $newText
                    Save-CommentLibraryEntries -Entries $entries
                    Write-Host '评论已修改。' -ForegroundColor Green
                }
                '4' {
                    if ($entries.Count -eq 0) {
                        throw '评论库为空。'
                    }
                    $index = Read-IntegerValue -Prompt ("要删除的评论编号（1-{0}）" -f $entries.Count) -Default 1 -Minimum 1 -Maximum $entries.Count
                    $index--
                    Write-Host ("将删除：{0}" -f $entries[$index])
                    if (-not (Read-YesNo -Prompt '确认删除吗？' -Default $false)) {
                        break
                    }
                    $newEntries = @()
                    for ($i = 0; $i -lt $entries.Count; $i++) {
                        if ($i -ne $index) {
                            $newEntries += $entries[$i]
                        }
                    }
                    Save-CommentLibraryEntries -Entries $newEntries
                    Write-Host '评论已删除。' -ForegroundColor Green
                }
                '5' {
                    if (Read-YesNo -Prompt '确认清空整个评论库吗？' -Default $false) {
                        Save-CommentLibraryEntries -Entries @()
                        Write-Host '评论库已清空。' -ForegroundColor Green
                    }
                }
                '6' {
                    if ($entries.Count -eq 0) {
                        throw '评论库为空，无法切换评论任务。'
                    }
                    $groups = @(Get-EditableGroups)
                    $changed = 0
                    foreach ($group in $groups) {
                        foreach ($step in @($group.Workflow)) {
                            if ([string]$step.Type -eq 'Topic') {
                                $step.Like = $true
                                $step | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue $true -Force
                                $step.Comment = ''
                                $changed++
                            }
                        }
                    }
                    Set-EditableGroups -Groups $groups
                    Write-Host ("已将 {0} 个话题设为点赞 + 评论库随机评论，保存后生效。" -f $changed) -ForegroundColor Green
                    [void](Save-EditedConfiguration)
                }
                '0' { return }
                default { Write-Host '请输入 0-6。' -ForegroundColor Yellow }
            }
        }
        catch {
            Write-Host ("评论库操作失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        }
    }
}

function Save-TopicTitleLibraryEntries {
    param([Parameter(Mandatory = $true)][string[]]$Entries)
    $path = Get-TopicTitleLibraryPath
    $parent = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $lines = @(
        '# 每行一个话题标题。空行和以 # 开头的行会被忽略。'
        '# 发布新话题任务会从此库随机抽取标题。'
        ''
    ) + @($Entries)
    $lines | Set-Content -LiteralPath $path -Encoding UTF8
}

function Invoke-TopicTitleLibraryEditor {
    while ($true) {
        $path = Get-TopicTitleLibraryPath
        $entries = @(Get-TopicTitleLibraryEntries)
        Write-Host ''
        Write-Host '================ 话题标题库 ================' -ForegroundColor Cyan
        Write-Host ("文件：{0}" -f $path)
        Write-Host ("可用标题：{0} 条" -f $entries.Count)
        Write-Host '[1] 查看全部标题'
        Write-Host '[2] 批量添加标题（每行一条）'
        Write-Host '[3] 修改指定标题'
        Write-Host '[4] 删除指定标题'
        Write-Host '[5] 清空标题库'
        Write-Host '[0] 返回'
        Write-Host '============================================' -ForegroundColor Cyan
        $choice = (Read-Host '请选择').Trim()
        try {
            switch ($choice) {
                '1' {
                    if ($entries.Count -eq 0) {
                        Write-Host '话题标题库为空。' -ForegroundColor Yellow
                    }
                    else {
                        for ($i = 0; $i -lt $entries.Count; $i++) {
                            Write-Host ("{0:D2}. {1}" -f ($i + 1), $entries[$i])
                        }
                    }
                }
                '2' {
                    $added = 0
                    Write-Host '每行输入一个标题，输入空行结束。'
                    while ($true) {
                        $line = (Read-Host '新标题').Trim()
                        if (-not $line) {
                            break
                        }
                        $entries += $line
                        $added++
                    }
                    if ($added -gt 0) {
                        Save-TopicTitleLibraryEntries -Entries $entries
                        Write-Host ("已添加 {0} 个标题。" -f $added) -ForegroundColor Green
                    }
                }
                '3' {
                    if ($entries.Count -eq 0) {
                        throw '话题标题库为空。'
                    }
                    $index = Read-IntegerValue -Prompt ("要修改的标题编号（1-{0}）" -f $entries.Count) -Default 1 -Minimum 1 -Maximum $entries.Count
                    $index--
                    Write-Host ("原标题：{0}" -f $entries[$index])
                    $entries[$index] = Read-RequiredText -Prompt '修改后的标题'
                    Save-TopicTitleLibraryEntries -Entries $entries
                    Write-Host '标题已修改。' -ForegroundColor Green
                }
                '4' {
                    if ($entries.Count -eq 0) {
                        throw '话题标题库为空。'
                    }
                    $index = Read-IntegerValue -Prompt ("要删除的标题编号（1-{0}）" -f $entries.Count) -Default 1 -Minimum 1 -Maximum $entries.Count
                    $index--
                    Write-Host ("将删除：{0}" -f $entries[$index])
                    if (-not (Read-YesNo -Prompt '确认删除吗？' -Default $false)) {
                        break
                    }
                    $newEntries = @()
                    for ($i = 0; $i -lt $entries.Count; $i++) {
                        if ($i -ne $index) {
                            $newEntries += $entries[$i]
                        }
                    }
                    Save-TopicTitleLibraryEntries -Entries $newEntries
                    Write-Host '标题已删除。' -ForegroundColor Green
                }
                '5' {
                    if (Read-YesNo -Prompt '确认清空整个话题标题库吗？' -Default $false) {
                        Save-TopicTitleLibraryEntries -Entries @()
                        Write-Host '话题标题库已清空。' -ForegroundColor Green
                    }
                }
                '0' { return }
                default { Write-Host '请输入 0-5。' -ForegroundColor Yellow }
            }
        }
        catch {
            Write-Host ("话题标题库操作失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        }
    }
}

function Add-EditableViewTasks {
    $groups = @(Get-EditableGroups)
    $groupIndex = Select-EditableGroupIndex
    if ($groupIndex -lt 0) {
        return
    }
    $group = $groups[$groupIndex]
    $workflow = @($group.Workflow)
    $definitions = @(
        [pscustomobject]@{ Type = 'DocumentPreview'; Label = '预览学习资料' },
        [pscustomobject]@{ Type = 'DocumentDownload'; Label = '下载学习资料' },
        [pscustomobject]@{ Type = 'ViewExam'; Label = '查看在线考试' },
        [pscustomobject]@{ Type = 'ViewHomework'; Label = '查看作业' },
        [pscustomobject]@{ Type = 'ViewNotice'; Label = '查看群组公告' },
        [pscustomobject]@{ Type = 'ViewSurvey'; Label = '查看群组投票' }
    )
    $added = 0
    foreach ($definition in $definitions) {
        if (@($workflow | Where-Object { [string]$_.Type -eq $definition.Type }).Count -gt 0) {
            Write-Host ("已存在：{0}" -f $definition.Label) -ForegroundColor DarkGray
            continue
        }
        if (Read-YesNo -Prompt ("是否添加 [{0}] 任务？" -f $definition.Label) -Default $true) {
            $workflow += [pscustomobject]@{ Type = $definition.Type }
            $added++
        }
    }
    $group.Workflow = $workflow
    Set-EditableGroups -Groups $groups
    Write-Host ("已添加 {0} 个查看类任务。" -f $added) -ForegroundColor Green
}

function Invoke-ConfigEditor {
    while ($true) {
        Write-Host ''
        Write-Host '================ 编辑群组与任务 ================' -ForegroundColor Cyan
        Write-Host '[1] 自动扫描群组并生成任务（推荐）'
        Write-Host '[2] 编辑内容库（话题正文与评论共用）'
        Write-Host '[3] 编辑话题标题库'
        Write-Host '[4] 查看当前全部任务'
        Write-Host '[5] 修改单条任务'
        Write-Host '[6] 删除单条任务'
        Write-Host '[7] 删除群组'
        Write-Host '[8] 添加等待步骤'
        Write-Host '[9] 添加发布新话题任务'
        Write-Host '[10] 网页控件与识图适配'
        Write-Host '[11] 添加查看类任务'
        Write-Host '[0] 保存并返回（直接回车）'
        Write-Host '================================================' -ForegroundColor Cyan
        $choice = (Read-Host '请选择').Trim()
        if (-not $choice) {
            $choice = '0'
        }
        try {
            switch ($choice) {
                '1' { Add-WebGroupUrlsInOneStep }
                '2' { Invoke-CommentLibraryEditor }
                '3' { Invoke-TopicTitleLibraryEditor }
                '4' { Show-EditableTaskPreview }
                '5' { Edit-EditableStep }
                '6' { Remove-EditableStep }
                '7' { Remove-EditableGroup }
                '8' { Add-EditableWait }
                '9' { Add-EditableCreateTopic }
                '10' { Invoke-GuidedPageSettings }
                '11' { Add-EditableViewTasks }
                '0' {
                    if (Save-EditedConfiguration) {
                        return
                    }
                }
                default { Write-Host '请输入 0-11。' -ForegroundColor Yellow }
            }
        }
        catch {
            Write-Host ("编辑操作失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        }
    }
}

function Set-ConfigPropertyValue {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        $Value
    )
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Read-GuidedText {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Default = ''
    )
    if ($Default) {
        return Read-TextOrDefault -Prompt $Prompt -Default $Default
    }
    $value = (Read-Host ("{0} [留空]" -f $Prompt)).Trim()
    return $value
}

function Invoke-GuidedPageSettings {
    Write-Host ''
    Write-Host '================ 第 1 步：页面识别设置 ================' -ForegroundColor Cyan
    Write-Host '这些值用于定位浏览器、表单和按钮。已有正确配置时可直接按回车保留。' -ForegroundColor Gray

    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $creation = Get-ConfigValue $script:Config 'TopicCreation' @{}

    Set-ConfigPropertyValue $browser 'Executable' (Read-GuidedText `
        -Prompt '浏览器程序路径，输入 auto 自动检测' `
        -Default ([string](Get-ConfigValue $browser 'Executable' 'auto')))
    Set-ConfigPropertyValue $browser 'AddressBarAutomationId' (Read-GuidedText `
        -Prompt '浏览器地址栏控件标识' `
        -Default ([string](Get-ConfigValue $browser 'AddressBarAutomationId' 'address_bar')))
    Set-ConfigPropertyValue $browser 'TargetUrlPattern' (Read-GuidedText `
        -Prompt '用于识别目标页面的网址规则（正则表达式）' `
        -Default ([string](Get-ConfigValue $browser 'TargetUrlPattern' '^https?://[^/]+/group/\d+/')))
    Set-ConfigPropertyValue $browser 'GroupUrlTemplate' (Read-GuidedText `
        -Prompt '群组首页网址模板，使用 {0} 代表群组 ID' `
        -Default ([string](Get-ConfigValue $browser 'GroupUrlTemplate' 'https://example.invalid/group/{0}/topics')))
    Set-ConfigPropertyValue $browser 'TargetWindowTitleContains' (Read-GuidedText `
        -Prompt '目标窗口标题关键字（可留空）' `
        -Default ([string](Get-ConfigValue $browser 'TargetWindowTitleContains' '')))
    Set-ConfigPropertyValue $script:Config 'Browser' $browser

    Write-Host ''
    Write-Host '--- 验证码和识图设置 ---' -ForegroundColor DarkCyan
    $useExternalRecognizer = Read-YesNo `
        -Prompt '是否使用外部识图网页自动识别验证码？选择 N 则改为人工输入' `
        -Default ([string](Get-ConfigValue $captcha 'Mode' 'External') -eq 'External')
    $captchaMode = if ($useExternalRecognizer) { 'External' } else { 'Manual' }
    Set-ConfigPropertyValue $captcha 'Mode' $captchaMode
    if ($useExternalRecognizer) {
        Set-ConfigPropertyValue $captcha 'RecognizerWindowTitleContains' (Read-GuidedText `
            -Prompt '识图窗口标题关键字' `
            -Default ([string](Get-ConfigValue $captcha 'RecognizerWindowTitleContains' '识图')))
        Set-ConfigPropertyValue $captcha 'RecognizerChatUrl' (Read-GuidedText `
            -Prompt '识图网页地址' `
            -Default ([string](Get-ConfigValue $captcha 'RecognizerChatUrl' 'https://example.invalid/recognizer')))
        Set-ConfigPropertyValue $captcha 'AutoOpenRecognizer' (Read-YesNo `
            -Prompt '找不到识图窗口时是否自动打开识图网页？' `
            -Default ([bool](Get-ConfigValue $captcha 'AutoOpenRecognizer' $false)))
        Set-ConfigPropertyValue $captcha 'InputXPercent' (Read-IntegerValue `
            -Prompt '识图输入框横向位置百分比' `
            -Default ([int](Get-ConfigValue $captcha 'InputXPercent' 50)) `
            -Minimum 0 `
            -Maximum 100)
        Set-ConfigPropertyValue $captcha 'InputYPercent' (Read-IntegerValue `
            -Prompt '识图输入框纵向位置百分比' `
            -Default ([int](Get-ConfigValue $captcha 'InputYPercent' 88)) `
            -Minimum 0 `
            -Maximum 100)
    }
    Set-ConfigPropertyValue $captcha 'ManualFallback' (Read-YesNo `
        -Prompt '自动识图失败时是否允许人工输入？' `
        -Default ([bool](Get-ConfigValue $captcha 'ManualFallback' $true)))
    Set-ConfigPropertyValue $captcha 'CaptchaImageAutomationId' (Read-GuidedText `
        -Prompt '评论验证码图片控件标识' `
        -Default ([string](Get-ConfigValue $captcha 'CaptchaImageAutomationId' 'captcha_image')))
    Set-ConfigPropertyValue $captcha 'CaptchaInputAutomationId' (Read-GuidedText `
        -Prompt '评论验证码输入框控件标识' `
        -Default ([string](Get-ConfigValue $captcha 'CaptchaInputAutomationId' 'captcha_input')))
    Set-ConfigPropertyValue $captcha 'SubmitButtonAutomationId' (Read-GuidedText `
        -Prompt '评论提交按钮控件标识' `
        -Default ([string](Get-ConfigValue $captcha 'SubmitButtonAutomationId' 'submit_button')))
    Set-ConfigPropertyValue $captcha 'ErrorAutomationId' (Read-GuidedText `
        -Prompt '评论错误提示控件标识' `
        -Default ([string](Get-ConfigValue $captcha 'ErrorAutomationId' 'form_error')))
    Set-ConfigPropertyValue $script:Config 'Captcha' $captcha

    Write-Host ''
    Write-Host '--- 评论表单设置 ---' -ForegroundColor DarkCyan
    Set-ConfigPropertyValue $posting 'FormTitle' (Read-GuidedText `
        -Prompt '回复区域的标题文字' `
        -Default ([string](Get-ConfigValue $posting 'FormTitle' '发布回复')))
    Set-ConfigPropertyValue $posting 'FormEditorOffsetX' (Read-IntegerValue `
        -Prompt '正文编辑框相对回复标题的水平偏移像素' `
        -Default ([int](Get-ConfigValue $posting 'FormEditorOffsetX' 500)) `
        -Minimum 0 `
        -Maximum 5000)
    Set-ConfigPropertyValue $posting 'FormEditorOffsetY' (Read-IntegerValue `
        -Prompt '正文编辑框相对回复标题的垂直偏移像素' `
        -Default ([int](Get-ConfigValue $posting 'FormEditorOffsetY' 260)) `
        -Minimum 0 `
        -Maximum 5000)
    Set-ConfigPropertyValue $posting 'MinimumCommentLength' (Read-IntegerValue `
        -Prompt '评论和正文的最少字符数' `
        -Default ([int](Get-ConfigValue $posting 'MinimumCommentLength' 10)) `
        -Minimum 1 `
        -Maximum 500)
    Set-ConfigPropertyValue $posting 'OutcomeTimeoutSeconds' (Read-IntegerValue `
        -Prompt '提交后等待确认的秒数' `
        -Default ([int](Get-ConfigValue $posting 'OutcomeTimeoutSeconds' 30)) `
        -Minimum 5 `
        -Maximum 180)
    Set-ConfigPropertyValue $script:Config 'Posting' $posting

    Write-Host ''
    Write-Host '--- 新话题页面设置 ---' -ForegroundColor DarkCyan
    Set-ConfigPropertyValue $creation 'BodyAutomationId' (Read-GuidedText `
        -Prompt '新话题正文编辑区域控件标识' `
        -Default ([string](Get-ConfigValue $creation 'BodyAutomationId' 'topic_body_frame')))
    Set-ConfigPropertyValue $creation 'AgreementAutomationId' (Read-GuidedText `
        -Prompt '同意选项控件标识' `
        -Default ([string](Get-ConfigValue $creation 'AgreementAutomationId' 'agreement-checkbox')))
    Set-ConfigPropertyValue $creation 'CaptchaImageAutomationId' (Read-GuidedText `
        -Prompt '新话题验证码图片控件标识' `
        -Default ([string](Get-ConfigValue $creation 'CaptchaImageAutomationId' 'topic_captcha_image')))
    Set-ConfigPropertyValue $creation 'CaptchaInputAutomationId' (Read-GuidedText `
        -Prompt '新话题验证码输入框控件标识' `
        -Default ([string](Get-ConfigValue $creation 'CaptchaInputAutomationId' 'captcha_input')))
    Set-ConfigPropertyValue $creation 'SubmitButtonAutomationId' (Read-GuidedText `
        -Prompt '新话题提交按钮控件标识' `
        -Default ([string](Get-ConfigValue $creation 'SubmitButtonAutomationId' 'topic_submit_button')))
    Set-ConfigPropertyValue $creation 'RepeatEveryRun' (Read-YesNo `
        -Prompt '每轮是否都重新发布新话题？' `
        -Default ([bool](Get-ConfigValue $creation 'RepeatEveryRun' $true)))
    Set-ConfigPropertyValue $creation 'RetryUncertain' (Read-YesNo `
        -Prompt '新话题结果无法确认时是否允许继续重试并接受重复发布？' `
        -Default ([bool](Get-ConfigValue $creation 'RetryUncertain' $true)))
    Set-ConfigPropertyValue $script:Config 'TopicCreation' $creation
    Write-Host '页面识别设置已记录。' -ForegroundColor Green
}

function Invoke-GuidedLibraries {
    param(
        [switch]$NeedComments,
        [switch]$NeedTitles
    )
    Write-Host ''
    Write-Host '================ 内容库配置 ================' -ForegroundColor Cyan
    $minimum = [int](Get-ConfigValue (Get-ConfigValue $script:Config 'Posting' @{}) 'MinimumCommentLength' 10)

    $comments = @()
    if ($NeedComments) {
        $existingComments = @(Get-CommentLibraryEntries)
        if ($existingComments.Count -gt 0 -and
            -not (Read-YesNo -Prompt '是否清空现有正文库并重新录入？选择 N 会保留现有内容并追加' -Default $true)) {
            $comments = $existingComments
        }
        Write-Host ("逐条输入评论和新话题正文，每条至少 {0} 个字符。直接输入空行结束。" -f $minimum) -ForegroundColor Gray
        while ($true) {
            $text = (Read-Host ("正文/评论第 {0} 条（空行结束）" -f ($comments.Count + 1))).Trim()
            if (-not $text) {
                if ($comments.Count -gt 0) {
                    break
                }
                Write-Host '至少需要输入一条内容。' -ForegroundColor Yellow
                continue
            }
            if ($text.Length -lt $minimum) {
                Write-Host ("内容不足 {0} 个字符，请重新输入。" -f $minimum) -ForegroundColor Yellow
                continue
            }
            $comments += $text
        }
        Save-CommentLibraryEntries -Entries $comments
    }

    $titles = @()
    if ($NeedTitles) {
        $existingTitles = @(Get-TopicTitleLibraryEntries)
        if ($existingTitles.Count -gt 0 -and
            -not (Read-YesNo -Prompt '是否清空现有标题库并重新录入？选择 N 会保留现有内容并追加' -Default $true)) {
            $titles = $existingTitles
        }
        Write-Host '逐条输入新话题标题，直接输入空行结束。' -ForegroundColor Gray
        while ($true) {
            $title = (Read-Host ("标题第 {0} 条（空行结束）" -f ($titles.Count + 1))).Trim()
            if (-not $title) {
                if ($titles.Count -gt 0) {
                    break
                }
                Write-Host '至少需要输入一个标题。' -ForegroundColor Yellow
                continue
            }
            $titles += $title
        }
        Save-TopicTitleLibraryEntries -Entries $titles
    }
    if ($NeedComments -or $NeedTitles) {
        Write-Host ("内容库已保存：{0} 条正文/评论，{1} 个标题。" -f @($comments).Count, @($titles).Count) -ForegroundColor Green
    }
}

function Read-GuidedGroupUrlList {
    Write-Host ''
    Write-Host '================ 第 2 步：输入全部群组 ================' -ForegroundColor Cyan
    Write-Host '逐个输入要配置的群组首页网址。全部输入完成后，直接输入空行结束。' -ForegroundColor Gray
    $descriptors = @()
    $seen = @{}
    while ($true) {
        $prompt = if ($descriptors.Count -eq 0) {
            '第 1 个群组首页网址'
        }
        else {
            ("第 {0} 个群组首页网址（直接回车结束）" -f ($descriptors.Count + 1))
        }
        $url = (Read-Host $prompt).Trim()
        if (-not $url) {
            if ($descriptors.Count -gt 0) {
                break
            }
            Write-Host '至少需要输入一个群组网址。' -ForegroundColor Yellow
            continue
        }
        if ($url -notmatch '^(?<origin>https?://[^/]+)/group/(?<groupId>\d+)') {
            Write-Host '网址中需要包含 /group/数字，请重新输入。' -ForegroundColor Yellow
            continue
        }
        $origin = $Matches.origin
        $groupId = $Matches.groupId
        $key = "$origin|$groupId"
        if ($seen.ContainsKey($key)) {
            Write-Host '这个群组已经输入过，已忽略重复网址。' -ForegroundColor Yellow
            continue
        }
        $seen[$key] = $true
        $descriptors += [pscustomobject]@{
            Origin  = $origin
            GroupId = $groupId
            StartUrl = "$origin/group/$groupId/topics"
        }
        Write-Host ("已记录群组：群组 {0}" -f $groupId) -ForegroundColor Green
    }
    return $descriptors
}

function Get-GuidedGroupScanResults {
    param([Parameter(Mandatory = $true)][object[]]$Descriptors)
    Write-Host ''
    Write-Host '正在集中读取全部群组的课程和话题...' -ForegroundColor Cyan
    $results = @()
    foreach ($descriptor in $Descriptors) {
        $discovery = $null
        $scanError = ''
        try {
            $discovery = Get-WebGroupGroupDiscovery -GroupUrl ([string]$descriptor.StartUrl)
        }
        catch {
            $scanError = $_.Exception.Message
        }
        $courses = if ($null -ne $discovery) { @($discovery.Courses) } else { @() }
        $topics = if ($null -ne $discovery) { @($discovery.Topics) } else { @() }
        $results += [pscustomobject]@{
            Descriptor = $descriptor
            Courses    = $courses
            Topics     = $topics
            ScanError  = $scanError
        }
        if ($scanError) {
            Write-Host ("群组 {0} 读取失败：{1}" -f $descriptor.GroupId, $scanError) -ForegroundColor Yellow
        }
        else {
            Write-Host ("群组 {0}：{1} 门课程，{2} 个话题" -f $descriptor.GroupId, $courses.Count, $topics.Count) -ForegroundColor Green
        }
    }
    return $results
}

function Read-GuidedGlobalTaskSettings {
    param([Parameter(Mandatory = $true)][object[]]$ScanResults)
    Write-Host ''
    Write-Host '================ 第 3 步：统一任务设置 ================' -ForegroundColor Cyan
    Write-Host '下面只询问一次，设置会统一应用到刚才输入的所有群组。' -ForegroundColor Gray

    $courseCountDefault = 0
    if ($ScanResults.Count -gt 0) {
        $courseCountDefault = [int](($ScanResults |
            ForEach-Object { @($_.Courses).Count } |
            Measure-Object -Maximum).Maximum)
    }
    $topicCountDefault = 0
    if ($ScanResults.Count -gt 0) {
        $topicCountDefault = [int](($ScanResults |
            ForEach-Object { @($_.Topics).Count } |
            Measure-Object -Maximum).Maximum)
    }

    return [pscustomobject]@{
        MaxCoursesPerGroup = Read-IntegerValue `
            -Prompt '每个群组最多执行几门扫描到的课程（实际不足时按实际数量执行）' `
            -Default $courseCountDefault `
            -Minimum 0 `
            -Maximum 200
        CourseDwellSeconds = Read-IntegerValue `
            -Prompt '所有课程统一停留多少秒' `
            -Default 10 `
            -Minimum 0 `
            -Maximum 36000
        MaxTopicsPerGroup = Read-IntegerValue `
            -Prompt '每个群组最多处理几个扫描到的话题（实际不足时按实际数量执行）' `
            -Default $topicCountDefault `
            -Minimum 0 `
            -Maximum 500
        LikeAllTopics = Read-YesNo `
            -Prompt '所有被处理的话题是否统一点赞？' `
            -Default $true
        CommentAllTopics = Read-YesNo `
            -Prompt '所有被处理的话题是否统一从正文库随机评论？' `
            -Default $true
        PreviewDocuments = Read-YesNo `
            -Prompt '每个群组是否执行一次学习资料预览？' `
            -Default $false
        DownloadDocuments = Read-YesNo `
            -Prompt '每个群组是否执行一次学习资料下载？' `
            -Default $false
        ViewExams = Read-YesNo `
            -Prompt '每个群组是否查看一次在线考试列表？' `
            -Default $false
        ViewHomeworks = Read-YesNo `
            -Prompt '每个群组是否进入一次作业查看页面？' `
            -Default $false
        ViewNotices = Read-YesNo `
            -Prompt '每个群组是否查看一次课群公告？' `
            -Default $false
        ViewSurveys = Read-YesNo `
            -Prompt '每个群组是否进入一次课群投票查看页面？' `
            -Default $false
        CreateTopicsPerGroup = Read-IntegerValue `
            -Prompt '每个群组统一发布几条新话题（0 表示不发布）' `
            -Default 0 `
            -Minimum 0 `
            -Maximum 20
    }
}

function Build-GuidedGroupTasks {
    param(
        [Parameter(Mandatory = $true)][object[]]$ScanResults,
        [Parameter(Mandatory = $true)]$Settings
    )
    $groups = @()
    foreach ($result in $ScanResults) {
        $workflow = @()
        $courses = @($result.Courses)
        $courseCount = [Math]::Min($courses.Count, [int]$Settings.MaxCoursesPerGroup)
        for ($i = 0; $i -lt $courseCount; $i++) {
            $course = $courses[$i]
            $workflow += [pscustomobject]@{
                Type         = 'Course'
                Title        = [string]$course.Title
                Url          = [string]$course.Url
                DwellSeconds = [int]$Settings.CourseDwellSeconds
            }
        }

        $topics = @($result.Topics)
        $topicCount = [Math]::Min($topics.Count, [int]$Settings.MaxTopicsPerGroup)
        for ($i = 0; $i -lt $topicCount; $i++) {
            $topic = $topics[$i]
            $workflow += [pscustomobject]@{
                Type               = 'Topic'
                Title              = [string]$topic.Title
                Url                = [string]$topic.Url
                Like               = [bool]$Settings.LikeAllTopics
                Comment            = ''
                UseCommentLibrary  = [bool]$Settings.CommentAllTopics
            }
        }

        for ($i = 1; $i -le [int]$Settings.CreateTopicsPerGroup; $i++) {
            $workflow += [pscustomobject]@{
                Type               = 'CreateTopic'
                Title              = ''
                Content            = ''
                UseTitleLibrary    = $true
                UseContentLibrary  = $true
            }
        }
        if ([bool]$Settings.PreviewDocuments) {
            $workflow += [pscustomobject]@{ Type = 'DocumentPreview' }
        }
        if ([bool]$Settings.DownloadDocuments) {
            $workflow += [pscustomobject]@{ Type = 'DocumentDownload' }
        }
        if ([bool]$Settings.ViewExams) {
            $workflow += [pscustomobject]@{ Type = 'ViewExam' }
        }
        if ([bool]$Settings.ViewHomeworks) {
            $workflow += [pscustomobject]@{ Type = 'ViewHomework' }
        }
        if ([bool]$Settings.ViewNotices) {
            $workflow += [pscustomobject]@{ Type = 'ViewNotice' }
        }
        if ([bool]$Settings.ViewSurveys) {
            $workflow += [pscustomobject]@{ Type = 'ViewSurvey' }
        }

        if ($workflow.Count -eq 0) {
            Write-Host ("群组 {0} 没有可执行任务，已跳过。" -f $result.Descriptor.GroupId) -ForegroundColor Yellow
            continue
        }
        $groups += [pscustomobject]@{
            Name     = "群组 $($result.Descriptor.GroupId)"
            GroupId  = [string]$result.Descriptor.GroupId
            StartUrl = [string]$result.Descriptor.StartUrl
            Workflow = @($workflow)
        }
        Write-Host ("群组 {0} 已生成 {1} 个步骤。" -f $result.Descriptor.GroupId, $workflow.Count) -ForegroundColor Green
    }
    return $groups
}

function Test-GuidedPageProfileReady {
    $browser = Get-ConfigValue $script:Config 'Browser' @{}
    $captcha = Get-ConfigValue $script:Config 'Captcha' @{}
    $posting = Get-ConfigValue $script:Config 'Posting' @{}
    $creation = Get-ConfigValue $script:Config 'TopicCreation' @{}
    $criticalValues = @(
        [string](Get-ConfigValue $browser 'AddressBarAutomationId' ''),
        [string](Get-ConfigValue $browser 'TargetUrlPattern' ''),
        [string](Get-ConfigValue $browser 'GroupUrlTemplate' ''),
        [string](Get-ConfigValue $captcha 'CaptchaImageAutomationId' ''),
        [string](Get-ConfigValue $captcha 'CaptchaInputAutomationId' ''),
        [string](Get-ConfigValue $captcha 'SubmitButtonAutomationId' ''),
        [string](Get-ConfigValue $posting 'FormTitle' ''),
        [string](Get-ConfigValue $creation 'BodyAutomationId' ''),
        [string](Get-ConfigValue $creation 'CaptchaImageAutomationId' ''),
        [string](Get-ConfigValue $creation 'SubmitButtonAutomationId' '')
    )
    $placeholders = @(
        'address_bar',
        'captcha_image',
        'captcha_input',
        'submit_button',
        'form_error',
        'topic_body_frame',
        'topic_captcha_image',
        'topic_submit_button',
        '1'
    )
    foreach ($value in $criticalValues) {
        if (-not $value -or $placeholders -contains $value) {
            return $false
        }
    }
    $urlTemplate = [string](Get-ConfigValue $browser 'GroupUrlTemplate' '')
    if ($urlTemplate -notmatch '/group/\{0\}/') {
        return $false
    }
    if ([string](Get-ConfigValue $captcha 'Mode' 'Manual') -eq 'External') {
        $recognizerUrl = [string](Get-ConfigValue $captcha 'RecognizerChatUrl' '')
        if (-not $recognizerUrl -or $recognizerUrl -match 'example\.invalid') {
            return $false
        }
    }
    return $true
}

function Invoke-SetupWizard {
    Write-Host ''
    Write-Host '================ 一键配置向导 ================' -ForegroundColor Cyan
    Write-Host '这里只询问群组、课程、话题和内容，不再询问网页控件标识。' -ForegroundColor Gray
    if (-not (Test-GuidedPageProfileReady)) {
        Write-Host ''
        Write-Host '当前还没有安装可用的“网页适配配置”，因此一键向导暂时不能生成可运行任务。' -ForegroundColor Yellow
        Write-Host '普通情况下不需要你填写控件标识，请先向项目提供者获取适配配置。' -ForegroundColor Yellow
        Write-Host '高级用户可在主菜单选择 [4] 高级编辑模式，再选择 [10] 网页控件与识图适配。' -ForegroundColor Yellow
        return
    }
    $existingGroups = @(Get-EditableGroups)
    if ($existingGroups.Count -gt 0) {
        $confirmed = Read-YesNo `
            -Prompt ("当前有 {0} 个已配置群组。向导保存时会用新配置替换它们，是否继续？" -f $existingGroups.Count) `
            -Default $false
        if (-not $confirmed) {
            Write-Host '已取消配置向导。' -ForegroundColor Yellow
            return
        }
    }

    $groups = @()
    try {
        $descriptors = @(Read-GuidedGroupUrlList)
        $scanResults = @(Get-GuidedGroupScanResults -Descriptors $descriptors)
        $settings = Read-GuidedGlobalTaskSettings -ScanResults $scanResults
        $needComments = [bool]$settings.CommentAllTopics -or
            ([int]$settings.CreateTopicsPerGroup -gt 0)
        $needTitles = [int]$settings.CreateTopicsPerGroup -gt 0
        if ($needComments -or $needTitles) {
            Invoke-GuidedLibraries `
                -NeedComments:$needComments `
                -NeedTitles:$needTitles
        }
        $groups = @(Build-GuidedGroupTasks `
            -ScanResults $scanResults `
            -Settings $settings)
        if ($groups.Count -eq 0) {
            Write-Host '所有群组都没有生成可执行任务，配置未保存。请检查网址或重新运行向导。' -ForegroundColor Yellow
            return
        }

        $browser = Get-ConfigValue $script:Config 'Browser' @{}
        Set-ConfigPropertyValue $browser 'TargetGroupId' ([string]$groups[0].GroupId)
        Set-ConfigPropertyValue $browser 'StartupUrl' ([string]$groups[0].StartUrl)
        Set-ConfigPropertyValue $script:Config 'Browser' $browser
        Set-EditableGroups -Groups $groups
        Save-JsonFile -Path $ConfigPath -Value $script:Config
        Initialize-Config
        Write-Host ''
        Write-Host '配置已保存并重新加载。' -ForegroundColor Green
        Show-FormalRunSummary

        if (Read-YesNo -Prompt '现在立即开始正式运行吗？' -Default $true) {
            Run-Workflow
            if ($script:UnresolvedDeferredSteps -gt 0) {
                Write-RunLog -Level WARN -Action workflow -Message "工作流主流程已结束，仍有 $($script:UnresolvedDeferredSteps) 个步骤待复核；程序未因单步失败而中断。"
            }
            else {
                Write-RunLog -Level SUCCESS -Action workflow -Message '工作流全部完成。'
            }
        }
        else {
            Write-Host '配置已保存，可稍后在主菜单选择正式运行。' -ForegroundColor Yellow
        }
    }
    catch {
        if ($_.Exception.Message -eq '__USER_ABORT__') {
            throw
        }
        Write-Host ("配置向导未完成：{0}" -f $_.Exception.Message) -ForegroundColor Red
    }
}

function Invoke-InteractiveMenu {
    Show-Banner
    while ($true) {
        Write-Host '[1] 环境自检（检查目标窗口与识图窗口）'
        Write-Host '[2] 一键配置向导（统一填写，保存后可直接运行）'
        Write-Host '[3] 正式运行工作流（直接回车）'
        Write-Host '[4] 高级编辑模式'
        Write-Host '[0] 退出'
        Write-Host '程序运行时：按一次 Esc 暂停；暂停后间隔超过 1 秒再按 Esc 继续；1 秒内连续按两次 Esc 结束。' -ForegroundColor DarkYellow
        $choice = (Read-Host '请选择（直接回车=正式运行）').Trim()
        if (-not $choice) {
            $choice = '3'
        }
        try {
            switch ($choice) {
                '1' { Invoke-SelfCheck }
                '2' { Invoke-SetupWizard }
                '3' {
                    Show-FormalRunSummary
                    $confirm = (Read-Host '按 Enter 开始正式运行，输入其他内容取消').Trim()
                    if (-not $confirm -or $confirm -ceq 'RUN') {
                        Run-Workflow
                        if ($script:UnresolvedDeferredSteps -gt 0) {
                            Write-RunLog -Level WARN -Action workflow -Message "工作流主流程已结束，仍有 $($script:UnresolvedDeferredSteps) 个步骤待复核；程序未因单步失败而中断。"
                        }
                        else {
                            Write-RunLog -Level SUCCESS -Action workflow -Message '工作流全部完成。'
                        }
                    }
                    else {
                        Write-Host '已取消。' -ForegroundColor Yellow
                    }
                }
                '4' { Invoke-ConfigEditor }
                '0' { return }
                default { Write-Host '请输入 0-4。' -ForegroundColor Yellow }
            }
        }
        catch {
            if ($_.Exception.Message -eq '__USER_ABORT__') {
                $script:PausedByUser = $false
                $script:AbortRequested = $false
                $script:EscKeyHeld = $true
                $script:LastEscPressedAt = $null
                Write-Host ''
                Write-Host '已按双击 Esc 安全结束当前运行，未继续执行后续任务。' -ForegroundColor Yellow
                Write-Host ''
                continue
            }
            Write-RunLog -Level ERROR -Action workflow -Message $_.Exception.Message
            Write-Host ''
            Write-Host ("运行已停止：{0}" -f $_.Exception.Message) -ForegroundColor Red
            Write-Host ''
        }
    }
}

try {
    Initialize-Config
    Initialize-State
    switch ($Mode) {
        'SelfCheck' { Invoke-SelfCheck }
        'CaptchaTest' { Invoke-CaptchaTest }
        'CommentTest' { Invoke-CommentLibraryTest }
        'Run' {
            Run-Workflow
            if ($script:UnresolvedDeferredSteps -gt 0) {
                Write-RunLog -Level WARN -Action workflow -Message "工作流主流程已结束，仍有 $($script:UnresolvedDeferredSteps) 个步骤待复核；程序未因单步失败而中断。"
            }
            else {
                Write-RunLog -Level SUCCESS -Action workflow -Message '工作流全部完成。'
            }
        }
        default { Invoke-InteractiveMenu }
    }
}
catch {
    if ($_.Exception.Message -eq '__USER_ABORT__') {
        $script:PausedByUser = $false
        $script:AbortRequested = $false
        $script:LastEscPressedAt = $null
        Write-RunLog -Level WARN -Action control -Message '用户双击 Esc，程序已安全结束。'
        exit 0
    }
    Write-RunLog -Level ERROR -Action fatal -Message $_.Exception.Message
    Write-Host ''
    Write-Host ("程序终止：{0}" -f $_.Exception.Message) -ForegroundColor Red
    if ($Mode -eq 'Run' -and -not [Console]::IsInputRedirected) {
        Write-Host '发生未预期错误，窗口不会立即关闭。按 Enter 后再退出。' -ForegroundColor Yellow
        [void][Console]::ReadLine()
    }
    exit 1
}
