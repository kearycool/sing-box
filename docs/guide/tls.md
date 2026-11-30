# TLS 与 Caddy

TLS 证书、SNI 和节点连接地址各自负责不同事情：**SNI 不是落地服务器地址**，填写一个域名并不会把节点迁移到那个域名。

## 选择证书方式

| 模式 | 场景 | 注意事项 |
| --- | --- | --- |
| `self-signed` | 测试、没有域名证书 | 导出配置可能设置 `insecure: true` / `insecure=1`，跳过证书校验 |
| `trusted` | 已有证书与私钥 | 证书应覆盖客户端 SNI，私钥必须与证书匹配 |
| `acme` | 适用协议的自动证书 | 域名解析、验证端口和邮箱要正确，需符合协议限制 |
| `caddy` | HTTP 类传输统一 HTTPS | Caddy 占用公网 80 / 443，与原生 UDP / QUIC 不兼容 |

不是所有协议都支持表中全部模式。Hysteria2 / TUIC 使用自签名或已有证书；以创建命令的协议校验为准。正式部署优先选择可信证书，不建议长期跳过验证。

## 自签名与 SNI

```sh
sb add anytls --name anytls-test --listen-port 30013 \
  --public-address 203.0.113.10 --public-port 30013 \
  --tls-sni developer.apple.com
```

客户端仍连接你填写的公网地址，只将 TLS SNI 设为 `developer.apple.com`。自签名节点会在导出链接 / JSON 中标记跳过证书校验，不会获得该域名所有者的可信证书。

`--tls-sni` 适用于 AnyTLS、Hysteria2 和 TUIC；默认跟随 `--public-address`。IPv6 自签名证书采用 IP SAN；域名采用 DNS SAN。可信证书的 SNI 应属于证书覆盖范围。

## 使用已有证书

先把证书和私钥安全地放在服务器本地，再创建节点：

```sh
sb add anytls --name anytls-trusted --listen-port 30013 \
  --public-address proxy.example.com --public-port 30013 \
  --tls-mode trusted --tls-sni proxy.example.com \
  --cert /root/certs/fullchain.pem --key /root/certs/private.key
```

这里路径和域名均为示例。确认文件存在、证书尚在有效期内，证书与私钥配对，且服务账号可读取管理器生成的最终配置和证书文件。不要通过放宽整个配置目录为可公开读取来“修复”权限问题。

## AnyTLS ACME

```sh
sb add anytls --name anytls-acme --listen-port 443 \
  --public-address anytls.example.com --tls-mode acme \
  --acme-email admin@example.com
```

域名应解析到实际服务器，并满足证书验证要求；端口被占用、云防火墙拦截或 NAT 未正确映射均可能导致签发失败。AnyTLS ACME 要求 SNI 与证书申请域名一致。

管理器按核心版本渲染兼容配置：1.12 / 1.13 使用旧版 `tls.acme`，1.14+ 使用 `certificate_provider`。不需要为这个差异自行改写生成的 JSON。

## Caddy 自动 HTTPS

适合 VMess / VLESS TLS 等 HTTP 类传输。示例：

```sh
sb add vmess --name vmess-ws --listen-port 10001 \
  --public-address proxy.example.com --public-port 443 \
  --transport ws --path /vmess --tls-mode caddy

sb add vless-tls --name vless-h2 --listen-port 10002 \
  --public-address proxy.example.com --public-port 443 \
  --transport h2 --path /vless --tls-mode caddy
```

域名必须替换为自己控制的域名；配置正确的 A / AAAA，并开放公网 TCP 80 / 443。管理器按需安装 Caddy、渲染路径反代、检查配置并重载。同一域名可在路径不重复时共享公网 443。

```sh
sb caddy sync
sb caddy status
sb caddy log
```

Caddy 不用于 Hysteria2、TUIC、VMess QUIC、AnyTLS、REALITY、SS2022 或 SOCKS5。普通 HTTP 反代不能承载原生 UDP / QUIC。

## VLESS + REALITY

```sh
sb add vless-reality --name reality-main --listen-port 30010 \
  --public-address 203.0.113.10 --public-port 30010 \
  --reality-server developer.apple.com --reality-port 443
```

公网地址和端口需要替换为自己的。管理器会生成 UUID、REALITY 密钥对和 short ID，并将客户端所需公钥写入分享链接。`--reality-server` 是握手目标，不是客户端连接的 VPS 入口；上例使用项目默认目标，部署前仍应确认 VPS 能访问它。

REALITY 不走 Caddy HTTP 反向代理，也不等同于申请握手目标域名的证书。使用 `sb url reality-main` 或 `sb client reality-main` 导出客户端参数，不要公开 REALITY 私钥。

## 修改 TLS 配置

```sh
sb change anytls-test --tls-sni proxy.example.com
```

对 AnyTLS / Hysteria2 / TUIC，改 SNI 不改变连接目的地址；改公网地址时，跟随原公网地址的默认 SNI 也可能一起更新，自定义 SNI 则保留。证书覆盖范围不匹配时，应调整证书或 SNI，而不是直接关闭验证。

[节点管理](nodes.md) · [证书与启动排查](troubleshooting.md) · [文档导航](../index.md)
