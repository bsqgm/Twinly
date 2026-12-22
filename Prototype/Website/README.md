# Twinly 官网

[官网](https://twinly-mac.pages.dev/) · [权限说明](https://twinly-mac.pages.dev/#permissions) · [完整演示](https://twinly-mac.pages.dev/demo/?lang=zh-Hans&example=photos)

保留仓库目录结构，打开 [index.html](index.html) 可以离线评审中文主页。其他语言链接指向正式官网。首屏可切换深浅色、放大窗口。双栏演示的 F5 和 F6 仅在焦点位于演示区内生效，重名时复制生成副本，移动保留两边的文件。完整原型只操作示例数据。

## 页面与语言

| 语言 | 正式路径 | 语言标记 |
| --- | --- | --- |
| 简体中文 | `/` | `zh-Hans` |
| 英语 | `/en/` | `en` |
| 西班牙语 | `/es/` | `es` |
| 阿拉伯语 | `/ar/` | `ar` |
| 印地语 | `/hi/` | `hi` |
| 俄语 | `/ru/` | `ru` |
| 法语 | `/fr/` | `fr` |
| 葡萄牙语 | `/pt/` | `pt` |

首批按 [OBDILCI 互联网语言观察项目](https://www.obdilci.org/projects/main/) 的 [2025 年第 6 版结果](https://www.obdilci.org/wp-content/uploads/2025/07/ResultsV6.xlsx) 中第一和第二语言网民占比选择。一个人可能会说多种语言，产品自身的语言分布需要结合后续访问数据判断。

- 在 [template.html](template.html) 编辑公用结构，在 [content.json](content.json) 编辑八列译文。命令与示例目录名来自应用和原型的词表，版本读取应用声明。阿拉伯语页面从右向左阅读，两个文件栏的物理位置与原生应用保持一致。
- 每种语言都有完整静态 HTML，站内可直接切换，无需脚本或地区重定向。每页声明自身的 canonical 和双向 hreflang，默认入口为中文。标题、描述、分享卡片和图片说明均按语言生成。
- 权限说明在正文中直接可读。结构化数据包括 WebSite、SoftwareApplication 和可见的八组 FAQPage 问答。站点地图只列八个官网地址。`robots.txt` 指向 [站点地图](https://twinly-mac.pages.dev/sitemap.xml)。[llms.txt](https://twinly-mac.pages.dev/llms.txt) 汇总可核对的产品事实和出处。完整原型与 404 页禁止收录。搜索引擎自行决定收录、排序和引用。
- 当前提供源码安装步骤，未配置二进制下载。操作系统权限的用途、拒绝后的行为、撤回方式、后台退出、文件安全和网站统计均在首页说明。

## 验证与发布

在仓库根目录使用 Python 3 标准库。改动模板或文案时先执行第二行刷新评审页。普通验证时跳过该行，避免覆盖手动修改。

```sh
python3 Scripts/sync_prototype.py
python3 Scripts/build_website.py --refresh-preview
python3 Scripts/build_website.py
python3 -B Scripts/test_website.py
```

以下命令在仓库外创建独立的预览目录与 Pages 直传 ZIP。指定的目录和 ZIP 都必须尚不存在。若环境未提供临时目录，请先设置 `TMPDIR`。站长验证文件只含 Google Search Console 的 HTML 标签 `content` 值，保存在仓库外。无须提交验证文件、回执或凭据。临时本地预览可省略验证文件参数，正式更新必须保留原验证方式。

```sh
work="$(mktemp -d)"
python3 Scripts/build_website.py --output "$work/public" --archive "$work/twinly.zip" \
  --verification-file "$TMPDIR/google-public-tag.txt"
python3 -m http.server 8080 --bind 127.0.0.1 --directory "$work/public"
```

构建只选取公开文件，不递归复制仓库。失败时保留已有文件并停止，重新构建选新目录。先推送并确认 GitHub 主分支，再将 ZIP 直接上传 Cloudflare Pages 项目 `twinly-mac`。不要上传仓库根目录、`dist` 或整个临时目录。上线后检查八页和深浅色截图、真实 404 状态、演示路径、验证标签以及 GSC 站点地图状态。

## 官网统计

[analytics.js](analytics.js) 只在生产域名的八个入口启用。首访同意前无 GA4 或 PVUV 请求。页脚可随时更改偏好。同意后 GA4 关闭广告功能并按完整页面计一次浏览，PVUV 始终采用无 Cookie 模式，页内锚点不另计 PV。浏览器阻止保存选择时，偏好只在当前页面有效。未知查询参数或片段不加载服务。GSC 由公开验证标签接入，不需要访客脚本。

| 动作 | 事件 | 附加维度 |
| --- | --- | --- |
| 跨语言切换 | `language_switch` | `target_language` |
| 外观切换、看大图 | `theme_switch`、`preview_open` | 无 |
| 从主页打开完整原型 | `demo_launch` | 无 |
| 首页示例复制、移动、冲突、重置 | `demo_copy`、`demo_move`、`demo_conflict`、`demo_reset` | 无 |
| 权限或安装说明进入视口 | `permissions_view`、`install_view` | 每次页面加载最多各一次 |
| 展开问答 | `faq_open` | `faq_topic` |
| 点击安装入口、展开构建命令 | `install_click`、`build_open` | 无 |
| 打开源码、打开指南 | `source_click`、`guide_click` | 无 |

自定义事件都有页面语言 `content_language`，不会发送文件名、键盘输入、路径或自由文本。来源、设备、滚动、停留、性能和出站等常规统计由各平台处理。浏览量与访客量会受同意比例、过滤机制和浏览器拦截影响。安装指南点击不能代表安装成功。验证时先用隔离浏览器拦截第三方请求检查事件，正式页面只作最少量的接收确认。

## 入口与素材

页面使用仓库的[应用图标](../../Resources/Twinly.svg)、[浅色截图](../../Docs/Twinly-Light.png)和[深色截图](../../Docs/Twinly-Dark.png)。`images/` 下四张 JPEG 取自离线原型，保留原图数据。对应的 Unsplash 来源为[日照雪山](https://images.unsplash.com/photo-1549880338-65ddcdfd017b)、[极光](https://images.unsplash.com/photo-1531366936337-7c912a4589a7)、[银河](https://images.unsplash.com/photo-1519681393784-d120267933ba)和[海浪](https://images.unsplash.com/photo-1518837695005-2083093ee35b)。

中文沿用原生窗口截图，其他七种语言使用 [离线原型](../Luma.html) 同一场景的 1320 × 800 浅色和深色 WebP 截图，存放于 `images/windows/`。这些图片与网页不参与原生应用构建。
