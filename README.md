# Afterword

给下班后的自己，留一点时间。Flutter Android 优先的个人计划应用，采用暖纸色、松绿色和自然中文。首次打开无需登录、API Key 或网络。

## 当前交付

| 路径 | 现状 |
| --- | --- |
| 今日 / 计划 / 记录 | 已实现手机界面、空状态、单件聚焦、按周回看 |
| 阅读 / 运动 / 普通 / 英语计划 | 新建、当次编辑、改期、跳过、恢复、未定日期、按周几重复 |
| 活动记录 | 阅读页码、运动分钟/距离、笔记、补记日期、更正；部分完成可继续 |
| 离线保存 | Drift / SQLite；活动与对应任务状态在同一事务写入；事件 ID 去重；本地待同步队列 |
| 原创英语课 | 12 句 A2《After the Show》，实长 43.719 秒；随包 WAV、逐句双语、词音、搜索、收词、少量复习 |
| 播放 | 逐句定位、拖动、倍速、单句循环、位置保存；后台媒体服务已配置，待真机验收 |
| 外观 | 暖纸 / 夜读 / 松林；本地相册图片降采样、今日页预览、取消、应用、恢复纯色 |
| 本地提醒 | 主动申请通知权限，按任务时间安排；完成/改期后重排；每日英语提醒及默认免打扰 |
| Wallhaven | 今日右上角 → 偏好 → 壁纸 → Wallhaven。公开图库免登录，支持搜索、排序、比例筛选、下载、双页预览与应用。收藏页可用 Wallhaven 用户名和 API Key 绑定或解绑。支持综合、动漫、人物多选。内容分级默认 SFW，可多选 Sketchy 和 NSFW，在线访问 NSFW 需要有效 API Key。原图限 32 MB。 |
| 后端 / MCP | [后端 API](backend/README.md) 已接入 Flutter 手动双向同步。个人版默认 admin，配置 AFTERWORD_API 后可在偏好页一次性绑定设备并自动同步。AFTERWORD_ACCOUNTS=true 可切回原账号模式。MCP 待开发 |
| 发布 | 提供本地检查入口及 Android CI；尚未配置远程仓库与生产发布 |

这是第一轮离线版本，不能视为完整四阶段验收。详细实测和待完成项见 [docs/verification.md](docs/verification.md)。

## 在本机运行

已为当前工作目录准备 Flutter 3.50.1（Dart 3.14.0），工具与缓存位于被 Git 忽略的 `.tools`。Android SDK 使用项目内无空格路径；JDK 复用本机 `C:\Program Files\Android\openjdk\jdk-21.0.8`。

```powershell
Set-Location F:\Codex\Afterword
.\scripts\flutter.ps1 doctor
.\scripts\flutter.ps1 verify
.\scripts\flutter.ps1 apk

# 手机开启开发者选项、USB 调试，连接后确认 adb 授权
& .\.tools\android-sdk\platform-tools\adb.exe devices
.\scripts\flutter.ps1 run

# 或直接安装调试包
& .\.tools\android-sdk\platform-tools\adb.exe install -r .\mobile\build\app\outputs\flutter-apk\app-debug.apk
```

应用包名 `cn.afterword.afterword`，最低 Android API 24。iOS 工程保留，需在 macOS / Xcode 上构建与验证；当前没有 Windows 桌面目标。

## 从新环境开始

1. 安装 Git、Flutter 3.50.1 stable、JDK 21、Android SDK 平台 36、Build Tools 36.0.0、NDK 28.2.13676358。Android SDK 选择无空格路径，接受 SDK 许可。
2. 将 Flutter 加入 PATH，或放到本仓库 `.tools/flutter`。运行 `flutter config --android-sdk <SDK目录> --jdk-dir <JDK目录>`。
3. 在仓库根目录运行 `./scripts/flutter.ps1 verify`，然后 `./scripts/flutter.ps1 apk`。依赖锁定在 `mobile/pubspec.lock`，通知插件锁定为与 API 36 兼容的 21.0.0。
4. 首次下载依赖需要网络；工具会复用下载缓存。当前机器启用了系统代理，Gradle 在被忽略的 `.tools/gradle/gradle.properties` 使用相同代理。新机器不应照抄代理端口，按自己的现有网络配置设置。没有修改系统代理、未配置额外镜像源。

## 亲手走一遍

1. 今日 →「安排一件事」→ 阅读 → 填名称及书名 → 保存。日期默认今天，目标默认 10 分钟。
2.「继续阅读」→ 填读到第 38 页、实际 10 分钟 → 保存。取消「结束本次任务」可稍后继续。
3.「记录」查看当周分钟和页码，点铅笔更正。完全退出 App 后重新打开，记录应仍在。
4. 计划 → 选周六 → 新建跑步 → 展开「时间与重复」选周六。菜单「改期这一次」改到周日，查看下周仍为周六。
5. 今日底部「听一句」→ 播放 → 点击 expect → 试听词音并收藏 → 单词本 → 查看释义 → 评分，查看下次复习日期。
6. 偏好 → 切换三套主题；从相册选图，先取消一次，再应用；重启验证。主动打开提醒后给未来任务指定时间，验证系统通知。

## 素材与源码

- `mobile/lib/database.dart`：离线数据结构、事务、重复安排和事件去重。
- `mobile/lib/screens.dart`：今日、计划、周回顾及输入表单。
- `mobile/lib/english.dart`：听读、逐句字幕、词义和复习。
- `mobile/lib/services.dart`：系统提醒与后台媒体服务。
- `mobile/assets/lesson/`：原创文本、翻译、真实音频、校准时间戳和来源说明。
- 英文随包字体 Source Serif 4，OFL 许可证随资源保存。中文使用设备系统字体。
- 运行 `node scripts/make-lesson.cjs` 可重制音频，需要 eSpeak NG 1.52.0；通过 `ESPEAK_PATH` 指定可执行文件。正常运行 App 不需要 Node、eSpeak 或网络。

## GitHub

仅初始化了本地 Git，没有创建远程仓库、提交、推送或发送外部消息。准备好自己的空仓库后：

```powershell
git add .
git commit -m "Build Afterword offline mobile app"
git branch -M main
git remote add origin https://github.com/<你的账号>/<你的仓库>.git
git push -u origin main
```

上传后 `.github/workflows/mobile.yml` 执行同一本地检查脚本并上传调试 APK。未在真实 GitHub 上运行过该工作流。后端 Docker、GHCR、生产迁移、发布与回滚待后端阶段实现。



