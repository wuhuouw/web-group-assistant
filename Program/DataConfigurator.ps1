#Requires -Version 5.1

[CmdletBinding()]
param(
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$programDirectory = Split-Path -Parent $PSCommandPath
$baseDirectory = Split-Path -Parent $programDirectory
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $baseDirectory 'Config\task.json'
}
$commentsPath = Join-Path $baseDirectory 'Config\comments.txt'
$titlesPath = Join-Path $baseDirectory 'Config\titles.txt'

function Read-JsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "文件不存在：$Path"
    }
    return Get-Content -Raw -Encoding UTF8 -LiteralPath $Path | ConvertFrom-Json
}

function Save-JsonFile {
    param([string]$Path, $Value)
    $temporaryPath = "$Path.tmp"
    $Value | ConvertTo-Json -Depth 30 | Set-Content -Encoding UTF8 -LiteralPath $temporaryPath
    Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
}

function Ensure-Property {
    param($Object, [string]$Name, $Default)
    if ($null -eq $Object.PSObject.Properties[$Name]) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Default
        return $Default
    }
    return $Object.$Name
}

function Read-IntegerSetting {
    param([string]$Label, [int]$Current, [int]$Minimum, [int]$Maximum)
    while ($true) {
        $raw = (Read-Host ("{0} [当前 {1}，范围 {2}-{3}，回车保留]" -f $Label, $Current, $Minimum, $Maximum)).Trim()
        if (-not $raw) {
            if ($Current -ge $Minimum -and $Current -le $Maximum) {
                return $Current
            }
            Write-Warning ("当前值 {0} 不在范围内，请输入新值。" -f $Current)
            continue
        }
        $value = 0
        if ([int]::TryParse($raw, [ref]$value) -and $value -ge $Minimum -and $value -le $Maximum) {
            return $value
        }
        Write-Warning ("请输入 {0}-{1} 的整数。" -f $Minimum, $Maximum)
    }
}

function Read-BooleanSetting {
    param([string]$Label, [bool]$Current)
    $display = if ($Current) { '开启' } else { '关闭' }
    while ($true) {
        $raw = (Read-Host ("{0} [当前 {1}，Y 开启，N 关闭，回车保留]" -f $Label, $display)).Trim()
        if (-not $raw) { return $Current }
        if ($raw -match '^(y|yes|是|开启|1)$') { return $true }
        if ($raw -match '^(n|no|否|关闭|0)$') { return $false }
        Write-Warning '请输入 Y 或 N。'
    }
}

function Read-TextSetting {
    param([string]$Label, [string]$Current, [bool]$AllowEmpty = $true)
    $display = if ($Current) { $Current } else { '空' }
    while ($true) {
        $raw = (Read-Host ("{0} [当前：{1}，回车保留{2}]" -f $Label, $display, $(if ($AllowEmpty) { '，输入 - 清空' } else { '' }))).Trim()
        if (-not $raw) { return $Current }
        if ($raw -eq '-' -and $AllowEmpty) { return '' }
        if (-not $raw -and -not $AllowEmpty) {
            Write-Warning '此项不能为空。'
            continue
        }
        return $raw
    }
}

function Read-LineFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    return @(
        Get-Content -Encoding UTF8 -LiteralPath $Path |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and -not $_.StartsWith('#') }
    )
}

function Save-LineFile {
    param([string]$Path, [string]$Header, [string[]]$Lines)
    $content = @($Header, '# 空行和以 # 开头的内容会被忽略。') + @($Lines)
    [System.IO.File]::WriteAllLines($Path, $content, [System.Text.UTF8Encoding]::new($false))
}

function Edit-LineData {
    param([string]$Label, [string]$Path, [int]$MinimumLength = 1)
    while ($true) {
        $lines = @(Read-LineFile -Path $Path)
        Write-Host ''
        Write-Host ("================ {0} ================" -f $Label) -ForegroundColor Cyan
        Write-Host ("当前数量：{0}" -f $lines.Count)
        Write-Host '[1] 查看全部'
        Write-Host '[2] 连续添加'
        Write-Host '[3] 删除指定项'
        Write-Host '[4] 清空全部'
        Write-Host '[0] 返回'
        $choice = (Read-Host '请选择').Trim()
        switch ($choice) {
            '1' {
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    Write-Host ("{0,3}. {1}" -f ($i + 1), $lines[$i])
                }
            }
            '2' {
                while ($true) {
                    $text = (Read-Host '输入一行内容；直接回车结束').Trim()
                    if (-not $text) { break }
                    if ($text.Length -lt $MinimumLength) {
                        Write-Warning ("内容至少需要 {0} 个字符。" -f $MinimumLength)
                        continue
                    }
                    $lines += $text
                    Write-Host '已添加。' -ForegroundColor Green
                }
                Save-LineFile -Path $Path -Header ("# {0}" -f $Label) -Lines $lines
            }
            '3' {
                if ($lines.Count -eq 0) { Write-Warning '当前没有内容。'; continue }
                $number = Read-IntegerSetting -Label '删除编号' -Current 1 -Minimum 1 -Maximum $lines.Count
                $remaining = @()
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    if ($i -ne ($number - 1)) { $remaining += $lines[$i] }
                }
                Save-LineFile -Path $Path -Header ("# {0}" -f $Label) -Lines $remaining
                Write-Host '已删除。' -ForegroundColor Green
            }
            '4' {
                if ((Read-Host '确认清空请输入 DELETE').Trim() -eq 'DELETE') {
                    Save-LineFile -Path $Path -Header ("# {0}" -f $Label) -Lines @()
                    Write-Host '已清空。' -ForegroundColor Green
                }
            }
            '0' { return }
            default { Write-Warning '请输入 0-4。' }
        }
    }
}

function Select-Group {
    param($Config)
    $groups = @($Config.Groups)
    Write-Host ''
    for ($i = 0; $i -lt $groups.Count; $i++) {
        Write-Host ("[{0}] {1}，{2} 个步骤" -f ($i + 1), $groups[$i].Name, @($groups[$i].Workflow).Count)
    }
    Write-Host '[0] 返回'
    $number = Read-IntegerSetting -Label '选择群组' -Current 1 -Minimum 0 -Maximum $groups.Count
    if ($number -eq 0) { return $null }
    return $groups[$number - 1]
}

function Edit-GroupData {
    param($Config, $Group)
    while ($true) {
        $workflow = @($Group.Workflow)
        $courses = @($workflow | Where-Object { $_.Type -eq 'Course' })
        $topics = @($workflow | Where-Object { $_.Type -eq 'Topic' })
        $creates = @($workflow | Where-Object { $_.Type -eq 'CreateTopic' })
        $views = @($workflow | Where-Object { [string]$_.Type -match '^(Document|View)' })
        Write-Host ''
        Write-Host ("================ 群组 {0} ================" -f $Group.GroupId) -ForegroundColor Cyan
        Write-Host ("课程：{0} 门；话题：{1} 个；新话题：{2} 条；查看任务：{3} 个" -f $courses.Count, $topics.Count, $creates.Count, $views.Count)
        Write-Host '[1] 统一课程停留秒数'
        Write-Host '[2] 统一点赞和评论'
        Write-Host '[3] 修改新话题数量'
        Write-Host '[4] 启用或关闭六类查看任务'
        Write-Host '[5] 修改群组首页网址'
        Write-Host '[0] 返回'
        switch ((Read-Host '请选择').Trim()) {
            '1' {
                $current = if ($courses.Count -gt 0) { [int]$courses[0].DwellSeconds } else { 10 }
                $value = Read-IntegerSetting -Label '所有课程停留秒数' -Current $current -Minimum 0 -Maximum 36000
                foreach ($step in $courses) { $step.DwellSeconds = $value }
                Write-Host '已修改。' -ForegroundColor Green
            }
            '2' {
                $like = Read-BooleanSetting -Label '所有话题统一执行点赞' -Current $(if ($topics.Count) { [bool]$topics[0].Like } else { $true })
                $comment = Read-BooleanSetting -Label '所有话题统一执行评论' -Current $(if ($topics.Count) { [bool]$topics[0].UseCommentLibrary } else { $true })
                foreach ($step in $topics) {
                    $step.Like = $like
                    $step.Comment = ''
                    $step | Add-Member -NotePropertyName UseCommentLibrary -NotePropertyValue $comment -Force
                }
                Write-Host '已修改。' -ForegroundColor Green
            }
            '3' {
                $value = Read-IntegerSetting -Label '每个群组的新话题数量' -Current $creates.Count -Minimum 0 -Maximum 50
                $remaining = @($workflow | Where-Object { $_.Type -ne 'CreateTopic' })
                for ($i = 1; $i -le $value; $i++) {
                    $remaining += [pscustomobject]@{ Type = 'CreateTopic'; Title = ''; Content = ''; UseTitleLibrary = $true; UseContentLibrary = $true }
                }
                $Group.Workflow = $remaining
                Write-Host '已修改。' -ForegroundColor Green
            }
            '4' {
                $definitions = @(
                    @('DocumentPreview', '预览学习资料'),
                    @('DocumentDownload', '下载学习资料'),
                    @('ViewExam', '查看在线考试'),
                    @('ViewHomework', '查看作业'),
                    @('ViewNotice', '查看群组公告'),
                    @('ViewSurvey', '查看群组投票')
                )
                $remaining = @($workflow | Where-Object { [string]$_.Type -notmatch '^(Document|View)' })
                foreach ($definition in $definitions) {
                    $enabled = Read-BooleanSetting -Label ("执行 [{0}]" -f $definition[1]) -Current (@($workflow | Where-Object { $_.Type -eq $definition[0] }).Count -gt 0)
                    if ($enabled) { $remaining += [pscustomobject]@{ Type = $definition[0] } }
                }
                $Group.Workflow = $remaining
                Write-Host '已修改。' -ForegroundColor Green
            }
            '5' {
                $Group.StartUrl = Read-TextSetting -Label '群组首页网址' -Current ([string]$Group.StartUrl) -AllowEmpty $false
            }
            '0' { return }
            default { Write-Warning '请输入 0-5。' }
        }
    }
}

function Show-Summary {
    param($Config)
    $groups = @($Config.Groups)
    $taskCount = 0
    foreach ($group in $groups) { $taskCount += @($group.Workflow).Count }
    Write-Host ''
    Write-Host '================ 网页群组数据配置 ================' -ForegroundColor Cyan
    Write-Host ("群组数量        : {0}" -f $groups.Count)
    Write-Host ("配置任务总数    : {0}" -f $taskCount)
    Write-Host ("评论/正文数量   : {0}" -f @(Read-LineFile $commentsPath).Count)
    Write-Host ("标题数量        : {0}" -f @(Read-LineFile $titlesPath).Count)
    Write-Host ("评论成功间隔    : {0}-{1} 秒" -f $Config.Resilience.CommentIntervalMinSeconds, $Config.Resilience.CommentIntervalMaxSeconds)
    Write-Host ("评论失败间隔    : {0}-{1} 秒" -f $Config.Resilience.FailedRetryMinSeconds, $Config.Resilience.FailedRetryMaxSeconds)
    Write-Host ("识图方式        : {0}" -f $Config.Captcha.Mode)
    Write-Host ("识图窗口关键词  : {0}" -f $Config.Captcha.RecognizerWindowTitleContains)
    Write-Host ("跳过已完成记录  : {0}" -f $(if ($Config.Safety.SkipCompleted) { '开启' } else { '关闭' }))
    Write-Host ("每日限制        : {0}" -f $(if ($Config.Safety.DailyActivityLimit) { '开启' } else { '关闭' }))
    Write-Host '===================================================' -ForegroundColor Cyan
}

if (-not (Test-Path -LiteralPath $ConfigPath) -and
    (Test-Path -LiteralPath (Join-Path $baseDirectory 'Config\task.example.json'))) {
    Copy-Item -LiteralPath (Join-Path $baseDirectory 'Config\task.example.json') -Destination $ConfigPath
}
$config = Read-JsonFile -Path $ConfigPath
[void](Ensure-Property $config 'Safety' ([pscustomobject]@{}))
[void](Ensure-Property $config 'Resilience' ([pscustomobject]@{}))
[void](Ensure-Property $config 'Captcha' ([pscustomobject]@{}))
[void](Ensure-Property $config.Safety 'DailyActivityLimit' $false)

while ($true) {
    Show-Summary -Config $config
    Write-Host '[1] 内容库：评论与新话题正文'
    Write-Host '[2] 标题库'
    Write-Host '[3] 群组任务数据'
    Write-Host '[4] 时间与重试'
    Write-Host '[5] 识图窗口与网址'
    Write-Host '[6] 运行规则'
    Write-Host '[7] 网页控件适配（高级）'
    Write-Host '[0] 保存并退出'
    $choice = (Read-Host '请选择配置类别').Trim()
    try {
        switch ($choice) {
            '1' { Edit-LineData -Label '评论与新话题正文' -Path $commentsPath -MinimumLength ([int]$config.Posting.MinimumCommentLength) }
            '2' { Edit-LineData -Label '新话题标题' -Path $titlesPath -MinimumLength 1 }
            '3' { $group = Select-Group -Config $config; if ($group) { Edit-GroupData -Config $config -Group $group } }
            '4' {
                $r = $config.Resilience
                $r.CommentIntervalMinSeconds = Read-IntegerSetting '评论成功最短间隔秒数' ([int]$r.CommentIntervalMinSeconds) 30 3600
                $r.CommentIntervalMaxSeconds = Read-IntegerSetting '评论成功最长间隔秒数' ([int]$r.CommentIntervalMaxSeconds) ([int]$r.CommentIntervalMinSeconds) 3600
                $r.FailedRetryMinSeconds = Read-IntegerSetting '评论失败最短重试秒数' ([int]$r.FailedRetryMinSeconds) 10 3600
                $r.FailedRetryMaxSeconds = Read-IntegerSetting '评论失败最长重试秒数' ([int]$r.FailedRetryMaxSeconds) ([int]$r.FailedRetryMinSeconds) 3600
                $r.MaxCommentAttempts = Read-IntegerSetting '单条评论最多尝试次数' ([int]$r.MaxCommentAttempts) 1 50
                $r.DeferredPasses = Read-IntegerSetting '延后复核轮数' ([int]$r.DeferredPasses) 0 20
                $config.Posting.OutcomeTimeoutSeconds = Read-IntegerSetting '提交后确认结果秒数' ([int]$config.Posting.OutcomeTimeoutSeconds) 5 300
            }
            '5' {
                $c = $config.Captcha
                $c.Mode = Read-TextSetting '识图模式 External 或 Manual' ([string]$c.Mode) $false
                $c.RecognizerWindowTitleContains = Read-TextSetting '识图窗口标题关键词，可用 | 分隔多个' ([string]$c.RecognizerWindowTitleContains) $true
                $c.RecognizerChatUrl = Read-TextSetting '识图网页地址' ([string]$c.RecognizerChatUrl) $true
                $c.TimeoutSeconds = Read-IntegerSetting '等待识图结果秒数' ([int]$c.TimeoutSeconds) 5 600
                $c.RecognizerPrompt = Read-TextSetting '图片后的提示文字' ([string](Ensure-Property $c 'RecognizerPrompt' '')) $true
                $c.AutoOpenRecognizer = Read-BooleanSetting '找不到窗口时自动打开' ([bool]$c.AutoOpenRecognizer)
            }
            '6' {
                $s = $config.Safety
                $s.SkipCompleted = Read-BooleanSetting '跳过历史已完成记录' ([bool]$s.SkipCompleted)
                $s.DailyActivityLimit = Read-BooleanSetting '启用每日一次限制' ([bool]$s.DailyActivityLimit)
                $s.StopOnUncertainComment = Read-BooleanSetting '评论结果不确定时停止' ([bool]$s.StopOnUncertainComment)
                $config.Resilience.ResumeIncompleteRun = Read-BooleanSetting '启动时续跑上次未完成进度' ([bool]$config.Resilience.ResumeIncompleteRun)
                $config.TopicCreation.RepeatEveryRun = Read-BooleanSetting '每轮重复发布新话题' ([bool]$config.TopicCreation.RepeatEveryRun)
                $config.TopicCreation.RetryUncertain = Read-BooleanSetting '发话题结果不确定时允许重试' ([bool]$config.TopicCreation.RetryUncertain)
            }
            '7' {
                $b = $config.Browser
                $b.AddressBarAutomationId = Read-TextSetting '浏览器地址栏控件标识' ([string]$b.AddressBarAutomationId) $false
                $b.TargetUrlPattern = Read-TextSetting '目标网址匹配规则' ([string]$b.TargetUrlPattern) $false
                $b.GroupUrlTemplate = Read-TextSetting '群组网址模板，{0} 代表 ID' ([string]$b.GroupUrlTemplate) $false
                $config.Posting.FormTitle = Read-TextSetting '回复区域标题文字' ([string]$config.Posting.FormTitle) $false
                $config.Posting.FormEditorOffsetX = Read-IntegerSetting '编辑区横向偏移像素' ([int]$config.Posting.FormEditorOffsetX) 0 5000
                $config.Posting.FormEditorOffsetY = Read-IntegerSetting '编辑区纵向偏移像素' ([int]$config.Posting.FormEditorOffsetY) 0 5000
                Write-Host '其他控件标识可在主程序高级编辑模式中调整。' -ForegroundColor DarkYellow
            }
            '0' {
                Save-JsonFile -Path $ConfigPath -Value $config
                Write-Host '配置已保存。' -ForegroundColor Green
                return
            }
            default { Write-Warning '请输入 0-7。' }
        }
        Save-JsonFile -Path $ConfigPath -Value $config
        Write-Host '本项配置已保存。' -ForegroundColor Green
    }
    catch {
        Write-Warning ("配置失败：{0}" -f $_.Exception.Message)
    }
}
