# Afterword 开发记录

原始需求：用户提供的 `Afterword-English-App.md`。产品目标为 Flutter Android 优先的离线个人计划应用；iOS 保留适配。

按依赖顺序实现：

1. Flutter / Riverpod / go_router / Drift 离线计划、当次任务、活动记录与周回顾。
2. 随包英语音频、字幕、收词、复习、主题及本地提醒。
3. .NET 10 / ABP / MySQL 同步服务及受授权的 MCP。
4. Docker、CI 与设备验收。

## 部署环境（2026-12-17）

用户确认服务器为 Ubuntu，2 核 CPU、2 GB 内存。根据本地基础设施清单，MySQL 和 MinIO 由 systemd 管理，Redis、RabbitMQ、Nginx 和 Jenkins 使用 Docker。已核验进程和容器状态。

已确定使用 MySQL。部署前先检查现有服务的内存占用。清单包含明文凭据，仅供本地参考，不随项目发布。

验收只记录实际运行结果。厂商推送凭据、生产服务器及用户账号未配置时，明确列为待联调。核心路径不依赖后端或在线服务。

2026-11-29 首轮落地：Flutter Android 调试包已构建；今日、计划、记录与 SQLite 离线主流程通过自动测试；继续实现了随包英语听读、收词与复习、三套主题、本地相册壁纸、通知安排和后台媒体服务。18 项测试与静态分析通过。系统功能没有真机验收，后端尚未开始；详细边界见 `verification.md`。


## 2026-12-17 业务服务与迁移

后端入口和协议见 [backend/README.md](../backend/README.md)。已在 MySQL 8.0.46 的 afterword 库执行 002_business.sql，迁移前 Events 为 0 行。核对共 8 张 InnoDB 表、9 个外键和 10 个非主键索引。事务内写入七表并关联查询成功，回滚后测试数据为 0 行。

API 已用 systemd 启动，仅监听服务器回环地址。就绪端点通过 MySQL 检查，匿名请求个人资料返回 401。生产库未通过 API 创建测试账号，业务写入链路仅在临时 SQLite 上验收。Flutter 偏好页支持按需手动同步，两个独立本地数据库通过上传、恢复及冲突保留测试。发布前仍需 HTTPS、真机验证及注册限制。账号密码与一小时 JWT 已实现，OAuth PKCE 和 MCP 待接入。

