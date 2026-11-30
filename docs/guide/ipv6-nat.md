# IPv6 与 NAT

先区分 **VPS 内部监听** 与 **客户端公网入口**。它们在 NAT 环境通常不相同；公网出口探测也不能证明入站已被映射。

## 三种接入方式

| 模式 | 监听与入口 | 适用环境 |
| --- | --- | --- |
| IPv6 直连 | 本机已分配的公网 IPv6 + 端口 | 拥有公网 IPv6 入站的 VPS |
| NAT IPv6 | 本机内部 IPv6 监听，服务商公网 IPv6 + 外部端口作为入口 | ULA / 容器 / NAT VPS |
| 双栈 | `::` 在兼容系统上接收 IPv4 与 IPv6 | 两种地址均可达且无端口冲突 |

菜单路径：`sb` → `[20] IPv6/NAT 节点`。其中 `[1]` 直连、`[2]` NAT、`[3]` 双栈。

`sb ipv6` / `sb ipv6 detect` 用于检测公网 IPv6 和默认路由；`sb ipv6 check` 显示地址与路由详情，**不直接打开菜单**。

```sh
sb ipv6 detect
sb ipv6 check
```

## IPv6 直连节点

菜单直连模式检测网卡上的公网 IPv6，并绑定具体地址，避免 `::` 占用同端口 IPv4。CLI 也可以显式填写本机地址：

```sh
sb add ss2022 --name ss-v6 --address-family ipv6 \
  --listen-address 2001:db8::10 --listen-port 30009 \
  --public-address 2001:db8::10 --public-port 30009 \
  --ss-method 2022-blake3-aes-256-gcm
```

`2001:db8::10` 仅为文档示例，必须替换为网卡上实际存在的地址。公网入站还受防火墙、安全组和服务商策略影响，脚本检测到地址不代表外部连接已经通过。

只传 `--address-family ipv6` 时，CLI 默认监听 `::`；若不传公网地址，则尝试使用网卡上的公网 IPv6。与菜单直连模式的“绑定具体地址”不同，避免混淆。

## NAT IPv6 节点

示例映射关系：

```text
客户端 → [2001:db8:100::10]:22559（服务商公网入口）
       → [fd00:1::5]:30009（VPS 内部监听）
```

| 字段 | 示例值 | 含义 |
| --- | --- | --- |
| 内部监听地址 | `fd00:1::5` | 必须属于 VPS 本机；`::` 可监听本机 IPv6 |
| 内部监听端口 | `30009` | 面板映射的目标端口 |
| 公网地址 | `2001:db8:100::10` | 服务商面板提供的 IPv6 入口 |
| 公网端口 | `22559` | 面板外部端口，客户端连接它 |

以上全部是示例地址，实际操作以服务商面板与网卡为准。创建示例：

```sh
sb add ss2022 --name nat-v6 --address-family ipv6 \
  --listen-address fd00:1::5 --listen-port 30009 \
  --public-address 2001:db8:100::10 --public-port 22559 \
  --ss-method 2022-blake3-aes-256-gcm
```

菜单 NAT 模式会在交互终端尝试探测出口公网 IPv6 作为默认候选，回车可用候选值，端口默认与内部端口一致。**请先核对面板**；如果入口和出口不同，要用面板入口覆盖。CLI 请显式传入公网地址和外部端口。

`fc00::/7`（包括常见 `fd…`）是内部 ULA，不能作为公网客户端入口。`fe80::/10` 是链路本地地址，也不能作为公网节点地址。未分配给本机的映射公网地址不能直接用于本机 bind。

## NAT IPv4 与协议端口

同样的内外端口分离也适用于 IPv4：

```sh
sb add anytls --name nat-anytls --listen-port 30009 \
  --public-address 203.0.113.10 --public-port 31009
```

| 协议 | 服务商映射要求 |
| --- | --- |
| AnyTLS、REALITY、TCP 类型 Trojan / VMess / VLESS | TCP |
| Hysteria2、TUIC、VMess QUIC | UDP |
| 需要 UDP 的 SS2022 / SOCKS5 | TCP + UDP，并确认客户端支持 |

管理器不会关闭 UDP，也不能代替你配置面板映射、云安全组或 DNS 记录。TCP 成功不能证明 UDP 成功。

## 双栈与入站 / 出站

```sh
sb add ss2022 --name ss-dual --address-family dual \
  --listen-port 30010 --public-address proxy.example.com \
  --ss-method 2022-blake3-aes-256-gcm
```

需要系统支持 `bindv6only=0`；若监听端口已被其他 IPv4 / IPv6 程序占用，也可能启动失败。单个分享链接只有一个地址，双栈域名需要按实际情况配置 A / AAAA。

“IPv6 入站、IPv4 出站”表示客户端通过 IPv6 连接 VPS，而 VPS 使用 IPv4 访问目标网络。入口地址族和出口路由是两件事，添加 IPv6 节点不代表所有目标都强制走 IPv6 出站。

## VPS 更换公网 IP

新建节点时，若管理器保存的是旧 IPv4 / IPv6 字面地址，会尝试重新探测并更新；保存为域名时保留域名。旧节点不会自动改写，避免已分发配置静默变化。

```sh
sb add ss2022 --name new-entry --public-address proxy.example.com
sb change ss-v6 --public-address proxy.example.com --public-port 30009
```

修改公网入口不等于更改本机监听地址。若旧节点绑定的具体 IPv6 已从网卡移除，需在新地址重新创建节点，再导入客户端验证。

## 外部验证

先运行 `sb check`、`sb status`，再从另一台具有 IPv6 的设备连接公网入口。服务商 IPv6 出口可用、能 ping 网关、本机监听成功，都不是公网入站通过的充分证据。

[动态转发的 NAT 设置](forwarding.md) · [IPv6 不通排查](troubleshooting.md) · [文档导航](../index.md)
