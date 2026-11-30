# 动态端口转发

把中转机的端口转发到 IPv4 或 DDNS 落地，而不额外建立一层加密。落地协议若已加密，中继传递的仍是该协议流量。

## 用菜单添加

运行 `sb` → `[17] 动态端口转发` → `[1] 添加规则`。

1. 填规则名，推荐 `relay-main`；留空自动生成，不要使用中文规则名。
2. 按 **1**（或回车）选 IPv4，按 **2** 自动选本机 IPv6。
3. 有多个地址时按 **3** 手动填写；需要面板公网映射时可按 **4** 进入 NAT IPv6 设置。
4. 填内部监听端口、落地 IPv4 / DDNS 域名、落地端口与 `tcp` / `udp` / `both`。

IPv4 会显示探测到的本机地址，仍保持监听全部本机 IPv4 的行为。IPv6 优先检测本机公网地址；只有内部 ULA 时，ULA 用于本机 bind，菜单自动进入 NAT 公网入口设置。

菜单还支持查看、修改、启用、禁用、删除、删除全部、立即同步和后端状态。编辑时留空的字段保持原值。

## IPv4 转发

```sh
sb forward add --name v4-relay --listen-port 30009 \
  --target-host exit.example.com --target-port 31009 --protocol both
```

不传 `--listen-address`，保持原有 IPv4 行为。`exit.example.com` 必须替换为实际落地的 IPv4 或具有 A 记录的域名。

## IPv6 转发到 IPv4 / DDNS

```sh
sb forward add --name v6-relay --listen-address :: \
  --listen-port 30010 --target-host exit.example.com \
  --target-port 31009 --protocol both
```

客户端连接 `[中转机公网IPv6]:30010`，中转机连接落地 IPv4 的 `31009`。

- IPv6 TCP 使用 socat，设置 `ipv6only=1`。
- IPv6 UDP 使用独立 sing-box direct 入站，保留每个客户端的 UDP 会话映射，空闲 2 分钟释放。
- 包含 UDP 且监听填 `::` 时，会选择本机具体 IPv6，避免意外双栈监听；检测失败则要求手动指定。
- 可显式传入本机 IPv6；不要使用仅存在于服务商网关上的映射公网地址作为 bind 地址。
- 落地仅支持 IPv4 / A 记录；本功能不是 NAT64，也不是通用 IPv6 落地转发。

## NAT 公网入口

假设面板提供外部 `22559` 到内部 `30010` 的 TCP + UDP 映射。先输入服务商面板的真实公网 IPv6，再创建规则：

```sh
printf '服务商面板的公网 IPv6: '
read -r PUBLIC_IPV6
sb forward add --name nat-relay --listen-address fd00:1::5 \
  --listen-port 30010 --target-host exit.example.com --target-port 31009 \
  --protocol both --public-address "$PUBLIC_IPV6" --public-port 22559
```

`fd00:1::5` 是本机内部 IPv6 示例，必须替换为 VPS 实际地址；域名也要替换为实际落地。客户端使用 `[面板公网IPv6]:22559`。`PUBLIC_IPV6` 不能使用文档示例网段 `2001:db8::/32`，当前公网入口校验会拒绝它。

NAT 菜单会探测**出口 IPv6 候选值**，允许回车采用或手动覆盖；它不证明服务商已开启入站，也不能确定出口就是面板入口。外部端口默认与内部端口相同，不同时请修改。

`--public-address` / `--public-port` 只保存、显示客户端入口，不替你创建面板转发，也不改变实际落地。当前转发公网入口校验需要公网 IPv6，不能填域名或内部 ULA。

```sh
sb forward list
sb forward change nat-relay --public-address "$PUBLIC_IPV6" --public-port 22560
sb forward change nat-relay --clear-public
```

第二条复用前面输入的公网 IPv6 变量。`--clear-public` 清除的仅是管理器保存的入口信息，不会删除服务商规则。

## DDNS 如何刷新

- 每 5 分钟查询一次 A 记录；解析器缓存和 DNS TTL 仍会影响生效时间。
- `sb forward sync` 可立即同步。
- 首次解析失败会拒绝创建；短期解析失败继续使用上一次有效 IPv4。
- A 记录没有变化时，不重启运行中的中继；地址变化可能中断已有会话，客户端需重连。
- AAAA 记录不作为此功能的落地地址。修改目标域名后，不沿用旧域名的解析缓存。

## 修改与管理

```sh
sb forward change v6-relay --target-host new.example.com --target-port 32009
sb forward sync
sb forward status
sb forward disable v6-relay
sb forward enable v6-relay
sb forward delete v6-relay
```

修改监听时可以用 `--listen-address`、`--listen-port`；若把带公网映射元数据的 IPv6 规则改为 IPv4，需要同时 `--clear-public`。谨慎使用 `sb forward delete-all --yes`，它会删除全部受管转发。

## 后端与持久化

| 规则 | 后端 | 持久化 |
| --- | --- | --- |
| 原有 IPv4 | 优先 iptables DNAT / MASQUERADE；权限不足时可回退用户态 | 专用规则链与定时同步 |
| IPv6 TCP → IPv4 | socat | systemd / OpenRC 服务 |
| IPv6 UDP → IPv4 | 独立 sing-box direct 入站 | systemd / OpenRC 服务 |

IPv4 内核后端仅使用 `SB_DNAT`、`SB_SNAT`、`SB_FORWARD` 独立链，并启用 `net.ipv4.ip_forward=1`，不清空其他防火墙规则。Alpine 使用 OpenRC + crond，Debian / Ubuntu 使用 systemd timer。

规则保存在 `/etc/sing-box/forwards/`；派生 UDP 运行配置在 `/etc/sing-box/forward-runtime/`，同步 / 恢复时重建。规则包含在备份、快照中。规则同步失败会尝试恢复原规则、服务与解析缓存。

用户态中继不保留原客户端源 IP；落地看到中转机 IPv4。为兼容现有端口冲突检查，同协议受管规则不能复用同一监听端口，即使入口地址族不同。

## 测试连接

先检查 `sb forward status`，再从外部设备连接公网入口。中转需要 IPv6 入站和 IPv4 出站；TCP、UDP 防火墙、安全组与 NAT 映射要分别放行。

本机监听、TCP 连接、协议握手、实际代理访问是不同层级的验证，不能相互替代。

[IPv6 / NAT 地址说明](ipv6-nat.md) · [故障排查](troubleshooting.md) · [文档导航](../index.md)
