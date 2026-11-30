# sb：sing-box 多节点管理器

这是一个面向 NAT 服务器和普通 VPS 的独立 sing-box 管理器，采用 clean-room 方式实现。项目提供持久化 `sb` 命令、交互式菜单、多节点独立配置、客户端配置输出、TLS 自动化、Caddy 集成、备份回滚、旧配置迁移、在线更新、故障诊断和系统优化。

本项目借鉴了 `233boy/sing-box` 的管理体验，但没有复制其 GPL 源代码；本仓库使用 MIT License。

## 支持系统

- Alpine Linux 3.21+（OpenRC）
- Debian、Ubuntu（systemd）
- 优先使用 Alpine 软件包；仓库缺失时自动安装经 SHA-256 校验的 SagerNet 官方二进制
- sing-box 1.12.0 或更高版本

## 支持协议

- AnyTLS：自签名证书、已有证书或 ACME
- Shadowsocks 2022
- VLESS + REALITY + Vision
- 带认证的 SOCKS5
- Hysteria2 + Salamander 混淆
- TUIC
- Trojan
- VMess：TCP、WebSocket、HTTP、HTTP/2、HTTPUpgrade、QUIC
- VLESS TLS：WebSocket、HTTP/2、HTTPUpgrade
- Trojan TLS：WebSocket、HTTP/2、HTTPUpgrade

HTTP 类传输可以使用 sing-box 原生 TLS 或 Caddy 自动 HTTPS。Hysteria2、TUIC 和 VMess QUIC 使用原生 UDP/QUIC，不能放在普通 Caddy HTTP 反向代理后面。

## 安装

推荐使用一键安装命令（需要 `bash` 和 `wget`）：

```sh
bash <(wget -qO- https://raw.githubusercontent.com/kukumi1/sing-box/main/install.sh)
```

脚本会自动检测 VPS 的公网 IPv4，并将其作为默认连接地址；直接回车即可采用，也可以输入其他 IP 或域名覆盖。随后脚本会并行下载最新 Release 与 SHA-256 校验文件，再执行完整安装。已具备所需工具和 sing-box 的服务器会跳过软件源刷新与依赖安装；二维码和端口转发依赖会在首次使用对应功能时安装。

Alpine 如果没有 Bash：

```sh
apk add --no-cache bash wget ca-certificates
bash <(wget -qO- https://raw.githubusercontent.com/kukumi1/sing-box/main/install.sh)
```

也可以使用无需 Bash 的非交互方式：

```sh
wget -qO- https://raw.githubusercontent.com/kukumi1/sing-box/main/install.sh | sh
```

使用 `curl`：

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/kukumi1/sing-box/main/install.sh)
```

传统 Git 安装方式仍然可用：

```sh
git clone https://github.com/kukumi1/sing-box.git
cd sing-box
sh install.sh --server-address 你的公网IP或域名
```

如果当前终端已经是 `root`，不要加 `sudo`。自动检测失败或需要指定入口域名时，可使用 `--server-address IP或域名`。菜单中的节点操作会自动列出所有节点，可直接输入序号选择，无需记住节点名称。安装器会在修改软件包前检查已有的非托管配置；只有确认自动备份无误后才应使用 `--force`。


## VPS 更换公网 IP

`sb add` 创建节点时会读取 `/etc/sing-box/manager.json` 的公网地址。若该值是旧的 IPv4/IPv6 字面地址，管理器会在创建新节点前重新探测当前公网地址，并自动更新 `manager.json`；因此更换 VPS IP 后不需要重装管理器。

域名不会被自动替换：如果 `server_address` 是域名，管理器会继续使用该域名。自动探测失败时，可显式指定：

```sh
sb add ss2022 --public-address NEW_IP_OR_DOMAIN
```

旧节点的公网地址不会被自动修改，避免已发布链接被静默改变；需要更新旧节点时使用菜单中的“修改节点”。

## IPv6、双栈与 NAT IPv6

IPv4 仍是默认模式。新增节点时可选择：

- `sb ipv6`：打开 IPv6/NAT 菜单并检测地址、路由。直连模式自动使用检测到的公网 IPv6，并仅绑定该 IPv6（不占用同端口 IPv4），公网端口与内部端口相同；NAT 模式必须分别填写内部监听地址/端口与面板映射后的公网 IPv6/域名和公网端口。
- `sb add ss2022 --address-family ipv6`：监听 `::` 并生成 IPv6 节点。
- `sb add ss2022 --address-family dual`：在支持 `bindv6only=0` 的主机通过 `::` 同时接收 IPv4 与 IPv6。
- NAT 机器必须显式传入 `--public-address` 和 `--public-port`，其值是服务商面板映射后的公网入口；内部端口继续使用 `--listen-port`。

IPv6 分享链接会自动使用 `[IPv6]:端口`。脚本不会将 `fd00::/8`、`fc00::/7` 或 `fe80::/10` 当作公网 IPv6，也不会自动修改服务商 NAT 面板或关闭 UDP。

```sh
sb add ss2022 --name nat-v6 --address-family ipv6   --listen-port 22558 --public-address 2400:db8::10 --public-port 22558   --ss-method 2022-blake3-aes-256-gcm
```

## NAT 机器示例

假设服务商端口映射为：

```text
公网 23.134.212.11:64491
  -> 内网 10.10.1.134:30009
```

创建 AnyTLS 节点：

```sh
sb add anytls \
  --name tw-anytls \
  --listen-port 30009 \
  --public-address 23.134.212.11 \
  --public-port 64491
```

`--listen-port` 是服务器内部监听端口，`--public-port` 是 NAT 映射后的外部端口。生成的客户端链接会使用外部端口 `64491`。

端口映射要求：

- TCP：AnyTLS、VLESS REALITY、Trojan、普通 VMess/VLESS
- UDP：Hysteria2、TUIC、VMess QUIC
- TCP + UDP：需要 UDP 转发时的 SS2022 和 SOCKS5

管理器只能显示所需映射，不能自动操作服务商 NAT 面板、云安全组或外部 DNS API。

## 常用节点命令

```sh
sb                         # 打开交互菜单
sb add 协议 [参数]          # 添加节点
sb list                    # 查看节点
sb info 节点名             # 查看脱敏信息
sb info 节点名 --show-secrets
sb url 节点名              # 输出分享链接
sb qr 节点名               # 输出二维码
sb change 节点名 [参数]     # 修改节点
sb enable 节点名           # 启用节点
sb disable 节点名          # 禁用节点
sb rotate 节点名           # 重新生成凭据
sb delete 节点名 --yes      # 删除节点
sb delete-all --yes         # 删除全部节点
sb export --all            # 导出全部节点
```

通用参数：

```text
--name NAME
--listen-address ADDRESS
--listen-port PORT
--public-address HOST
--public-port PORT
--tls-sni HOST
--username NAME
--password PASSWORD
```

高级参数：

```text
--transport tcp|ws|http|h2|httpupgrade|quic
--path /proxy
--host example.com
--tls-mode none|self-signed|trusted|caddy|acme
--tls-sni HOST
--cert /path/to/fullchain.pem
--key /path/to/private.key
--acme-email admin@example.com
--ss-method 2022-blake3-aes-128-gcm
--reality-server developer.apple.com
--reality-port 443
--obfs-password PASSWORD
```

## 创建节点示例

```sh
sb add hysteria2 \
  --name hy2-main \
  --listen-port 30011 \
  --public-address hy2.example.com \
  --public-port 64493

# 连接仍指向你的服务器；仅将客户端 TLS SNI 设为指定域名。
# 自签名节点会在生成链接中启用 insecure=1。
sb add anytls \
  --name anytls-sni \
  --listen-port 30013 \
  --public-address 203.0.113.10 \
  --public-port 64495 \
  --tls-sni developer.apple.com

sb add tuic \
  --name tuic-main \
  --listen-port 30012 \
  --public-port 64494

sb add vmess \
  --name vmess-ws \
  --listen-port 10001 \
  --public-address proxy.example.com \
  --public-port 443 \
  --transport ws \
  --path /vmess \
  --tls-mode caddy

sb add vless-tls \
  --name vless-h2 \
  --listen-port 10002 \
  --public-address proxy.example.com \
  --public-port 443 \
  --transport h2 \
  --path /vless \
  --tls-mode caddy

sb add anytls \
  --name anytls-acme \
  --listen-port 443 \
  --public-address anytls.example.com \
  --tls-mode acme \
  --acme-email admin@example.com
```

AnyTLS ACME 会根据 sing-box 版本自动生成兼容配置：1.12/1.13 使用旧版 `tls.acme`，1.14+ 使用 `certificate_provider`。

`--tls-sni` 适用于 AnyTLS、Hysteria2 和 TUIC。它只修改客户端 TLS SNI，不改变客户端实际连接的公网 IP 或域名。默认值跟随 `--public-address`；自签名节点指定其他 SNI 时生成的链接会带 `insecure=1`。使用 ACME 或受信任证书时，TLS SNI 应与证书覆盖的域名一致。

## Caddy

```sh
sb caddy sync
sb caddy status
sb caddy log
```

使用 `--tls-mode caddy` 添加节点时，管理器会按需安装 Caddy、创建基于路径的反向代理、验证 Caddyfile 并重载服务。多个 HTTP 节点可以在路径不重复时共用同一个域名和公网 443 端口。

Caddy 自动 HTTPS 要求公网 80/443 可访问，且 A/AAAA 记录正确。Caddy 不用于 Hysteria2、TUIC、VMess QUIC、AnyTLS、REALITY、SS2022 或 SOCKS5。

## 服务与诊断

```sh
sb start
sb stop
sb restart
sb status
sb check
sb log 200
sb doctor
sb dns
```

管理器使用独立的 `sb-sing-box` 服务，不会覆盖发行版自带的 `sing-box` 服务文件。`sb doctor` 会检查系统和 sing-box 版本、服务与配置状态、节点监听和公网映射、TCP/UDP 要求、DNS 解析及防火墙规则。

## 动态端口转发

进入中文菜单后选择：

```text
17) 动态端口转发
```

支持添加、查看、修改、启用、禁用、删除、删除全部、立即同步和状态检查。目标可以是 IPv4 或动态解析域名；管理器每 5 分钟重新解析一次，IP 发生变化时自动重建受管规则。DNS 临时失败时继续使用上一次有效 IP。

现有规则可以直接修改监听地址、本机端口、目标域名/IP、目标端口和协议，无需删除后重新创建。交互菜单选择“修改转发规则”后，留空的项目保持原值。

命令行示例：

```sh
sb forward add \
  --name game-forward \
  --listen-port 30009 \
  --target-host sn.11451.419198.xyz \
  --target-port 30009 \
  --protocol both

sb forward list
sb forward change game-forward \
  --listen-port 30010 \
  --target-host new.example.com \
  --target-port 30010 \
  --protocol both
sb forward status
sb forward sync
sb forward disable game-forward
sb forward enable game-forward
sb forward delete game-forward
sb forward delete-all --yes
```

### IPv6 入口转发到 IPv4 / DDNS 落地

```sh
sb forward add \
  --name v6-to-v4 \
  --listen-address :: \
  --listen-port 30009 \
  --target-host exit.example.com \
  --target-port 31009 \
  --protocol both
```

`exit.example.com` 替换成落地 IPv4 或具有 **A 记录**的 DDNS 域名。此例接收
`[中转机公网IPv6]:30009` 的 TCP/UDP，转交到落地 IPv4 的 `31009`。
也可以用 `--listen-address` 指定本机实际存在的某个 IPv6。TCP-only 的 `::` 监听全部 IPv6，且设置 `ipv6only=1`。
包含 UDP 时，为避免 sing-box 的 `::` 产生双栈监听，管理器会自动选择本机具体 IPv6 并保存到规则；
优先公网 IPv6，NAT 主机可使用内部 ULA。检测失败则要求手动指定，不会偷偷开启 IPv4 入口。
入口地址不能填写未分配给本机的 NAT 公网地址。

- 不传 `--listen-address` 时仍为原来的 IPv4 行为；旧规则无需迁移。
- IPv6 → IPv4 使用**用户态中继**：TCP 使用 socat，UDP 使用独立 sing-box direct 入站（保持每个客户端的 UDP 会话映射），不是 NAT64，也不额外加密。
- IPv4 规则继续优先使用 iptables，不会因为添加 IPv6 规则全部改用 socat。
- DDNS 在本机解析器/DNS TTL 生效后，每 5 分钟重新查询 A 记录；也可用 `sb forward sync` 立即刷新。
  AAAA 记录不作为此功能的落地地址。首次解析失败会拒绝创建；临时解析失败保留上一次有效 IPv4。
- A 记录未变时不重启运行中的中继；地址改变会重启对应中继，已有会话可能断开，需重连。
- TCP、UDP 可选，`both` 同时启用；IPv6 UDP 会话空闲 2 分钟后释放，不会禁用 UDP。
- 支持 systemd 和 Alpine OpenRC（`supervise-daemon`）。中继会开机自启，失败会尝试恢复原规则/服务。
- 中转 VPS 必须具备 IPv6 入站和 IPv4 出站，客户端必须能访问该 IPv6。
  需自行放行对应 TCP/UDP 防火墙、安全组及服务商端口映射；脚本不会修改服务商面板或清空防火墙。
- 用户态中继不保留原客户端源 IP；落地看到中转机的 IPv4。为兼容旧规则，目前同协议的受管规则不复用同一监听端口，即便地址族不同。

修改现有规则的监听地址：

```sh
sb forward change v6-to-v4 --listen-address ::1
sb forward list
sb forward status
sb forward delete v6-to-v4
```

这里的 `::1` 仅用于本机回环测试，公网使用时应填本机公网 IPv6 或 `::`。
在 `[17] 动态端口转发 → [1] 添加` 中，填规则名后按 **1**（或回车）选择 IPv4，按 **2** 自动选本机 IPv6，无需输入地址。IPv4 显示检测到的本机地址，实际仍监听全部 IPv4；IPv6 优先选本机公网地址，只有内网 ULA 时，ULA 仅用于本机监听，菜单自动进入 NAT 公网入口设置。多地址机器可按 **3** 手动指定。

若网卡上也有公网地址但实际使用服务商映射，可选 **4** 强制进入 NAT 设置。出口探测值只是候选：请与面板的 IPv6 入口核对，可覆盖；外部端口默认与内端口相同，也可单填。规则列表单独显示公网入口（未外测），不会自动创建面板映射。修改规则时直接回车保留原监听地址及映射信息。落地仍填 IPv4 或带 A 记录的 DDNS 域名。

实现约束：

- oth 表示同时转发 TCP 和 UDP。
- IPv4 默认使用 iptables；若容器未获 CAP_NET_ADMIN，会自动改用开机自启的 socat 用户态中继。
- 使用独立的 `SB_DNAT`、`SB_SNAT`、`SB_FORWARD` 链，不清空其他防火墙规则。
- iptables 后端自动启用 `net.ipv4.ip_forward=1`，配置文件为 `/etc/sysctl.d/99-sb-forward.conf`。
- Alpine 使用 OpenRC + crond；Debian/Ubuntu 使用 systemd timer。socat 中继同时支持 OpenRC 和 systemd。
- 规则配置保存在 `/etc/sing-box/forwards/`，并包含在备份、恢复和快照中。IPv6 UDP 的派生运行配置在 `/etc/sing-box/forward-runtime/`，同步/恢复时自动重建。
- 本功能只管理服务器内部端口转发；服务商 NAT 面板中的公网端口映射仍需单独配置。
## BBR

```sh
sb bbr status
sb bbr enable
sb bbr disable
```

管理器只维护 `/etc/sysctl.d/99-sb-bbr.conf`，不会重写其他全局 sysctl 配置。

## 备份、快照与回滚

```sh
sb snapshot
sb rollback RELEASE_ID
sb backup
sb backup /root/my-sb-backup.tar.gz
sb restore /root/my-sb-backup.tar.gz
```

备份包含节点密码和私钥，并使用 `0600` 权限保存。恢复前会检查 SHA-256、归档布局、路径穿越、链接和特殊文件，并先验证 sing-box 配置和创建恢复前快照。

## 迁移旧配置

```sh
sb migrate /path/to/legacy-config.json \
  --name imported-node \
  --public-address 你的公网IP \
  --public-port 公网端口
```

支持迁移 AnyTLS、Shadowsocks 2022、SOCKS5 和 VLESS + REALITY。迁移 REALITY 时必须显式提供客户端公钥：

```text
--reality-public-key PUBLIC_KEY
```

## 更新与回滚

```sh
sb update manager
sb manager-rollback
sb core status
sb core update
sb core rollback
```

管理器更新使用带 SHA-256 校验的 GitHub Release 文件并保留本地回滚副本。核心更新会备份旧二进制、检查所有启用配置并验证服务，失败时自动恢复。

## 卸载

交互菜单中选择 `19) 卸载管理器`，可选择保留节点数据、清除全部数据，或连同 sing-box 核心一起删除。

```sh
sb uninstall
sb uninstall --purge --remove-core --yes
```

默认卸载会保留 `/etc/sing-box`；`--purge` 会删除配置、密钥、快照和备份；`--remove-core` 还会卸载 sing-box 软件包。

## 安全提示

- `sb info` 默认隐藏密码、UUID 和私钥。
- 只在私密终端中使用 `--show-secrets`。`qrencode` 会随安装器自动安装，可在菜单中直接显示节点二维码。
- SOCKS5 身份认证不会加密流量。
- 正式部署优先使用可信证书，不建议长期使用 `insecure=1`。
- 以 root 运行脚本前，应先检查脚本和 Release 校验值。

### 转发功能开发验证

```sh
sh tests/forward.sh
sh tests/forward-socat.sh
# 可选实际 TCP/UDP 回环测试；需 Python 3.9+、socat、sing-box 和本机 IPv6 回环。
python3 tests/forward-ipv6-traffic.py
```

实际流量测试只绑定 `::1` / `127.0.0.1` 和临时端口，不安装系统服务；
生产公网连通性仍需从另一台具有 IPv6 的机器测试。

真实服务生命周期测试会创建唯一命名的临时服务（需要 root，建议在测试 VPS/隔离环境运行）：

```sh
python3 tests/forward-ipv6-services.py --platform systemd --run
# Alpine 仅在专用 VM/容器或隔离 chroot 中运行：
SB_TEST_ISOLATED_ALPINE=1 python3 tests/forward-ipv6-services.py --platform alpine --run
```

覆盖实际 TCP/UDP 回包、模拟 DDNS A 切换、DNS 失败缓存、占用端口失败回滚和临时服务清理。
