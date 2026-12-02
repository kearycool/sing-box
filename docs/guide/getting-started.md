# 快速开始

从安装到导入首个节点。IPv6 / NAT 环境先查看 [地址与映射说明](ipv6-nat.md)，不要把公网映射地址当成本机监听地址。

## 安装前准备

- Alpine Linux 3.21+（OpenRC）或 Debian / Ubuntu（systemd）。
- root 权限、可用网络及待使用的端口。
- 使用 NAT VPS 时，先在服务商面板建立对应协议和端口的映射。
- 客户端需要支持所选协议；连接 IPv6 入口时，本地网络也需要 IPv6。

安装器优先使用 Alpine 软件包；仓库缺失时可安装经 SHA-256 校验的 SagerNet 官方二进制。管理器面向 sing-box 1.12.0+，具体能力以安装的核心为准。

## 安装管理器

推荐交互安装（需要 Bash 和 wget）：

```sh
bash <(wget -qO- https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh)
```

Alpine 没有 Bash 时：

```sh
apk add --no-cache bash wget ca-certificates
bash <(wget -qO- https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh)
```

也可用 curl：

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh)
```

脚本默认探测公网 IPv4，可直接回车使用，也可以手动填写 IP 或域名。随后从 GitHub Release 下载并校验完整安装包。可选二维码工具不应视为所有新机器都已预装，缺少时按实际提示处理。

已是 root 时不用加 `sudo`。安装前审阅脚本；已有非托管 sing-box 配置时，先检查备份，再决定是否使用 `--force`。

### 不使用 Bash

以下方式不提供同样的安装问答流程：

```sh
wget -qO- https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh | sh
```

自动探测失败时，显式指定真实 IP 或域名：

```sh
curl -fsSL https://raw.githubusercontent.com/kearycool/sing-box/main/install.sh | sh -s -- --server-address proxy.example.com
```

`proxy.example.com` 是示例域名，必须替换。也可以下载源码后运行：

```sh
git clone https://github.com/kearycool/sing-box.git
cd sing-box
sh install.sh --server-address proxy.example.com
```

## 创建第一个节点

```sh
sb
```

菜单选择 `[1] 添加节点`，按提示选择协议、内部端口和客户端使用的公网入口。IPv6 / NAT 专项入口在 `[20] IPv6/NAT 节点`。

命令行示例：

```sh
sb add ss2022 \
  --name ss-main \
  --listen-port 30009 \
  --public-address 203.0.113.10 \
  --public-port 30009 \
  --ss-method 2022-blake3-aes-256-gcm
```

本文所有 `203.0.113.0/24`、`2001:db8::/32`、`example.com` 等地址均为文档示例，不能直接连接。替换为真实入口，并确认端口没有被其他程序占用。

SS2022 默认加密方式是 `2022-blake3-aes-128-gcm`。如果需要 AES-256，像上例一样显式传入 `--ss-method 2022-blake3-aes-256-gcm`；菜单中也可选择。

## 导入客户端

```sh
sb url ss-main
sb qr ss-main
sb client ss-main
```

- `sb url` 输出分享链接，复制到支持该协议的客户端导入。
- `sb qr` 需要 `qrencode`；缺少时会退回输出链接，参见 [二维码排查](troubleshooting.md)。
- `sb client` 输出 sing-box 的单个 outbound 配置对象，不是包含 DNS、入站和路由的完整客户端配置。

链接和配置内含密码等凭据，只能在私密终端分享。

## 验证与下一步

```sh
sb version
sb check
sb status
sb list
```

配置检查与本机运行正常后，还要用外部客户端实际访问网络。TCP 和 UDP 分别测试；不要把延迟数字或 UDP 监听状态当作全部功能已经通过。

- [管理多个节点](nodes.md)
- [IPv6 / NAT 地址填写](ipv6-nat.md)
- [创建转发规则](forwarding.md)
- [备份与升级](maintenance.md)
