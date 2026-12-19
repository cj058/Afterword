# Afterword

一款 Android 个人日程与学习记录应用。打开今日即可安排任务，阅读、运动和英语听读记录可离线保存。

## 快速开始

用 Android Studio 打开 [mobile/android](mobile/android)。构建需要 JDK 21、Android SDK 36 和 Build Tools 36.0.0。使用工程中的 Gradle Wrapper，无需安装其他移动端工具链。

```powershell
Set-Location mobile/android
.\gradlew.bat testDebugUnitTest assemblePreview assembleDebug assembleDebugAndroidTest
```

| 构建 | 用途 |
| --- | --- |
| `app/build/outputs/apk/preview/app-preview.apk` | 独立体验版，包名后缀为 `.preview`，关闭个人云同步，数据独立 |
| `app/build/outputs/apk/debug/app-debug.apk` | 原包名调试版，可配置个人云同步 |

**已安装旧版时先使用体验版。** 覆盖升级需要同一签名。安装报签名冲突时请保留原应用与数据。GitHub Actions 新生成的调试证书不保证与历史版本一致。

## 项目结构

- [Android 客户端](mobile/README.md) 使用 Kotlin、Jetpack Compose、Material 3、Navigation Compose、ViewModel 与 StateFlow。
- 今日、周计划和记录共用本地 SQLite v1 数据库。重复任务保留原始日期标识，改期仅影响当次。活动及待同步事件在同一事务内提交。
- Media3 负责英语音频与后台媒体会话。学习素材和授权说明见 [课程目录](mobile/assets/lesson/README.md)。
- 外观支持暖纸、松林、夜读和图片背景。可选系统通知在 22:00 至次日 08:00 免打扰。
- [后端](backend/README.md) 沿用 .NET 与 MySQL。默认个人绑定模式，设置构建环境变量 `AFTERWORD_ACCOUNTS=true` 可使用账号登录或注册。
- [Android 流水线](.github/workflows/mobile.yml) 执行本地单元与 Robolectric 测试，编译设备测试并生成两个 APK。设备测试需单独执行。

旧版运行记录见 [历史报告](docs/verification.md)。当前版本的构建、离线数据与验证说明见 [Android 说明](mobile/README.md)。
