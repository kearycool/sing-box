# sb · sing-box 多节点管理器

面向普通 VPS 与 NAT 服务器的命令行管理器。使用持久化 `sb` 命令管理节点、客户端配置、IPv6 入口和动态转发。

[快速安装](guide/getting-started.md) · [创建第一个节点](guide/nodes.md) · [NAT 地址怎么填](guide/ipv6-nat.md) · [故障排查](guide/troubleshooting.md)

## 先找你要完成的事

| 你要做什么 | 去哪里 |
| --- | --- |
| 新 VPS 安装、打开中文菜单 | [安装与快速开始](guide/getting-started.md) |
| 添加、编辑、导出节点或生成二维码 | [节点与客户端](guide/nodes.md) |
| 区分本机监听与 NAT 公网入口 | [IPv6、双栈与 NAT](guide/ipv6-nat.md) |
| IPv6 入口转 IPv4 / DDNS 落地 | [动态端口转发](guide/forwarding.md) |
| 设置 SNI、自签或可信证书、Caddy | [TLS、REALITY 与 Caddy](guide/tls.md) |
| 更新、备份、恢复或卸载 | [升级、备份与卸载](guide/maintenance.md) |
| 节点不通、端口占用或进不了菜单 | [常见问题与排查](guide/troubleshooting.md) |
| 本地预览或部署文档网站 | [维护文档站](contributing.md) |

## 支持范围

- **系统**：Debian / Ubuntu（systemd），Alpine Linux 3.21+（OpenRC）。
- **核心**：sing-box 1.12.0 或更高版本；具体协议与配置兼容性由管理器检查。
- **协议**：AnyTLS、SS2022、VLESS REALITY、认证 SOCKS5、Hysteria2、TUIC、Trojan（含适用的 TLS / HTTP 传输）、VMess、VLESS TLS。
- **管理方式**：终端菜单与命令行；本网站是文档，不是远程管理面板。

## 用之前先区分两个概念

**创建节点**是在 VPS 上运行代理入站并生成客户端配置；**动态端口转发**是把流量转交到已有落地，不会自动增加加密层。

**本机监听地址**必须属于本机；**公网入口地址**是客户端访问的地址。NAT 机器上，两者通常不同。公网探测只能给出候选地址，不能证明服务商已经开放入站。

## 项目与帮助

[在线文档](https://kearycool.github.io/sing-box/) · [源代码](https://github.com/kearycool/sing-box) · [下载与发布记录](https://github.com/kearycool/sing-box/releases) · [反馈问题](https://github.com/kearycool/sing-box/issues)

项目采用 clean-room 实现，借鉴 `233boy/sing-box` 的管理体验，没有复制其 GPL 源代码。本仓库使用 MIT License。
