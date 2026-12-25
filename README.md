# tg-ipa-notify

监控公开 Telegram 频道的新 .ipa 帖子，用自己的机器人通知到私人频道。
不登录任何 Telegram 用户账号：源频道读公开预览页 t.me/s/<频道名>，
通知走 Bot API。跑在自己 GitHub 仓库的 Actions 里，每 2 小时一次。

## 一次性设置

1. Telegram 里找 @BotFather，发 /newbot，按提示建机器人，拿到 token。
2. 建一个私人频道，把机器人加为管理员（只需「发布消息」权限）。
3. 拿频道 ID：把频道里任意一条消息转发给 @userinfobot，
   它回复的 id（-100 开头）就是 CHANNEL_ID。
   （频道里先随便发一条消息才有可转发的。）
4. GitHub 建私有仓库，把本目录文件全部上传。
5. 仓库 Settings → Secrets and variables → Actions，加两个 secret：
   - BOT_TOKEN：BotFather 给的 token
   - CHANNEL_ID：上一步的频道 ID
6. 仓库 Actions 页，手动 Run workflow 跑一次。
   私人频道收到「✅ IPA 监控已开始」就是通了。
   之后每 2 小时自动查，有新 .ipa 才发通知。

## 日常维护

- 加频道：改 config.json 的 channels，填公开频道用户名（不要 @）。
  私密频道没有公开预览页，抓不了。
- 改频率：改 .github/workflows/monitor.yml 里的 cron；页面文案在 monitor.py 的 write_page() 中同步修改。
- 停用：仓库 Actions 页禁用 workflow，或删仓库。
- 机器人令牌泄露：BotFather 里 /revoke 换新 token，更新 secret。
- state.json 是已见帖子记录，任务自动提交，不要手改；
  删掉它下次运行会当首次运行（只发开始通知，不补发旧帖）。

## 搬家

monitor.py 只用 Python 标准库。任何能跑定时任务的地方都能跑：
装 Python 3.10+，设环境变量 BOT_TOKEN、CHANNEL_ID，
每小时执行一次 python monitor.py 即可。

## 说明

- 只通知，不下载、不转发文件。通知里有原帖链接，点过去下载。
- 同名应用再次出现标「更新」，第一次出现标「新应用」，
  按文件名粗略判断，不读包内信息。
- Actions 免费额度：Linux 按 1 倍计费，每次运行约 1 分钟，
  每 2 小时一次约每月 360 分钟。公开仓库通常不计私有仓库的免费分钟额度，
  但仍可能受到 Actions 频率和 API 限流约束。
