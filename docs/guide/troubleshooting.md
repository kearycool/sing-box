# 故障排查

按“配置 → 本机运行 → 网络入站 → 协议握手 → 实际请求”的顺序检查。先保留日志和备份，不要为了启动成功直接删除所有节点或清空防火墙。

## 服务创建节点后停止

```sh
sb check
sb status
sb log 200
ss -lntup
```

| 日志 / 现象 | 检查方向 |
| --- | --- |
| `address already in use` | 同端口被其他节点、旧 sing-box、realm、Caddy 等占用 |
| `cannot assign requested address` | 监听 IPv6 不在本机网卡上，或 VPS 已换 IP |
| 语法检查通过、运行仍失败 | bind、证书权限、依赖、实际核心版本或运行时环境 |
| 证书 / 私钥读取失败 | 检查文件路径、配对和服务账号权限 |

Debian / Ubuntu 查看完整日志：

```sh
systemctl status sb-sing-box --no-pager -l
journalctl -u sb-sing-box -n 100 --no-pager
```

Alpine：

```sh
rc-service sb-sing-box status
tail -n 100 /var/log/sing-box.log
```

`sing-box check` 通过不证明 socket 绑定与公网连通成功。IPv6-only 需求优先绑定本机具体 IPv6，避免 `::` 的双栈行为和现有 IPv4 服务冲突。

## IPv6 节点不通

```sh
sb ipv6 check
sb info ss-v6
sb check
sb status
```

1. 客户端网络必须有 IPv6；客户端配置也要允许连接 IPv6。
2. 链接使用 `[IPv6]:端口`；仅替换旧链接中的 IPv4 并不足以配置服务器。
3. 公网入口必须与实际监听 / 面板映射一致。`fd…` ULA 只能本机或内网使用；`fe80…` 也不是公网入口。
4. 检查 TCP / UDP 云防火墙与本机防火墙、服务商映射是否都已放行。
5. NAT 出站探测值仅是候选，若与面板入口不同，以面板为准。
6. 从外部 IPv6 网络测试真实握手与访问，不能只看本机监听或延迟测试。

[IPv6 / NAT 填写指南](ipv6-nat.md) 有完整的内外地址与端口示例。

## TCP 通，UDP 不通

```sh
sb forward status
ss -lnup
```

检查服务商是否建立了 UDP 映射、UDP 目的端口和客户端协议是否正确。TCP 与 UDP 使用同一端口号时仍是不同规则；TCP 成功不能证明 UDP 已通。

SS2022 / SOCKS5 的 UDP 还依赖客户端支持；Hysteria2 / TUIC 本身使用 UDP / QUIC，不能用 TCP 探测代替。服务商封锁 UDP 时，管理器不会把协议改成仅 TCP，也不会伪造通过结果。

## DDNS 落地没有更新

```sh
sb forward list
sb forward sync
sb forward status
getent ahostsv4 exit.example.com
```

替换示例域名后检查 A 记录。管理器每 5 分钟同步，DNS 缓存 / TTL 可能导致延后；AAAA 不会用于 IPv4 落地。DNS 临时失败会沿用上一次有效 IPv4。目标变更会使原会话断开，需重新连接。

NAT 的 `--public-address` 是客户端入口元数据，不是落地解析地址；不要把两者填反。

## VPS 换 IP 后链接仍是旧地址

新建节点会尝试刷新管理器中的字面 IP，但旧节点不会自动改写。保存的域名也不会被自动替换。

```sh
sb change ss-main --public-address proxy.example.com --public-port 30009
sb url ss-main
```

替换节点名称和入口后重新导入客户端。若旧节点还绑定已被移除的本机 IPv6，需要在新地址重新创建节点；仅改分享链接无法修复 bind 失败。

## 提示 another sb operation is running

这通常说明另一个 `sb` 菜单或修改操作持有锁。先回到原终端退出菜单（`0` 或 Ctrl+C），不要直接删除锁文件，也不要停止 sing-box 核心来“解锁”。

```sh
ps -eo pid,ppid,args | grep '[s]b'
```

确认旧进程确实是自己遗留的管理器会话、没有进行备份 / 恢复等写入后，可对**已核实的那个 PID**发送正常终止信号。不要使用 `killall` 或泛化的 `pkill -f sb`，它可能杀死无关程序。若进程已退出，文件锁通常随文件描述符释放，锁文件仍存在本身不是持锁证据。

## 没有二维码或看不到菜单

- 快捷命令是小写 `sb`；`SB` 与另一套管理器的 `singbox-v6` 不是本项目命令。
- `sb` 无参数打开菜单；`sb ipv6` 只做检测，IPv6 菜单在 `[20]`。
- 没安装 `qrencode` 时，`sb qr NAME` 会输出链接；可安装可选二维码工具后重试。

```sh
# Alpine：仅在需要二维码时安装
apk add --no-cache qrencode
# Debian / Ubuntu：仅在需要二维码时安装
apt-get update && apt-get install -y qrencode
```

不要将两种系统的安装命令全部执行。`sb url NAME` 不需要二维码工具。

## 更新后仍是旧菜单

```sh
sb update manager
sb version
command -v sb
```

管理器从最新正式 GitHub Release 获取内容；只把 PR 合并到源码、没有发布 Release，并不会让旧机器自动获取更新。另一个同名命令、旧 shell 会话或升级失败也可能导致版本不一致。

## TLS 或 Caddy 失败

检查证书域名是否与 SNI 匹配、有效期、私钥与证书是否成对、80 / 443 是否可达、DNS 是否指向正确服务器。Caddy 只承载适用的 HTTP 传输，不能直接代理 Hysteria2 / TUIC 的 UDP。

```sh
sb caddy status
sb caddy log
```

自签名的 `insecure` 表示跳过验证，不等于可信证书。不要把对正式证书的验证关闭当成永久修复。

## 提交问题前收集

记录 `sb version`、`sing-box version`、系统版本、问题发生步骤、脱敏错误日志与 TCP/UDP 映射说明。删去分享链接、密码、UUID、令牌、私钥及不需要公开的地址，再向仓库 Issues 提交。

[文档导航](../index.md) · [服务与备份](maintenance.md)
