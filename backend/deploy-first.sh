#!/usr/bin/env bash
# 仅用于首次安装。压缩包、SHA256 和数据库管理员口令分别从参数及标准输入提供。
set -euo pipefail
archive=$1
digest=$2
test "$(id -u)" = 0
test ! -e /opt/afterword
test ! -e /etc/afterword.env
test ! -e /etc/systemd/system/afterword.service
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
if ss -lntH | grep -q ':5187 '; then exit 1; fi

# 服务使用只读程序目录，运行时数据交给 systemd 的独立状态目录管理。
install -d -m 755 /opt/afterword
tar --no-same-owner -xzf "$archive" -C /opt/afterword
chmod 755 /opt/afterword/Afterword.Api
cat >/etc/systemd/system/afterword.service <<'UNIT'
[Unit]
Description=Afterword API
After=network.target mysql.service

[Service]
WorkingDirectory=/opt/afterword
ExecStart=/opt/afterword/Afterword.Api
DynamicUser=true
StateDirectory=afterword
Environment=HOME=/var/lib/afterword
Environment=ASPNETCORE_URLS=http://127.0.0.1:5187
Environment=DOTNET_gcServer=0
EnvironmentFile=/etc/afterword.env
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
MemoryHigh=256M
MemoryMax=384M
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

# 管理员口令不落盘。运行账号仅能从本机读写业务库，不能修改表结构。
umask 077
IFS= read -r MYSQL_PWD
export MYSQL_PWD
password=$(openssl rand -hex 32)
key=$(openssl rand -base64 48)
printf 'Auth__Key=%s\nConnectionStrings__Afterword="Server=127.0.0.1;Database=afterword;User ID=afterword_api;Password=%s;MaximumPoolSize=8;SslMode=Required"\n' "$key" "$password" >/etc/afterword.env
mysql --no-defaults -h 127.0.0.1 -u remote <<SQL
CREATE USER 'afterword_api'@'127.0.0.1' IDENTIFIED BY '$password';
GRANT SELECT, INSERT, UPDATE ON afterword.* TO 'afterword_api'@'127.0.0.1';
SQL
unset MYSQL_PWD password key
systemctl daemon-reload
systemctl enable --now afterword.service
curl --retry 10 --retry-delay 1 --retry-connrefused -fsS http://127.0.0.1:5187/health/ready
systemctl show afterword -p ActiveState -p MemoryCurrent
