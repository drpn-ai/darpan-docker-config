-- Run on UAT's database right after it is restored from a prod snapshot (DAR-OPS-027), before the app starts.
-- UAT keeps prod's data and client credentials, but must never reach a client or Darpan's real alerts room:
-- no chat posts (Google Chat / Slack webhooks, Slack bot), no email (no SMTP host), no alerts-room posts.
-- Idempotent. The scheduler is off separately (SchedulerEnabled=false -> scheduled_job_check_time=0).

UPDATE TENANT_CHAT_SPACE SET WEBHOOK_URL = NULL;
-- GOOGLE_CHAT_WEBHOOK_URL was dropped on prod 2026-12-11 (DAR-BE-479). A clone from an older snapshot still has it,
-- holding prod's real webhooks: blank it when the column exists, and count what is left either way.
SET @scrub_old_chat = (SELECT IF(COUNT(*) > 0, 'UPDATE TENANT_CHAT_SPACE SET GOOGLE_CHAT_WEBHOOK_URL = NULL', 'DO 0') FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'TENANT_CHAT_SPACE' AND COLUMN_NAME = 'GOOGLE_CHAT_WEBHOOK_URL');
PREPARE scrub_old_chat FROM @scrub_old_chat; EXECUTE scrub_old_chat; DEALLOCATE PREPARE scrub_old_chat;
SET @count_old_chat = (SELECT IF(COUNT(*) > 0, 'SELECT ''old chat webhook column'' AS what, COUNT(*) AS n FROM TENANT_CHAT_SPACE WHERE GOOGLE_CHAT_WEBHOOK_URL IS NOT NULL', 'SELECT ''old chat webhook column'' AS what, 0 AS n') FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'TENANT_CHAT_SPACE' AND COLUMN_NAME = 'GOOGLE_CHAT_WEBHOOK_URL');
PREPARE count_old_chat FROM @count_old_chat; EXECUTE count_old_chat; DEALLOCATE PREPARE count_old_chat;
UPDATE TENANT_NOTIFICATION_SETTING SET GOOGLE_CHAT_WEBHOOK_URL = NULL;
UPDATE SLACK_WORKSPACE_INSTALL SET BOT_ACCESS_TOKEN = NULL, IS_ACTIVE = 'N';
DELETE FROM DARPAN_SETTING WHERE SETTING_KEY IN ('errors.chat.webhookUrl', 'feedback.chat.webhookUrl');
-- No SMTP host (no send), no inbound mailbox poll, and prod's mailbox app password does not live in UAT.
UPDATE EMAIL_SERVER SET SMTP_HOST = NULL, STORE_HOST = NULL, MAIL_PASSWORD = NULL;

-- Read-back: every count must be 0.
SELECT 'chat webhooks' AS what, COUNT(*) AS n FROM TENANT_CHAT_SPACE WHERE WEBHOOK_URL IS NOT NULL
UNION ALL SELECT 'legacy webhooks', COUNT(*) FROM TENANT_NOTIFICATION_SETTING WHERE GOOGLE_CHAT_WEBHOOK_URL IS NOT NULL
UNION ALL SELECT 'slack bot tokens', COUNT(*) FROM SLACK_WORKSPACE_INSTALL WHERE BOT_ACCESS_TOKEN IS NOT NULL
UNION ALL SELECT 'active slack installs', COUNT(*) FROM SLACK_WORKSPACE_INSTALL WHERE IS_ACTIVE = 'Y'
UNION ALL SELECT 'alerts or feedback room settings', COUNT(*) FROM DARPAN_SETTING WHERE SETTING_KEY IN ('errors.chat.webhookUrl', 'feedback.chat.webhookUrl')
UNION ALL SELECT 'smtp hosts', COUNT(*) FROM EMAIL_SERVER WHERE SMTP_HOST IS NOT NULL AND SMTP_HOST <> ''
UNION ALL SELECT 'mailbox passwords', COUNT(*) FROM EMAIL_SERVER WHERE MAIL_PASSWORD IS NOT NULL OR STORE_HOST IS NOT NULL;
