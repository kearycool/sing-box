# sb · sing-box 多节点管理器

面向普通 VPS 与 NAT 服务器的轻量管理器：用一个 `sb` 命令管理节点、IPv6 入口、端口转发和日常维护。

[![Release](https://img.shields.io/github/v/release/kearycool/sing-box)](https://github.com/kearycool/sing-box/releases)
[![Tests](https://github.com/kearycool/sing-box/actions/workflows/test.yml/badge.svg)](https://github.com/kearycool/sing-box/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[在线文档](https://kearycool.github.io/sing-box/) · [快速开始](https://kearycool.github.io/sing-box/guide/getting-started) · [仓库文档](docs/index.md) · [版本发布](https://github.com/kearycool/sing-box/releases) · [问题反馈](https://github.com/kearycool/sing-box/issues)

## 一键安装

在 VPS 的 root 终端执行（需要 `bash`、`wget`）：

```sh
bash <(wget -qO- https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh)
```

Alpine 未安装 Bash 时，先执行：

```sh
apk add --no-cache bash wget ca-certificates
```

安装后输入 `sb` 打开交互菜单。已有机器更新管理器：

```sh
sb update manager
sb version
sb
```

安装器从 GitHub Release 下载并验证 SHA-256。执行 root 脚本前请审阅源码；公网端口、安全组和服务商 NAT 映射需要自行配置。[其他安装方式 →](docs/guide/getting-started.md)

## 主要能力

| 场景 | 能力 |
| --- | --- |
| 多节点 | 独立配置、交互管理、凭据重置、分享链接与客户端配置导出 |
| IPv6 / NAT | IPv4 默认、IPv6 直连、双栈、内外网地址与端口分离 |
| 动态转发 | IPv4 / IPv6 入口转发到 IPv4 或 DDNS，支持 TCP、UDP |
| TLS | 自签名、已有证书、适用协议的 ACME 与 Caddy 自动 HTTPS |
| 运维 | 配置检查、诊断、备份、快照、迁移、升级与回滚 |

## 支持范围

| 项目 | 范围 |
| --- | --- |
| 系统 | Alpine Linux 3.21+（OpenRC）、Debian / Ubuntu（systemd） |
| 核心 | sing-box 1.12.0+；具体协议能力受核心版本约束 |
| 基础协议 | AnyTLS、Shadowsocks 2022、VLESS + REALITY + Vision、带认证 SOCKS5 |
| 扩展协议 | Hysteria2、TUIC、Trojan、VMess、VLESS TLS |
| HTTP 传输 | 适用协议的 WebSocket、HTTP、HTTP/2、HTTPUpgrade |

Trojan 的 TLS / HTTP 传输使用 `trojan` 配合参数配置，不是独立的 `trojan-tls` 命令。Hysteria2、TUIC、VMess QUIC 不能放在普通 Caddy HTTP 反向代理后面。[协议与示例 →](docs/guide/nodes.md)

## 文档导航

| 文档 | 内容 |
| --- | --- |
| [快速开始](docs/guide/getting-started.md) | 安装条件、首次建节点、导入客户端、初步验证 |
| [节点管理](docs/guide/nodes.md) | 协议选项、修改、启停、导出与凭据管理 |
| [IPv6 与 NAT](docs/guide/ipv6-nat.md) | 直连、双栈、内外地址、端口映射、IP 变更 |
| [动态端口转发](docs/guide/forwarding.md) | IPv4 / IPv6 入口、DDNS、TCP/UDP、NAT 公网入口 |
| [TLS 与 Caddy](docs/guide/tls.md) | 自签名、已有证书、ACME、SNI 与 HTTPS 反代 |
| [运维维护](docs/guide/maintenance.md) | 服务、更新、备份、回滚、迁移与卸载 |
| [故障排查](docs/guide/troubleshooting.md) | 启动失败、端口冲突、IPv6 不通、锁与二维码 |

完整文档站：**[kearycool.github.io/sing-box](https://kearycool.github.io/sing-box/)**，支持中文搜索、分类侧边栏和深浅色切换。以上分类链接保留仓库 Markdown 版本，便于离线阅读；站点维护与部署见 [维护文档站](docs/contributing.md)。

## 使用边界

- 服务监听成功不等于公网可达，TCP 和 UDP 应分别从外部验证。
- NAT 出口探测结果只是公网入口候选，必须与服务商面板核对。
- 端口转发不额外加密；SOCKS5 身份认证也不提供传输加密。
- 分享链接、导出配置和备份包含凭据，请勿上传到公开仓库。

## 许可与致谢

项目使用 [MIT License](LICENSE)。本项目借鉴了 `233boy/sing-box` 的管理体验，采用 clean-room 方式实现，没有复制其 GPL 源代码。
