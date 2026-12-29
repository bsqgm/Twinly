# Twinly 官网

[官网](https://twinly-mac.pages.dev/) · [从 Windows 换到 Mac](https://twinly-mac.pages.dev/guides/windows-to-mac/) · [双栏复制与移动](https://twinly-mac.pages.dev/guides/dual-pane/) · [查看项目中各文件夹的大小](https://twinly-mac.pages.dev/guides/dual-pane/#sizes) · [在 Tabby 中打开项目目录](https://twinly-mac.pages.dev/guides/dual-pane/#terminal) · [触控板手势](https://twinly-mac.pages.dev/#gestures) · [权限说明](https://twinly-mac.pages.dev/#permissions) · [完整演示](https://twinly-mac.pages.dev/demo/?lang=zh-Hans&example=photos)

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

- 在 [template.html](template.html) 编辑公用结构，在 [content.json](content.json) 编辑八列译文。命令与示例目录名来自应用和原型的词表，源码版本读取应用声明，下载版本取自对应清单。阿拉伯语页面从右向左阅读，两个文件栏的物理位置与原生应用保持一致。
- 每种语言都有完整静态 HTML，站内可直接切换，无需脚本或地区重定向。每页声明自身的 canonical 和双向 hreflang，默认入口为中文。标题、描述、分享卡片和图片说明均按语言生成。
- 每种语言提供首页、`guides/windows-to-mac/` 和 `guides/dual-pane/` 三个静态页面。比如英文的文件操作指南位于 [英文双栏指南](https://twinly-mac.pages.dev/en/guides/dual-pane/)。指南直接回答操作问题，链接到具体示例、安装说明与来源。切换语言保留文章主题。首页问答支持 `#faq-windows`、`#faq-sizes`、`#faq-terminal` 等直达链接，安装命令可用 `#build` 打开。
- 页面共享 WebSite 和 SoftwareApplication 标识，应用标识来自原生声明。展示下载时，版本和最低系统要求使用发布记录中的实测值。每个 WebPage 有独立网址。首页的 FAQPage 与可见的 16 组问答同源，指南还包含 TechArticle 和 BreadcrumbList。新文章需同步更新 `PAGES`、模板分区、八语内容、统计允许路径和测试。
- [授权问答](https://twinly-mac.pages.dev/#faq-access)解释文件夹访问、桌面双击各自的用途和拒绝后的行为，可跳到权限区查看撤销方式。[更新问答](https://twinly-mac.pages.dev/#faq-updates)、更新日志、FAQPage 与英文 `llms.txt` 共用说明。手动安装版的菜单、设置和按钮名称取自原生词表，正式版与仅源码页面沿用各自的更新说明。
- [robots.txt](https://twinly-mac.pages.dev/robots.txt) 允许公开页面抓取，包括 OAI-SearchBot。[站点地图](https://twinly-mac.pages.dev/sitemap.xml) 只列 24 个规范地址，各主题分别声明语言版本。[llms.txt](https://twinly-mac.pages.dev/llms.txt) 汇总可核对的产品事实和出处。完整原型与 404 页禁止收录。按 [OpenAI 爬虫说明](https://developers.openai.com/api/docs/bots) 核对站点和 CDN 访问策略。搜索引擎自行决定收录、排序和引用。
- 提供下载时，首屏和安装区链接到同一个通用 DMG。版本信息见 `#releases`。手动安装版可用 `#checksum` 展开 SHA-256 和校验命令。手动安装版标明临时签名和未经 Apple 公证，保留校验方法和安全提醒。源码构建与在线体验仍可使用。操作系统权限的用途、拒绝后的行为、撤回方式、后台退出、文件安全和网站统计均在首页说明。

## 下载与更新源

`Scripts/releases.py`、[正式版清单](releases.json)和[手动下载记录](manual-download.json)都是 Pages 构建输入。`Prototype/Website/*` 已覆盖两份 JSON。修改 `Resources/Info.plist` 不会切换已发布的下载地址和安装包版本。

| 可用记录 | 官网下载 | 客户端更新 |
| --- | --- | --- |
| 通过签名校验的正式版 | 优先使用最新正式版，列出历史版本 | `/latest.json` 返回正式版摘要，`/appcast.xml` 提供已签名的更新源 |
| 仅有手动安装版 | 从 GitHub 预发布附件直接下载，无需 Xcode | `/latest.json` 返回手动安装版摘要，含 `"channel": "manual"`，无 `/appcast.xml` |
| 两份清单均为空 | 显示源码安装和在线体验，隐藏 DMG 下载 | `/latest.json` 返回 `null`，无 `/appcast.xml` |

`/latest.json` 最多 1024 字节，只含 `version`、`build` 和可选的 `channel`，不提供跳转地址、命令或安装路径。正式版保持原有两字段格式。验签失败会中止构建，不回退到手动安装版。

0.3.3（构建 8）及更早的预览版仍需点「检查更新…」，现在也能识别手动安装版的版本号，再点「查看更新日志」打开官网。之后的手动安装版和当前源码构建默认每天检查官网，有本机构建号时才会弹窗提醒。用户需下载 DMG 手动安装。只有带更新签名的正式版可在应用内自动下载和安装。在线体验只模拟更新，不请求版本摘要。

- 按[手动安装版流程](../../Docs/Release.md#官网手动安装版)上传并核对附件后，再填入 `manual-download.json`。链接由版本号和预发布序号确定。要撤下这个下载入口，写入空对象 `{}` 并重新生成评审页和站点。
- 仅[正式发布流程](../../Docs/Release.md#人工发布与恢复)写入 `releases.json`。正式更新源须按原字节返回，不做重写或长时间缓存。两站使用相同的下载记录，客户端只查询已确认的正式站。
- 上线前检查八语首页、两篇指南、问答和搜索元数据的下载地址与版本。上线后匿名下载 DMG 和同名 `.sha256` 文件，核对实际字节数和摘要，并按上表检查版本摘要与更新源。有正式更新源时比对其完整字节。不要把测试清单、私钥、DMG 或签名证书作为 Pages 文件上传。

## 随功能更新

每次调整原生功能时核对使用指南、演示、八语速查、问答、截图及搜索信息。完整体验由 `Prototype/Luma.html` 原样生成，首页的照片示例单独维护在 [demo.js](demo.js)。文件操作和系统权限在浏览器中只做模拟。手势速查使用应用词表中的设置名称，在线体验可以试用双指导航和改绑，刷新后恢复默认手势。

从 0.3.3 手动安装版（构建 8）起，打开目录后先显示列表，默认在后台统计子文件夹大小。菜单图标与名称分列对齐，再点已展开的「显示与设置」不会更改选项。双栏指南的 `#sizes` 用「设计项目」演示 ∑ 所在行的开关状态，菜单名、列名和「已开启」「已关闭」均复用原生词表。在线体验只统计示例文件。

首页问答、双栏指南和搜索摘要按下载记录的构建号选择统计说明。若回退到 0.3.2 构建 7，首页显示该版的终端更新日志，并提示需要在排序菜单中手动开启「统计文件夹大小」。从旧版升级仍需下载并手动安装 DMG。

首页的终端快捷键、外部应用设置和复制路径命令复用原生词表。双栏指南的 `#terminal` 用项目目录演示 ⌥⌘T 与右键菜单的区别。在线体验只模拟将目录交给 Tabby 等应用，不会启动本机应用。

从 0.3.2 手动安装版（构建 7）起，⌥⌘T 可以在 Tabby 或系统终端中打开当前目录。桌面双击只检查「辅助功能」，无需单独申请「输入监控」。安装包仍使用临时签名，未经 Apple 公证。更新说明、搜索摘要、常见问题和权限提示跟随实际下载记录。若退回 0.3.1 构建 6 等旧包，页面会恢复终端需要源码构建的说明。仅 0.3.0-preview.1 和 0.3.1-preview.1 展示旧版输入监控步骤。

## 本地验证

在仓库根目录使用 Python 3 和 Node.js 18 以上版本的标准库。发布清单验签、临时密钥测试及统计测试由 Node.js 完成，无需安装 npm 包。改动模板或文案时先执行第二行刷新评审页。普通验证时跳过该行，避免覆盖手动修改。最后一行用 Node.js 内置模块检查统计行为，不向第三方发送请求。

```sh
python3 Scripts/sync_prototype.py
python3 Scripts/build_website.py --refresh-preview
python3 Scripts/build_website.py
python3 -B Scripts/test_website.py
python3 -B Scripts/test_release.py
node Scripts/test_analytics.mjs
```

## Cloudflare Pages 自动发布

[新站预览](https://twinly-app.pages.dev/)使用 Cloudflare Pages 的 [Git 集成](https://developers.cloudflare.com/pages/configuration/git-integration/github-integration/)，关联 GitHub 仓库 `bsqgm/Twinly`。首次连接需要 GitHub 账号授权 Cloudflare Workers & Pages，并允许该应用访问 Twinly。[项目参数](../../Scripts/pages_project.json)供建站和核对后台使用，修改文件本身不会更改后台设置。

- 从仓库根目录运行 `python3 -B Scripts/build_pages.py`，输出目录为 `_site`。只对 `main` 开启生产部署，关闭其他分支的预览。按项目参数监听原型、官网、引用的词表与图片、版本声明和构建脚本。单改内部 Swift 逻辑或使用说明时无需发站。引入新的构建输入时同步更新后台监听路径。
- 构建使用 Python 和 Node.js 标准库，检查触发分支和提交、原型同步、八语测试和中文评审页。在仓库外生成公开文件，交付前再次核对 GitHub `main`，最后复制到全新 `_site`。失败时停止，不覆盖已有目录。无需安装 Xcode、配置 GitHub Actions 或在 GitHub 保存 Cloudflare 密钥。
- 新网址确认前使用 `--candidate`，页面不允许收录，不加载统计，不携带旧站验证值。当前官网继续作为规范地址。可在本地用 `python3 Scripts/build_website.py --candidate --output "$(mktemp -d)/public"` 检查同一套输出。确认正式网址后再统一切换链接、规范地址、站长验证和统计域名，并取消候选模式。
- 按 [项目发布约定](../../AGENTS.md) 持锁操作，由 Cloudflare 统一发布新站。核对生产部署 ID、实际提交和页面内容，检查八语首页、深浅色截图、手势入口、完整原型和真实 404 响应。后台有其他任务或结果不明时先查清，禁止重发或改用直传覆盖。

## 迁移期间更新原站

原项目 `twinly-mac` 是直传项目，保留到新网址确认。以下命令在仓库外创建预览目录与内容可重复构建的 ZIP。指定的目录和 ZIP 都必须尚不存在。站长验证文件只含 Google Search Console 的 HTML 标签 `content` 值，保存在仓库外。不提交验证文件、回执或凭据。临时本地预览可省略验证文件参数，正式更新必须保留原验证方式。

```sh
work="$(mktemp -d)"
python3 Scripts/build_website.py --output "$work/public" --archive "$work/twinly.zip" \
  --verification-file "$TMPDIR/google-public-tag.txt" \
  --indexnow-key-file "$HOME/.config/twinly-website/twinly-mac.pages.dev.indexnow"
python3 -m http.server 8080 --bind 127.0.0.1 --directory "$work/public"
```

构建只选取公开文件，不递归复制仓库。失败时保留已有文件并停止，重新构建选新目录。持原站锁，推送并核实 GitHub 主分支，核对后台和线上版本，按同一 ZIP 检查与记录发布。控制台可上传 ZIP，Wrangler 只传与 ZIP 逐文件一致的 `public` 目录。不要上传仓库根目录、`dist` 或整个临时目录。上线后另核对原站验证标签与 GSC 站点地图状态。

### 通知搜索引擎

- 正式站使用单独生成的 32 位十六进制 [IndexNow 验证串](https://www.indexnow.org/documentation)。在仓库外保存，发布时只生成同名的根目录文本文件，文件正文仅包含验证串。不要将站长验证值、其他网站的验证串或任何服务的访问令牌用于此处。换机器时先安全迁移原文件，预览站和本地评审页不携带它。
- 构建与测试不发送通知。正式站验收后，确认验证文件不跳转、返回 200 且内容一致，再向 `https://api.indexnow.org/indexnow` 单次提交变更的规范网址。请求正文使用协议规定的 `host`、`key` 和 `urlList`，不含访客参数、演示、锚点或预览站地址。已受理的批次不要重复提交。IndexNow 不保证收录，也不能替代 Search Console 或确认 ChatGPT 已引用。

## 官网统计

[analytics.js](analytics.js) 只在正式域名的八语首页与两篇指南启用，共 24 个入口。首访同意前无 GA4 或 PVUV 请求。页脚可随时更改偏好。同意后 GA4 关闭广告功能并按完整页面计一次浏览，PVUV 始终采用无 Cookie 模式，页内锚点不另计 PV。浏览器阻止保存选择时，偏好只在当前页面有效。GSC 由公开验证标签接入，不需要访客脚本。

- 来自 ChatGPT 的链接可能携带 `?utm_source=chatgpt.com`。只有 `utm_source` 可使用脚本中列出的固定域名。普通推广标记限 1 至 64 个字母、数字、下划线或连字符。未知参数、重复键、任意带点的值、路径、邮箱和未知片段都不会启动统计。
- GA4 在初始化前用 [gtag set](https://developers.google.com/tag-platform/gtagjs/install) 配置去除参数与片段的页面地址，来源页只保留协议和主机。已知来源显式写入 `campaign_source`，没有媒介时使用 `referral`，无需伪造来源页。检查 GA4「流量获取」中的「会话来源 / 媒介」和着陆页，区分不同语言和文章。PVUV 自行解析通过筛选的地址及浏览器提供的来源，两套服务的来源分类可能不同。
- 可以在隔离环境分别检查无来源页、带来源页和带未知参数的访问。拦截第三方请求后核对首次浏览与后续点击的来源、媒介、地址和次数。未点击的搜索展示、拒绝统计的访问、修复前漏掉的访问均不能靠此报表推断。

| 动作 | 事件 | 附加维度 |
| --- | --- | --- |
| 跨语言切换 | `language_switch` | `target_language` |
| 外观切换、看大图 | `theme_switch`、`preview_open` | 无 |
| 从主页打开完整原型 | `demo_launch` | 无 |
| 首页示例复制、移动、冲突、重置 | `demo_copy`、`demo_move`、`demo_conflict`、`demo_reset` | 无 |
| 权限或安装说明进入视口 | `permissions_view`、`install_view` | 每次页面加载最多各一次 |
| 展开问答 | `faq_open` | `faq_topic` |
| 点击安装入口、展开构建命令 | `install_click`、`build_open` | 无 |
| 打开更新日志、点击下载 | `release_notes`、`download_click` | 下载只加版本号 `app_version` |
| 打开源码、打开指南 | `source_click`、`guide_click` | 无 |
| 打开站内操作指南或下一篇 | `article_click` | 无 |

自定义事件都有页面语言 `content_language`，不会发送文件名、键盘输入、路径或自由文本。来源、设备、滚动、停留、性能和出站等常规统计由各平台处理。浏览量与访客量会受同意比例、过滤机制和浏览器拦截影响。下载点击、安装指南点击都不能代表已完成下载或安装。验证时先用隔离浏览器拦截第三方请求检查事件，正式页面只作最少量的接收确认。

## 入口与素材

页面使用仓库的[应用图标](../../Resources/Twinly.svg)、[浅色截图](../../Docs/Twinly-Light.png)和[深色截图](../../Docs/Twinly-Dark.png)。`images/` 下四张 JPEG 取自离线原型，保留原图数据。对应的 Unsplash 来源为[日照雪山](https://images.unsplash.com/photo-1549880338-65ddcdfd017b)、[极光](https://images.unsplash.com/photo-1531366936337-7c912a4589a7)、[银河](https://images.unsplash.com/photo-1519681393784-d120267933ba)和[海浪](https://images.unsplash.com/photo-1518837695005-2083093ee35b)。

中文沿用原生窗口截图，其他七种语言使用 [离线原型](../Luma.html) 同一场景的 1320 × 800 浅色和深色 WebP 截图，存放于 `images/windows/`。这些图片与网页不参与原生应用构建。
