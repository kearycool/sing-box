# 维护文档站

文档使用 VitePress 默认主题。Markdown 文件既可以在 GitHub 阅读，也可以构建为带侧边栏、本地搜索和深浅色切换的静态网站。**VPS 安装和运行管理器不需要 Node.js。**

## 本地预览

仅文档维护环境需要 Node.js 22.14+（或更新的受支持 LTS）和 npm。在仓库根目录执行：

```sh
npm ci
npm run docs:check
npm run docs:dev
```

开发服务仅监听本机 `127.0.0.1`。打开终端提示的地址，并保留 `/sing-box/` 路径；用 `Ctrl+C` 停止。

构建与预览正式产物：

```sh
npm run docs:build
npm run docs:preview
```

站点产物在 `docs/.vitepress/dist/`；该目录及 `node_modules/` 不提交到 Git。搜索索引随构建生成，不需要 Algolia 账号。

构建依赖固定在锁文件中。VitePress 1.6.4 上游依赖 Vite 5；本项目用 `overrides` 将其构建器固定为已修复已知问题的 Vite 6.4.6（Vue 插件支持 Vite 6）。更新这项覆盖时须同时执行构建与浏览器验证，不要对 VPS 运行环境安装这些文档依赖。

## 文档结构

| 位置 | 职责 |
| --- | --- |
| `README.md` | 仓库介绍、安装入口与文档导航 |
| `docs/index.md` | 文档首页，按任务选择指南 |
| `docs/guide/` | 安装、节点、IPv6/NAT、转发、TLS 与运维指南 |
| `docs/.vitepress/config.mts` | 站点路径、顶部导航、侧边栏及搜索 |
| `scripts/check-docs.mjs` | 检查本地 Markdown 链接与文档必需文件 |
| `.github/workflows/docs.yml` | 文档校验、构建及显式启用的 Pages 部署 |

新增页面时同时更新 README 的文档导航和站点侧边栏。内部链接使用相对 `.md` 路径，让 GitHub 与文档站共用一份内容。

## 部署到 GitHub Pages

本仓库文档已部署在 **[kearycool.github.io/sing-box](https://kearycool.github.io/sing-box/)**，并启用 `DOCS_PAGES_ENABLED=true`，后续合并到 `main` 的文档变更会自动发布。

以下步骤适用于首次启用、重新部署或自己的 fork。添加配置或本地构建成功，不等于你自己的站点已经上线。

仓库所有者按以下顺序启用：

1. 将文档变更合并到 `main`。
2. 在仓库 **Settings → Pages → Build and deployment → Source** 选择 **GitHub Actions**。
3. 打开 **Actions → Documentation → Run workflow**，选择 `main`，勾选 **Deploy to GitHub Pages** 后运行。
4. 等 `deploy` 作业成功，再使用作业输出的网页地址。默认部署目标是 `https://kearycool.github.io/sing-box/`。

如需配置自动部署，可在 **Settings → Secrets and variables → Actions → Variables** 新建仓库变量 `DOCS_PAGES_ENABLED`，值填 `true`。未设置此变量时，普通推送与 PR 只做校验构建，不会触发 Pages 部署。

fork 或重命名仓库时，先修改 `docs/.vitepress/config.mts` 的 `base`（当前 `/sing-box/`），以及其中的 GitHub 编辑/仓库链接。自定义域名需要另外配置 DNS 与 Pages；不要直接沿用项目路径。

## 发布前检查

```sh
npm ci
npm run docs:check
npm run docs:build
```

- 确保文档中的子命令与 `sb help`、菜单和实际实现一致。
- NAT 公网地址写为候选或待验证，不写成自动保证连通。
- 示例使用 `example.com`、`203.0.113.0/24`、`2001:db8::/32` 等文档地址；部署前替换为自己的地址。
- 不把私钥、PAT、节点链接、真实密码或备份归档放进文档。
- 文档构建和 Pages 部署不执行安装器，也不连接任何 VPS。
