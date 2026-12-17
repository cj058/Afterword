# Afterword API

在 backend 目录使用 .NET 10 SDK 和 PowerShell 7 验证。

```powershell
dotnet restore Afterword.Api --locked-mode
dotnet build Afterword.Api --no-restore
./smoke.ps1
```

测试进程只监听本机，使用临时 SQLite 和内存密钥。生产使用 MySQL 8。用环境变量 ConnectionStrings__Afterword 指定业务库、Auth__Key 提供至少 32 字节随机数据的 Base64 编码。生产应使用独立的最小权限账号和 HTTPS。禁止向客户端分发签名密钥。

新库依次应用 init.mysql.sql、migrations/002_business.sql、migrations/003_devices.sql。已有初版 Events 空表时执行 002 和 003。执行 003 前确认 admin 未被占用。先备份，确认没有同名业务表。MySQL DDL 逐条提交，如中断需对照 information_schema 确认剩余语句。已有历史事件的库需要先设计账号对应和事件重放。启动命令为 dotnet run --project Afterword.Api。GET /health/live 和 /health/ready 分别检查进程和数据库。

## 账号

POST /api/auth/register、POST /api/auth/login 接收 name 和 password。用户名 3 到 48 个英文字母、数字或 _.-，密码 12 到 128 字符。登录返回一小时有效的 accessToken。其他业务请求带 Authorization Bearer 令牌。GET /api/me 返回当前用户。POST /api/auth/logout 撤销该账号全部会话。当前为本地密码登录，未接入 OAuth PKCE。对公网开放前应限制个人服务注册入口。

## 读写契约

下表各资源支持 GET 和 POST。GET 用 id 精确过滤，offset 和 limit 分页，默认 50，最多 100。POST 请求示例适用于 /api/plans。

```json
{"id":"ed3f935c-356b-48cc-b376-24965e228e8b","entityId":"p1","baseVersion":0,"payload":{"title":"阅读","kind":"reading","target":20,"week":"2026-12-14","repeatDays":[1,3]}}
```

id 是每次变更的稳定 UUID，entityId 是业务对象 ID。创建从 baseVersion 0 开始。日期采用 yyyy-MM-dd，week 必须为周一，时间戳需带 UTC 偏移。响应为回执数组。

| 路径 | 同步类型 | payload 字段 |
| --- | --- | --- |
| /api/plans | plan | 创建模板。title、kind、target、week，可选 date、repeatDays（1 到 7）、book、exercise、time（HH:mm）。类型为 reading、exercise、english 或 general |
| /api/occurrences | occurrence | title、target。ID 为模板 ID 加冒号和原始日期，未定日期用 unscheduled |
| /api/activities | activity | title、kind、minutes、occurredAt，可选 occurrenceId、finish、startPage、endPage、distance、note。更正时提交完整记录 |
| /api/words | word | entityId 使用单词，提供 sentenceId，可附 meaning |
| /api/reviews | review | word、rating（0 至 3）、reviewedAt。每条复习单独创建，最长间隔 3650 天 |
| /api/progress | progress | entityId 使用文章 ID，提供 positionMs，可附 furthestMs |

POST /api/occurrences/status 传 status（pending、completed、skipped）。POST /api/occurrences/reschedule 传 week 和可为空的 date。二者与 occurrence 共享版本。GET /api/week?week=2026-12-14&utcOffsetMinutes=480 展开重复任务，返回本周任务、活动、完成数和分钟。GET /api/words/due 按到期时间返回最多 50 个单词。

## 离线同步

POST /api/sync/push 接受 1 至 100 个上述请求组成的数组，每项额外提供 entity。客户端将 entity_id 转成 entityId，将 payload 字符串解析为对象，加入 baseVersion。重试保持同一 ID 和原始 payload 序列化形式。先上传模板和单词，再上传依赖它们的任务、活动和复习。

仅 accepted 和 duplicate 可出队。conflict 需拉取最新版本，id_reused 表示相同 ID 携带不同内容。HTTP 409 表示并发写入，整批重试。422 表示业务校验失败，整批未保存。GET /api/sync/pull?cursor=0&limit=50 按账号返回 items、nextCursor 和 hasMore。上传回执不能替代拉取游标。

## Flutter 联调

在项目根目录构建 Debug 后端后运行 `./backend/smoke.ps1 -WithFlutter`。脚本在临时目录启动 SQLite API，使用两个独立的 Flutter 内存库验证上传、恢复、重复同步和冲突保留。只使用随机的本地测试账号。

服务器上的 API 由 systemd 管理，仅监听 127.0.0.1:5187。deploy-first.sh 仅用于首次安装，不是升级脚本。检查状态可执行 `systemctl status afterword` 和 `curl -f http://127.0.0.1:5187/health/ready`。首次安装使用自包含 Linux x64 发布包，运行账号仅能在业务库中查询、插入和更新。

Android 调试时在开发机建立 SSH 本地端口转发，使用已有 SSH 主机别名替换下列占位符。在另一终端进入 mobile 目录执行后两行。

```sh
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:5187:127.0.0.1:5187 <ssh-host>
adb reverse tcp:5187 tcp:5187
flutter run --dart-define=AFTERWORD_ACCOUNTS=true --dart-define=AFTERWORD_API=http://127.0.0.1:5187
```

正式构建只接受 HTTPS 源地址。未配置时保留离线模式。个人版默认使用 admin。未绑定时仅保存在本机，绑定后自动双向同步。账号版需要同时配置服务地址和 --dart-define=AFTERWORD_ACCOUNTS=true，才能在偏好页注册或登录并手动同步，令牌只保存在内存。首次绑定同时记录服务源和用户 ID。冲突会停止同步，当前没有手动合并或解绑界面。旧版已存在的播放位置在下次播放保存后才会入队。

## IP HTTPS 运维

公网入口使用 `https://<IPv4>:80`，端口不可省略。nginx-server 通过 ssl_preread 将 TLS 转发到宿主机网桥网关的 443 端口，afterword-https 终止 TLS 并向回环地址上的 API 转发白名单请求。普通 HTTP 仅对 ACME 验证目录提供静态文件，其余请求返回 308。不要通过明文 HTTP 提交登录或业务数据。

若重建 Docker 网络，应核对 nginx-server 的网关地址与 stream 上游配置。恢复旧站点前先确认原服务可用。切换前的配置备份位于服务器 /etc/afterword-tls/before80.*，恢复时保留原文件的挂载关系，执行 nginx -t 通过后再平滑重载。恢复会使 Afterword 的公网 80 入口失效。

afterword-renew.timer 每六小时调用 Certbot，证书更换后检查配置并重载 Nginx。用 `systemctl list-timers afterword-renew.timer` 和 `journalctl -u afterword-renew.service` 核对执行情况。手工演练使用 `sudo /etc/afterword-tls/renew --dry-run --run-deploy-hooks`。

开发机的 .tools/afterword-api.txt 仅保存 HTTPS 源地址。scripts/flutter.ps1 的 run 和 apk 会读取它。注册时由用户输入邀请码，只向注册路径发送 X-Afterword-Invite，代理验证后移除此请求头。不要将邀请码、证书私钥或数据库凭据放进构建参数或版本库。


## 个人设备绑定

在偏好页输入一次性设备绑定码，绑定即表示允许将当前本机记录与 admin 双向同步。该账号没有系统管理员权限，不接受密码登录。每台设备单独授权。手机生成 32 字节随机密钥并存入系统安全存储。设备密钥和绑定码不得打包进应用或写入日志。

POST /api/auth/login 使用 name 为 admin、password 为空字符串、deviceKey 为 64 位十六进制字符串。首次附加 pairCode，之后省略。设备验证通过后使用原有一小时 JWT。绑定码过期仅影响首次激活。重新发码时生成 12 字节随机数的小写十六进制文本，将该文本 UTF-8 的 SHA-256 大写十六进制摘要写入 Devices.CodeHash，ExpiresUtc 使用 UTC 时间。DeviceHash 为空时才可绑定。撤销设备时删除对应授权行，已签发令牌最长仍有效一小时，紧急情况下同时轮换 admin 的 Stamp。

启动、恢复前台及前台每分钟进行一次同步，重叠请求跳过。网络异常保留本地队列，冲突暂停并提示。未实现系统后台常驻同步。
