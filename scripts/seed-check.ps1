# seed-check.ps1 - verify seed invariants against MySQL (docker container by default).
# Usage: powershell -ExecutionPolicy Bypass -File scripts\seed-check.ps1
param(
    [string]$Container = "weiguang-mysql",
    [string]$Database = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $root "backend\.env"

function Read-EnvValue([string]$key, [string]$default) {
    if (-not (Test-Path $envFile)) { return $default }
    $line = Get-Content $envFile | Where-Object { $_ -match "^\s*$key\s*=" } | Select-Object -First 1
    if (-not $line) { return $default }
    $value = ($line -split "=", 2)[1].Trim()
    if ($value -eq "") { return $default }
    return $value
}

$db = if ($Database) { $Database } else { Read-EnvValue "MYSQL_DATABASE" "weiguang" }
$dbPassword = Read-EnvValue "MYSQL_PASSWORD" "weiguang123"

function Query([string]$sql) {
    $result = docker exec -e "MYSQL_PWD=$dbPassword" $Container mysql -uroot -N -B -D $db -e $sql
    if ($LASTEXITCODE -ne 0) {
        throw "mysql query failed: $sql"
    }
    return ($result | Out-String).Trim()
}

Write-Host "seed-check: db=$db container=$Container"

$checks = @(
    @{ name = "PENDING limit per user"; expect = "0";
       sql = "SELECT COUNT(*) FROM (SELECT requester_id FROM help_order WHERE status='PENDING' GROUP BY requester_id HAVING COUNT(*) > (SELECT CAST(config_value AS UNSIGNED) FROM sys_config WHERE config_key='order.pending_limit')) t" },
    @{ name = "light_state values"; expect = "0";
       sql = "SELECT COUNT(*) FROM user WHERE light_state NOT IN ('UNLIT','LIT','STEADY','RESTING')" },
    @{ name = "point_ledger unique_key"; expect = "0";
       sql = "SELECT COUNT(*) FROM (SELECT unique_key FROM point_ledger GROUP BY unique_key HAVING COUNT(*) > 1) t" },
    @{ name = "order round = release_count + 1"; expect = "0";
       sql = "SELECT COUNT(*) FROM help_order WHERE current_round <> release_count + 1" },
    @{ name = "post like_count matches detail"; expect = "0";
       sql = "SELECT COUNT(*) FROM community_post p WHERE p.like_count <> (SELECT COUNT(*) FROM community_like l WHERE l.post_id = p.id)" },
    @{ name = "post comment_count matches detail"; expect = "0";
       sql = "SELECT COUNT(*) FROM community_post p WHERE p.comment_count <> (SELECT COUNT(*) FROM community_comment c WHERE c.post_id = p.id AND c.status = 'PUBLISHED')" },
    @{ name = "orders without requester"; expect = "0";
       sql = "SELECT COUNT(*) FROM help_order o LEFT JOIN user u ON u.id = o.requester_id WHERE u.id IS NULL" },
    @{ name = "posts without author"; expect = "0";
       sql = "SELECT COUNT(*) FROM community_post p LEFT JOIN user u ON u.id = p.author_id WHERE p.author_id <> 0 AND u.id IS NULL" },
    @{ name = "comments without post"; expect = "0";
       sql = "SELECT COUNT(*) FROM community_comment c LEFT JOIN community_post p ON p.id = c.post_id WHERE p.id IS NULL" },
    @{ name = "likes without post"; expect = "0";
       sql = "SELECT COUNT(*) FROM community_like l LEFT JOIN community_post p ON p.id = l.post_id WHERE p.id IS NULL" },
    @{ name = "completed/pending_confirm have complete_requested_at"; expect = "0";
       sql = "SELECT COUNT(*) FROM help_order WHERE status IN ('COMPLETED','PENDING_CONFIRM') AND complete_requested_at IS NULL" },
    @{ name = "order time sequence"; expect = "0";
       sql = "SELECT COUNT(*) FROM help_order WHERE (accepted_at IS NOT NULL AND accepted_at < created_at) OR (started_at IS NOT NULL AND (accepted_at IS NULL OR started_at < accepted_at)) OR (complete_requested_at IS NOT NULL AND (started_at IS NULL OR complete_requested_at < started_at)) OR (completed_at IS NOT NULL AND (complete_requested_at IS NULL OR completed_at < complete_requested_at)) OR (start_deadline IS NOT NULL AND accepted_at IS NOT NULL AND start_deadline < accepted_at)" },
    @{ name = "timeline aligned with order"; expect = "0";
       sql = "SELECT COUNT(*) FROM order_timeline t JOIN help_order o ON o.id=t.order_id WHERE (t.event_type='PUBLISH' AND t.created_at<>o.created_at) OR (t.event_type='ACCEPT' AND o.accepted_at IS NOT NULL AND t.created_at<>o.accepted_at) OR (t.event_type='START' AND o.started_at IS NOT NULL AND t.created_at<>o.started_at) OR (t.event_type='COMPLETE_REQUEST' AND o.complete_requested_at IS NOT NULL AND t.created_at<>o.complete_requested_at) OR (t.event_type IN ('CONFIRM','COMPLETE') AND o.completed_at IS NOT NULL AND t.created_at<>o.completed_at)" },
    @{ name = "completed duration sane (exclude #8 risk sample)"; expect = "0";
       sql = "SELECT COUNT(*) FROM help_order WHERE status='COMPLETED' AND id<>8 AND TIMESTAMPDIFF(MINUTE, started_at, complete_requested_at) NOT BETWEEN 15 AND 150" },
    @{ name = "risk sample #8 below online floor"; expect = "1";
       sql = "SELECT COUNT(*) FROM help_order WHERE id=8 AND status='COMPLETED' AND TIMESTAMPDIFF(MINUTE, started_at, complete_requested_at) < 5" },
    @{ name = "chat messages inside closed session"; expect = "0";
       sql = "SELECT COUNT(*) FROM chat_message m JOIN chat_session s ON s.id=m.session_id WHERE s.closed_at IS NOT NULL AND m.created_at > s.closed_at" },
    @{ name = "fraud report sample"; expect = "1";
       sql = "SELECT COUNT(*) FROM report WHERE type='FRAUD_RISK'" },
    @{ name = "report target_type valid"; expect = "0";
       sql = "SELECT COUNT(*) FROM report WHERE target_type NOT IN ('ORDER','POST','COMMENT')" },
    @{ name = "demo account 13867429153"; expect = "1";
       sql = "SELECT COUNT(*) FROM user WHERE username = '13867429153'" },
    @{ name = "appeal reason column 500"; expect = "500";
       sql = "SELECT CHARACTER_MAXIMUM_LENGTH FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='appeal' AND COLUMN_NAME='reason'" },
    @{ name = "message composite unique index"; expect = "1";
       sql = "SELECT COUNT(DISTINCT INDEX_NAME) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='chat_message' AND INDEX_NAME='uk_message_session_client' AND NON_UNIQUE=0" },
    @{ name = "config ranges within column width"; expect = "0";
       sql = "SELECT COUNT(*) FROM sys_config WHERE (config_key='help.title_max_length' AND value_range<>'5-20') OR (config_key='content.desc_max_length' AND value_range<>'50-200') OR (config_key='content.chat_text_max_length' AND value_range<>'100-500') OR (config_key='ai.letter_max_length' AND value_range<>'50-500') OR (config_key='community.post_max_length' AND value_range<>'50-1000') OR (config_key='community.comment_max_length' AND value_range<>'20-200')" },
    @{ name = "cancel pending sample"; expect = "1";
       sql = "SELECT COUNT(*) FROM help_order WHERE id=19 AND cancel_pending_by='REQUESTER' AND cancel_pending_deadline > NOW()" },
    @{ name = "cancel pending timeline"; expect = "1";
       sql = "SELECT COUNT(*) FROM order_timeline WHERE order_id=19 AND event_type='CANCEL_REQUEST'" },
    @{ name = "NEW_MESSAGE jump target valid"; expect = "0";
       sql = "SELECT COUNT(*) FROM notification n WHERE n.type='NEW_MESSAGE' AND (n.jump_type<>'SESSION' OR n.jump_id IS NULL OR NOT EXISTS (SELECT 1 FROM chat_session s JOIN help_order o ON o.id=s.order_id WHERE s.order_id=n.jump_id AND s.round=o.current_round AND s.status='ACTIVE' AND (s.requester_id=n.user_id OR s.helper_id=n.user_id)))" },
    @{ name = "unread session has NEW_MESSAGE"; expect = "0";
       sql = "SELECT COUNT(*) FROM chat_session s WHERE s.status='ACTIVE' AND ((s.requester_unread>0 AND NOT EXISTS (SELECT 1 FROM notification n WHERE n.user_id=s.requester_id AND n.type='NEW_MESSAGE' AND n.jump_id=s.order_id AND n.is_read=0)) OR (s.helper_unread>0 AND NOT EXISTS (SELECT 1 FROM notification n WHERE n.user_id=s.helper_id AND n.type='NEW_MESSAGE' AND n.jump_id=s.order_id AND n.is_read=0)))" }
)

$failed = 0
foreach ($c in $checks) {
    try {
        $actual = Query $c.sql
    } catch {
        Write-Host ("FAIL  " + $c.name + " -> query error")
        $failed++
        continue
    }
    if ($actual -eq $c.expect) {
        Write-Host ("PASS  " + $c.name)
    } else {
        Write-Host ("FAIL  " + $c.name + " -> expected " + $c.expect + ", actual " + $actual)
        $failed++
    }
}

if ($failed -gt 0) {
    Write-Host ("seed-check failed: " + $failed + " check(s)")
    Write-Host "提示：若演示库已被手动操作，请先执行 scripts\demo-reset.ps1 复位后再跑自检"
    exit 1
}
Write-Host "seed-check: all checks passed"
