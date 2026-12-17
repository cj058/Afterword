USE afterword;
CREATE TABLE Devices (
  CodeHash varchar(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  DeviceHash varchar(64) CHARACTER SET ascii COLLATE ascii_bin NULL UNIQUE,
  ExpiresUtc datetime(6) NOT NULL
) ENGINE=InnoDB;
-- 个人账号没有可用的密码，也不授予数据库或系统管理权限。
INSERT INTO Accounts (Id, Name, Hash, Stamp) VALUES (UUID(), 'admin', 'device-only', UUID());
