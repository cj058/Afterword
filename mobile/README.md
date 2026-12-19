# Afterword Android

Android Studio 打开 `mobile/android`，选择 Android SDK 36、JDK 21，使用 Gradle Wrapper 构建。无需安装 Dart 或 Flutter。

在该目录运行以下命令（Windows PowerShell）。

```powershell
.\gradlew.bat testDebugUnitTest assembleDebug assembleDebugAndroidTest
```

应用调试包位于 `app/build/outputs/apk/debug/app-debug.apk`。仅在空白测试设备上执行 `connectedDebugAndroidTest`，测试会新增计划和记录。不要用个人数据运行 UI 测试。

个人同步可通过环境变量 `AFTERWORD_API` 或仓库本机文件 `.tools/afterword-api.txt` 设置 HTTPS 源地址，留空则仅离线使用。绑定码在设备上输入，禁止放进构建参数。

## 数据升级

保持原包名、应用内部 files/afterword.sqlite 路径和 v1 表。SQLiteOpenHelper 直接读取原库，无破坏性升级。原生版使用独立的加密凭据存储，需重新绑定同步设备及图库。旧版同步所有者不匹配时拒绝回放。不要清除数据或卸载旧版来处理签名冲突。

GitHub Actions 的临时调试证书可能随运行变化。覆盖升级要求签名与原安装包一致，且版本号不降低。发布前应在隔离设备上验证同签名升级与回滚，保管好签名材料。
