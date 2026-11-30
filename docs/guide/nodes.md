# 节点管理

使用 `sb` 交互菜单管理节点，或用命令行进行可重复配置。节点名称推荐 `ss-main`，只使用字母、数字、点、下划线和连字符，不要用中文名称。

## 选择协议

| 命令名 | 说明 | 入站传输 |
| --- | --- | --- |
| `anytls` | AnyTLS，支持自签名、已有证书及 ACME | TCP |
| `ss2022` | Shadowsocks 2022 | TCP + UDP |
| `vless-reality` | VLESS + REALITY + Vision | TCP |
| `socks5` | 带用户名和密码的 SOCKS5 | TCP，按客户端能力使用 UDP |
| `hysteria2` | Hysteria2 + Salamander | UDP / QUIC |
| `tuic` | TUIC | UDP / QUIC |
| `trojan` | Trojan，支持适用的 TLS / HTTP 传输 | 按所选传输 |
| `vmess` | TCP、WS、HTTP、H2、HTTPUpgrade、QUIC | 按所选传输 |
| `vless-tls` | VLESS TLS，支持 WS、H2、HTTPUpgrade | 按所选传输 |

Trojan TLS 使用 `sb add trojan` 配合 `--tls-mode`、`--transport` 等参数，不存在独立的 `sb add trojan-tls` 命令。

## 添加节点

SS2022：

```sh
sb add ss2022 --name ss-main --listen-port 30009 \
  --public-address 203.0.113.10 --public-port 30009 \
  --ss-method 2022-blake3-aes-256-gcm
```

SS2022 未指定方式时默认为 `2022-blake3-aes-128-gcm`；支持的另两种方式为 `2022-blake3-aes-256-gcm`、`2022-blake3-chacha20-poly1305`。管理器生成符合加密方式长度要求的凭据。

Hysteria2 与 TUIC：

```sh
sb add hysteria2 --name hy2-main --listen-port 30011 \
  --public-address hy2.example.com --public-port 30011
sb add tuic --name tuic-main --listen-port 30012 \
  --public-address tuic.example.com --public-port 30012
```

将示例 IP、域名和端口替换为自己的。NAT 环境请分别填写内外端口，并建立 UDP 映射。

### 常用创建参数

| 参数 | 用途 |
| --- | --- |
| `--name` | 节点名称 |
| `--address-family ipv4\|ipv6\|dual` | 地址族，默认 IPv4 |
| `--listen-address` / `--listen-port` | 本机监听地址和端口 |
| `--public-address` / `--public-port` | 分享链接中的入口地址和端口 |
| `--username` / `--password` | 适用协议的认证凭据 |
| `--ss-method` | SS2022 加密方式 |
| `--reality-server` / `--reality-port` | REALITY 握手目标 |
| `--obfs-password` | Hysteria2 混淆密码 |
| `--transport` / `--path` / `--host` | 适用协议的传输、路径和 Host |
| `--tls-mode` / `--tls-sni` | 适用协议的 TLS 模式 / SNI |
| `--cert` / `--key` / `--acme-email` | 已有证书及 ACME 参数 |

参数并非所有协议通用；遇到协议限制应按实际错误调整。TLS、Caddy 与 HTTP 传输示例见 [TLS 指南](tls.md)。

## 查看与修改

```sh
sb list
sb info ss-main
sb info ss-main --show-secrets
sb change ss-main --public-address proxy.example.com --public-port 31009
sb change ss-main --listen-port 31009
```

`sb info` 默认脱敏；`--show-secrets` 会暴露密码、UUID 或私钥。修改公网入口不会替你更改面板映射或 DNS。内部端口变更后也要同步调整这些配置。

修改现有 SS2022 加密方式：

```sh
sb change ss-main --ss-method 2022-blake3-aes-256-gcm
```

切换方式会生成匹配的新密钥，客户端必须重新导入链接。`sb change` 不提供更改监听地址 / 地址族参数；需要换监听地址时，先备份，在空闲端口新建并验证，再删除旧节点。

## 导出给客户端

```sh
sb url ss-main
sb qr ss-main
sb client ss-main
sb export --all
sb export --all --format uri --output /root/sb-links.txt
sb export --all --format json --output /root/sb-clients.json
```

分享链接的 IPv6 地址自动使用方括号，例如 `@[2001:db8::10]:30009`。SS2022 分享格式只对 `method:password` 编码，入口地址与端口保留在 `@` 后。

`sb client NAME` 返回单个 sing-box outbound 对象；JSON 导出为 `{schema:1,nodes:[...]}`，其中各项也是 outbound 对象。它们不是一份可直接启动的完整客户端配置，需加入客户端自己的出站、DNS 和路由配置中。URI 是否可直接导入，取决于客户端的协议支持。

导出文件包含密钥，使用 `0600` 权限保存；不要上传到公开仓库。未安装 `qrencode` 时，`sb qr` 会显示链接而非二维码。

## 启停、重置与删除

```sh
sb disable ss-main
sb enable ss-main
sb rotate ss-main
sb delete ss-main --yes
```

重置凭据会让旧客户端配置失效，记得重新导入。禁用保留元数据，删除移除受管节点。

删除全部节点会影响所有受管节点，应先 [备份](maintenance.md)：

```sh
sb delete-all --yes
```

[返回文档导航](../index.md) · [IPv6 / NAT](ipv6-nat.md) · [服务维护](maintenance.md)
