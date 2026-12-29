<p align="center">
  <img src="Sources/Twinly/Twinly.png" width="92" height="92" alt="Twinly 应用图标">
</p>

<h1 align="center">Twinly</h1>

<p align="center"><strong>为用惯 Windows 资源管理器的人设计的 Mac 双栏文件管理器</strong></p>
<p align="center">回车打开文件，F2 改名，⌘X 剪切，双击标题栏最大化。</p>

<p align="center">
  <a href="https://twinly-mac.pages.dev/">官网</a> ·
  <a href="https://twinly-mac.pages.dev/demo/?lang=zh-Hans&amp;example=photos">在线体验</a> ·
  <a href="#安装">下载与安装</a> ·
  <a href="#操作速查">操作速查</a> ·
  <a href="Docs/Guide.md">使用指南</a> ·
  <a href="Prototype/README.md">离线体验</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Twinly-Dark.png">
  <img src="Docs/Twinly-Light.png" alt="Twinly 双栏窗口，左侧浏览设计项目，右侧按缩略图挑选风景照片" width="100%">
</picture>

**左边打开项目，右边挑照片。** 选中照片后按空格预览，用方向键切换。找到合适的那张，按 ⌘W 收起预览，再按 F5 就能把它复制到左边的项目文件夹。原图留在右边。

## 从 Windows 换到 Mac

在 Twinly 里，回车打开文件，F2 改名。Finder 仍然用 ⌘O 打开、回车改名。[对照两款应用的快捷键](https://twinly-mac.pages.dev/guides/windows-to-mac/)，也可以跟着[双栏整理照片的例子](https://twinly-mac.pages.dev/guides/dual-pane/)试试复制和移动遇到同名文件时的区别。

- **在当前文件夹新建文件。** 右键点空白处，选「新建文件」或「从模板新建」。可以直接建 Word、Excel、PowerPoint 文档，也能[导入自己的合同或周报模板](Docs/Guide.md#新建文件和模板)。
- **改名时保留扩展名。** 选中 `报告.pdf` 后按 F2，默认只选中「报告」。也可以选中后稍等一下，再点文件名。
- **直接粘贴路径。** 双击地址栏或按 F4，粘贴目录路径就能跳转。粘贴文件路径会打开所在目录并选中文件。单击当前目录名即可复制路径。
- **查看文件夹大小。** 从 0.3.3 起，Twinly 和[在线体验](https://twinly-mac.pages.dev/demo/?lang=zh-Hans&example=photos)默认显示子文件夹大小。点「更多操作」里 ∑ 所在的行，可[关闭或重新开启当前目录的统计](Docs/Guide.md#文件夹大小)。
- **在项目目录打开 Tabby。** 点一下项目所在的栏，按 ⌥⌘T 或点工具栏的终端按钮。默认优先使用 Tabby，未安装时使用系统「终端」。点旁边的箭头可临时用 VS Code、Cursor 等应用打开该目录。
- **双击标题栏最大化。** 窗口铺满可用桌面，菜单栏和程序坞仍可用。再双击一次，回到原来的大小和位置。
- **下次打开，接着上次整理。** 左栏用列表看文稿，右栏用大图标挑照片。Twinly 会分别记住每个标签页的目录、视图、排序和图标大小，重新启动时恢复窗口布局。

还可以按空格快速预览文件，用 Finder 颜色标签标记项目，或按 ⇧⌘F 打开筛选面板，在子文件夹中按类型、大小和修改时间查找文件。

## 操作速查

熟悉的 Ctrl+X、Ctrl+C、Ctrl+V，在 Twinly 里把 Ctrl 换成 ⌘（Command）即可。⌥ 是 Option，⇧ 是 Shift，⌫ 是退格键。

| 想做什么 | Twinly 默认操作 |
| --- | --- |
| 新建文件 / 文件夹 | ⌥⌘N 新建文件，⇧⌘N 或 F7 新建文件夹。回车确认，Esc 取消 |
| 打开 / 重命名 | <kbd>回车</kbd> 打开，<kbd>F2</kbd> 改名，<kbd>Esc</kbd> 取消改名 |
| 修改别名 | 点收藏项、颜色标签或标签页，按 <kbd>F2</kbd>，只改 Twinly 里的显示名称。清空后确认可恢复默认名称 |
| 给收藏分组改名 | 点分组名称后按 <kbd>F2</kbd>。分组名称不能为空或重复 |
| 剪切 / 复制 / 粘贴 | ⌘X / ⌘C / ⌘V。在 Twinly 中剪切后，粘贴时才移动文件 |
| 前进 / 后退 | ⌥→ / ⌥←、鼠标侧键，或在文件区用触控板双指左右滑动 |
| 返回上级文件夹 | 在文件区用触控板双指向内捏合、双击空白处，或按 ⌘↑、⌫ |
| 进入文件夹 | 双指向外张开进入选中的文件夹。没有选中项目时，进入指针下的文件夹 |
| 输入路径 | 双击地址栏、按 <kbd>F4</kbd> 或 ⌘L |
| [在终端中打开当前文件夹](Docs/Guide.md#在终端或其他应用中打开文件夹) | ⌥⌘T 使用当前栏的地址。右键点子文件夹可直接在该文件夹启动终端 |
| 在两栏间整理文件 | <kbd>Tab</kbd> 切换当前栏，<kbd>F5</kbd> 复制到另一栏，<kbd>F6</kbd> 移动到另一栏 |
| 切换视图 | ⌘1 列表，⌘2 图标，⌘3 分栏 |
| 管理标签页 | ⌘T 新建，⌘W 关闭，⇧⌘T 恢复。预览打开时 ⌘W 只关预览 |

[别名和分组名](Docs/Guide.md#别名和收藏分组)也能像文件名一样原地编辑。右键菜单会显示当前快捷键，改绑后提示也会更新。分栏视图中，右键点上级列的项目，收起菜单后按 F2 就能改它的名称。

> **刷新用 ⌘R。** 双栏下按 F5 会复制文件。部分 Mac 键盘需要同时按住 Fn。

点左下角的键盘图标，选「触控板手势」，可以为上面四个导航操作更换或关闭双指手势。点同一行右侧的键帽或「未设置」可单独改键。[查看手势与快捷键设置](Docs/Guide.md#自定义快捷键)

## 安装

[从官网下载 Twinly](https://twinly-mac.pages.dev/#install) · [GitHub 上的 0.3.3 手动安装版](https://github.com/bsqgm/Twinly/releases/tag/v0.3.3-preview.1)

Twinly 0.3.3（构建号 8）支持 **macOS 13 及以上版本**。Apple 芯片和 Intel 电脑使用同一个 DMG，无需安装 Xcode。此手动安装版使用临时签名，**未经 Apple 公证**。

1. 下载 `Twinly-0.3.3-universal.dmg`，按[使用指南](Docs/Guide.md#下载与安装)核对官网列出的 SHA-256。结果不符时请勿打开。
2. 如果已在使用 Twinly，等文件操作完成后按 ⌘Q 退出。打开 DMG，把 **Twinly** 拖到「应用程序」，再从那里启动。
3. 如果 macOS 提示无法验证开发者，请先核实来源并阅读 [Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。遇到损坏或恶意软件警告时，请停止安装。

已发布的 0.3.3 及更早手动安装版只支持手动检查。点「Twinly → 检查更新…」也能发现官网提供的新版手动安装包，再点「查看更新日志」前往官网，按上面的步骤更新。详见[软件更新与重装](Docs/Guide.md#软件更新与重装)。

### 从源码构建

首次从源码安装前，建议[选定固定的开发签名](Docs/Release.md#本机签名与重装授权)。后续在同一台 Mac、同一用户下重复安装时，macOS 通常能识别签名身份兼容的版本。

在安装了 Xcode 和命令行工具的 Mac 上打开终端，运行以下命令。

```sh
git clone https://github.com/bsqgm/Twinly.git &&
cd Twinly &&
bash Scripts/package.sh &&
open dist/Twinly-0.3.3-universal.dmg
```

本地构建完成后同样将 **Twinly** 拖到「应用程序」并从那里启动。没有配置开发证书时默认使用临时签名，未经 Apple 公证。重新编译临时签名版或更换签名身份时，系统可能再次询问文件夹权限。

按以上步骤构建的应用和新版手动安装版默认每天检查官网，发现新版本会提醒你下载 DMG 手动安装。可在「设置 → 软件更新」关闭自动检查。带更新签名的版本使用 [Sparkle 2](https://sparkle-project.org/) 检查并安装更新。详见[发布说明](Docs/Release.md)。

只想看看操作方式，可以先试用[离线交互原型](Prototype/README.md)。原型使用示例文件，原生应用会操作真实文件。

## 界面语言

支持简体中文、英语、西班牙语、阿拉伯语、印地语、俄语、法语和葡萄牙语。第一次打开时按系统语言偏好依次匹配，未匹配时使用英语。在「Twinly 设置 → 系统与窗口 → 界面语言」选好语言后，退出并重新打开 Twinly。语言设置只影响 Twinly 的界面，系统授权弹窗和 Finder 的「服务」菜单由 macOS 选择语言。

切换语言不会改动文件名、自定义模板或快捷键。应用内文字和快捷键目录共用 [多语言词表](Sources/Twinly/Localization/Messages.json)，对应的系统授权说明放在各语言的 `.lproj` 文件夹中。原生应用和离线原型均不加载官网的统计代码。

官网使用相同的八种语言，可在顶部切换。了解[文件与系统权限](https://twinly-mac.pages.dev/#permissions)、[隐私与常见问题](https://twinly-mac.pages.dev/#faq)或查看[网站构建、收录和统计说明](Prototype/Website/README.md)。

## 第一次使用

首次打开时，左栏是「个人」，右栏是「文稿」。点左下角的齿轮可打开设置，调整窗口恢复或选择是否启用桌面文件夹双击、默认文件查看器和登录启动。日常整理文件无需启用这些系统选项。

想直接双击桌面文件夹进入 Twinly，请单独开启「双击桌面文件夹时使用 Twinly」，允许辅助功能并确认「已连接 Finder」。从 0.3.2 起无需单独允许输入监控，首次访问桌面时可能需要允许文件夹访问。系统已允许但更新后仍打开 Finder 时，参见[重新核对当前版本的授权](Docs/Guide.md#双击桌面文件夹仍然打开-finder)。

- **拖到地址栏只定位，拖到另一栏的文件区默认复制。** 在 Twinly 内拖动时，按住 Shift 松手可移动文件。
- **遇到同名文件不会覆盖。** 复制会自动取副本名，移动或改名会跳过冲突项并提示。删除需确认，文件会进入系统废纸篓。
- **窗口记录保存在本机。** 关闭窗口恢复会清除这份记录，固定标签页仍会保留。搜索内容、文件选择和撤销历史不会随窗口恢复。

[查看完整使用指南](Docs/Guide.md) · [系统集成检查](Docs/SystemIntegration.md) · [查看浅色界面](Docs/Twinly-Light.png) · [查看深色界面](Docs/Twinly-Dark.png)

## 本地开发

在仓库根目录运行 `swift run Twinly` 启动原生应用，运行 `swift test -j 3` 执行测试。原生应用只从 `Sources/Twinly` 构建。修改交互时请同步[离线原型](Prototype/README.md)，并运行 `python3 Scripts/sync_prototype.py` 检查。

[macOS 工作流](.github/workflows/macos.yml) 仅支持手动触发，默认只运行验证和测试。
