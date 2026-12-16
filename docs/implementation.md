# Afterword 开发记录

原始需求：用户提供的 `Afterword-English-App.md`。产品目标为 Flutter Android 优先的离线个人计划应用；iOS 保留适配。

按依赖顺序实现：

1. Flutter / Riverpod / go_router / Drift 离线计划、当次任务、活动记录与周回顾。
2. 随包英语音频、字幕、收词、复习、主题及本地提醒。
3. .NET 10 / ABP / PostgreSQL 同步服务及受授权的 MCP。
4. Docker、CI 与设备验收。

验收只记录实际运行结果。厂商推送凭据、生产服务器及用户账号未配置时，明确列为待联调。核心路径不依赖后端或在线服务。

2026-11-29 首轮落地：Flutter Android 调试包已构建；今日、计划、记录与 SQLite 离线主流程通过自动测试；继续实现了随包英语听读、收词与复习、三套主题、本地相册壁纸、通知安排和后台媒体服务。18 项测试与静态分析通过。系统功能没有真机验收，后端尚未开始；详细边界见 `verification.md`。
