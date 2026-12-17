# Afterword 发布

main 分支的后端代码、构建配置、发布工具、测试或迁移改变时触发 Afterword API。PR 只运行构建和测试。Actions 页面可以手动对 main 重发。移动端有独立的 Mobile checks，生成调试 APK，不会重启后端。

## GitHub 配置

- AFTERWORD_HOST 为服务器地址。AFTERWORD_HOST_KEY 保存已通过原 SSH 通道核对的主机公钥类型和公钥内容。
- AFTERWORD_DEPLOY_KEY 仅供 afterword-deploy 使用。公钥绑定固定命令，禁用转发和终端。禁止使用日常登录密钥。
- 只有可信人员可写 main 和修改工作流。轮换密钥时先安装新公钥，更新 Secret 并完成一次发布，再移除旧公钥。
- 服务器上的 /usr/local/sbin/afterword-release 是管理员安装的固定版本。修改 release.py 后须由管理员审核、测试并单独更新，流水线无权替换该程序。

## 迁移和故障恢复

原始库基线为 init.mysql.sql。线上已登记 002 和 003。后续在 migrations 添加连续编号的新文件，从 004 开始。不得修改历史文件，必须保持上一个版本也能访问新结构。发布账户无全局权限，禁止破坏性迁移。先扩展，再迁移数据，最后单独安排旧结构清理。

发布前备份放在 /var/lib/afterword-release，保留最近七次。pending 表示迁移中断。核对实际结构与备份后，由管理员完成修复并更新 applied 中的 SHA256 记录。不要直接清除 pending 并重试。数据库不自动回滚。

应用健康检查失败时自动恢复 /opt/afterword-previous。部署完成后检查 /var/lib/afterword-release/current 和 /health/ready。若本机就绪但公网探测失败，检查证书和代理。公网探测失败只标记工作流失败，不触发数据库或服务回退。

发布时按线上 SHA256 清单生成差异包。服务器在新目录中重建完整版本，校验所有文件后才执行备份和迁移。升级 SDK 时同时更新工作流中两处版本。
