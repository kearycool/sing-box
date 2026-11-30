# 运维维护

修改服务、升级、恢复和卸载之前先保存备份。备份、快照和导出配置包含密码与私钥，禁止提交到公开 Git 仓库。

## 服务与配置检查

```sh
sb version
sb check
sb status
sb log 200
sb doctor
```

管理器使用独立的 `sb-sing-box` 服务，不覆盖发行版自带的 `sing-box` 服务文件。两套服务若同时绑定同端口，仍然会冲突。

```sh
sb start
sb stop
sb restart
sb dns
```

`sb stop` 只停止受管节点服务；转发使用独立规则和中继服务，不应假定它会停止所有转发。转发通过 `sb forward disable NAME` 等命令单独管理。

## 更新管理器和核心

```sh
sb update manager
sb version
sb core status
sb core update
```

管理器从 GitHub Release 下载带 SHA-256 校验的归档，并保留本地旧版本。核心更新会备份二进制、检查启用配置、验证服务；失败时尝试恢复。

需要回滚时：

```sh
sb manager-rollback
sb core rollback
```

管理器版本和 sing-box 核心版本不是同一件事。只更新管理器并不意味着更换所有协议核心。

## 备份与恢复

```sh
sb backup
sb backup /root/my-sb-backup.tar.gz
```

默认备份输出位置以命令实际提示为准。归档包含节点、证书和转发规则等数据，以 `0600` 权限保存；应再复制一份到安全的异地位置。

```sh
sb restore /root/my-sb-backup.tar.gz
```

恢复前检查 SHA-256、归档结构、路径穿越、链接与特殊文件，先检查 sing-box 配置并创建恢复前快照。检查失败不要强行覆盖生产文件。

## 本机快照

```sh
sb snapshot
```

记下输出的快照 ID。需要恢复时，把实际 ID 替换进以下命令：

```sh
sb rollback RELEASE_ID
```

快照保存在 VPS 本机，不是异地备份。恢复会影响节点、证书和转发规则；客户端是否需要重导入取决于恢复后的入口与凭据。

## 迁移旧配置

```sh
sb migrate /root/legacy-config.json --name imported-node \
  --public-address proxy.example.com --public-port 30009
```

支持迁移 AnyTLS、Shadowsocks 2022、SOCKS5、VLESS + REALITY。迁移文件、节点名称、域名和端口均应替换为实际值。

REALITY 迁移要求客户端公钥：

```sh
sb migrate /root/legacy-reality.json --name imported-reality \
  --public-address proxy.example.com --public-port 30010 \
  --reality-public-key PUBLIC_KEY
```

`PUBLIC_KEY` 必须替换为与服务端私钥匹配的公钥；不要把私钥填入这里。先在空闲端口验证迁移，再删除旧服务。

## BBR 与系统参数

```sh
sb bbr status
sb bbr enable
sb bbr disable
```

管理器只维护 `/etc/sysctl.d/99-sb-bbr.conf`，不会重写其他全局 sysctl 文件。能否启用仍取决于宿主内核与容器权限，不要据此保证延迟或吞吐提升。

## 卸载

运行 `sb` → `[19] 卸载管理器`，可选择保留节点数据、删除全部数据，或连同核心删除。

```sh
sb uninstall
```

默认保留 `/etc/sing-box`。以下命令是不可轻易恢复的彻底删除操作，执行前必须确认已有异地备份：

```sh
sb uninstall --purge --remove-core --yes
```

`--purge` 删除配置、密钥、快照和备份；`--remove-core` 还卸载 sing-box 软件包。

## 开发回归测试

在仓库根目录、独立 Linux 测试环境运行，避免直接修改生产 VPS：

```sh
sh tests/forward.sh
sh tests/forward-socat.sh
python3 tests/forward-ipv6-traffic.py
```

Python 流量测试需要 Python 3.9+、socat、sing-box 和 IPv6 回环，只使用临时端口，不安装系统服务。

真实服务测试需要 root，会创建并清理唯一命名的临时服务，建议在专用测试机 / 隔离环境运行：

```sh
python3 tests/forward-ipv6-services.py --platform systemd --run
SB_TEST_ISOLATED_ALPINE=1 python3 tests/forward-ipv6-services.py --platform alpine --run
```

第二条仅用于专用 Alpine VM / 容器或隔离 chroot，不要通过设置变量绕过隔离要求。测试覆盖回包、DDNS 切换、缓存、端口冲突与回滚；并不代替公网跨机器验证。

[故障排查](troubleshooting.md) · [文档导航](../index.md)
