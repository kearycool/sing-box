import { defineConfig } from 'vitepress'

export default defineConfig({
  lang: 'zh-CN',
  title: 'sb · sing-box 管理器',
  description: '在 Debian、Ubuntu 与 Alpine 上管理代理节点、IPv6/NAT 和动态端口转发。',
  base: '/sing-box/',
  cleanUrls: true,
  lastUpdated: true,
  appearance: true,
  themeConfig: {
    siteTitle: 'sb 文档',
    nav: [
      { text: '文档导航', link: '/' },
      { text: '快速开始', link: '/guide/getting-started' },
      { text: 'IPv6 / NAT', link: '/guide/ipv6-nat' },
      { text: '发布记录', link: 'https://github.com/kearycool/sing-box/releases' }
    ],
    sidebar: [
      { text: '开始使用', items: [
        { text: '文档导航', link: '/' },
        { text: '安装与快速开始', link: '/guide/getting-started' },
        { text: '节点与客户端', link: '/guide/nodes' }
      ] },
      { text: '网络与协议', items: [
        { text: 'IPv6、双栈与 NAT', link: '/guide/ipv6-nat' },
        { text: '动态端口转发与 DDNS', link: '/guide/forwarding' },
        { text: 'TLS、REALITY 与 Caddy', link: '/guide/tls' }
      ] },
      { text: '运维与维护', items: [
        { text: '升级、备份与卸载', link: '/guide/maintenance' },
        { text: '常见问题与排查', link: '/guide/troubleshooting' },
        { text: '维护文档站', link: '/contributing' }
      ] }
    ],
    search: {
      provider: 'local',
      options: {
        miniSearch: {
          options: {
            tokenize: (text) => Array.from(
              new Intl.Segmenter('zh-CN', { granularity: 'word' }).segment(text)
            ).filter((part) => part.isWordLike).map((part) => part.segment.toLowerCase())
          },
          searchOptions: { prefix: true, fuzzy: 0.2 }
        },
        locales: {
          root: {
            translations: {
              button: { buttonText: '搜索文档', buttonAriaLabel: '搜索文档' },
              modal: {
                displayDetails: '显示详细内容',
                resetButtonTitle: '清空搜索',
                backButtonTitle: '关闭搜索',
                noResultsText: '没有找到相关内容',
                footer: { selectText: '选择', navigateText: '切换', closeText: '关闭' }
              }
            }
          }
        }
      }
    },
    outline: { level: [2, 3], label: '本页目录' },
    docFooter: { prev: '上一篇', next: '下一篇' },
    sidebarMenuLabel: '文档导航',
    darkModeSwitchLabel: '深浅色模式',
    returnToTopLabel: '返回顶部',
    lastUpdated: { text: '最后更新' },
    editLink: {
      pattern: 'https://github.com/kearycool/sing-box/edit/main/docs/:path',
      text: '在 GitHub 上编辑此页'
    },
    socialLinks: [{ icon: 'github', link: 'https://github.com/kearycool/sing-box' }],
    footer: { message: 'MIT License · 文档命令以仓库当前实现为准。' }
  }
})
