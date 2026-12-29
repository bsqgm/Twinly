# Twinly 签名、更新与分发

## 本机签名与重装授权

在同一台 Mac 和同一用户下，macOS 通过应用的代码签名身份识别新旧版本。Twinly 保持应用标识 `io.github.bsqgm.Twinly` 和可执行文件名 `Twinly` 不变。临时签名只对应一次构建，重新编译可能再次询问桌面、文稿、下载、移动磁盘或网络卷的权限。仅保留应用名称和标识无法解决这个问题。详见 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)。

自己使用的 Mac 可先在 Xcode 的账户设置中选择自己的团队，管理证书并准备 Apple Development 证书。[个人团队](https://developer.apple.com/help/account/basics/about-your-developer-account)可用于本机开发，正式分发需要另行准备 Developer ID。以下命令只需在这台 Mac 的仓库中执行一次。

```sh
python3 -B Scripts/signing.py --remember
```

- 如果只有一个有效的 Apple Development 身份，命令将其公开指纹保存在仓库外的 `~/.config/twinly/signing-identity`。多个身份时先在本机用 `security find-identity -v -p codesigning` 确认对应指纹，再执行 `python3 -B Scripts/signing.py --remember 指纹`。不要分享输出、导出私钥或提交配置。已存在的文件不会被覆盖。
- 后续按[源码构建步骤](../README.md#从源码构建)操作即可。证书不可用时停止，不会悄悄改为临时签名。需要换证时在本机检查并更新指纹。也可为单次构建指定 `TWINLY_SIGN_IDENTITY`。没有登记且未指定身份时，普通源码构建仍可使用临时签名，应用内安装功能关闭。
- 打包前会与 `/Applications/Twinly.app`、`~/Applications/Twinly.app` 或本地预览 `dist/Twinly.app` 中的旧版做双向指定要求检查。旧版在其他位置时，令 `TWINLY_PREVIOUS_APP` 指向它。新旧稳定签名不兼容时停止。单独核对可执行 `python3 -B Scripts/signing.py 新版应用路径 --previous 旧版应用路径`。脚本不会替换应用或改动用户数据。
- 首次从临时签名切换到稳定签名、开发版切换到正式版、重置系统隐私设置或换用户时，系统仍可能要求授权。尽量保留相同安装位置，正常退出后只更新应用。不要清理偏好、重置隐私数据库或扩大文件访问范围来替代签名。
- 更新后若「辅助功能」里已允许 Twinly，桌面双击仍在等待授权，按[当前应用的授权恢复步骤](Guide.md#双击桌面文件夹仍然打开-finder)核对。验收时要确认当前进程显示「已连接 Finder」，并实际双击测试桌面上的普通文件夹。
- 在 Mac 验收时，用独立测试用户和本轮创建的空测试目录，先打开一次受保护位置并同意访问。用同一身份签出的下一构建在相同位置更新，再重装相同版本，分别重新打开该测试目录。核对系统没有重复要求授权，原有拒绝选择也继续生效。脚本的签名检查无法代替这一步。

## 更新模式

| 入口 | 使用的签名 | 能力 |
| --- | --- | --- |
| `bash Scripts/package.sh` | 本机固定身份或临时签名 | 默认每天检查 `/latest.json`，也可手动检查，需自行下载安装 |
| `bash Scripts/package.sh --with-updates` | 固定身份和 Sparkle 公钥 | 开发验证，使用正式更新源，未公证，不得公开分发 |
| `bash Scripts/package.sh --release` | Developer ID Application、Apple 公证和 Sparkle 公钥 | 构建正式 DMG，不直接发布 |
| `swift test` | SwiftPM 按锁定的校验值获取框架 | 测试不启动安装器，不申请文件夹访问权限 |

**无 Sparkle 公钥的新版构建**默认开启自动检查。启动约 20 秒后首次判断是否到期，之后每小时判断一次。登录时在后台启动则等应用首次激活后再调度。距上次成功检查满 24 小时或从未成功时才自动请求。手动和自动检查共用上次成功时间，网络或解析失败不推进时间。只有本机构建号已知且官网构建号更高时才自动提醒。跳过的构建号与开关、检查时间一起保存在本机，「稍后提醒」只影响本次运行。手动检查始终反馈结果，详见[软件更新与重装](Guide.md#软件更新与重装)。

**官网版本摘要** `/latest.json` 最多 1024 字节。优先使用通过验签的正式版 `version` 和 `build`。没有正式版时，使用手动安装版的这两个字段并附加 `"channel":"manual"`。仅当两份清单都为空时返回 `null`。摘要不含下载地址、命令或安装路径，客户端只打开内置的对应语言官网页面。仅有手动安装版或没有任何版本时，不生成 `appcast.xml`。

**配置了更新签名的构建**使用 Sparkle 2.11，二进制和校验值来自 [Package.swift](../Package.swift)。构建时嵌入框架和许可说明，逐层签名辅助工具。安装前验证版本清单、包标识和镜像签名。选择自动检查后约每天一次，自动下载并在退出时安装默认关闭。文件任务执行时，更新器重启回调和应用退出回调都会拦截。正常退出仍遵守窗口恢复偏好。

## 官网手动安装版

[0.3.3 手动安装版](https://github.com/bsqgm/Twinly/releases/tag/v0.3.3-preview.1)来自[构建提交](https://github.com/bsqgm/Twinly/commit/f11a84bdc97d3fbde93e3b122a9396b67de0567b)，构建号为 8。它使用临时签名，未经 Apple 公证，用户自行[下载、核验和安装](Guide.md#下载与安装)。此包及更早的手动安装版只支持手动检查。旧客户端会忽略新增的 `channel` 字段，仍可通过「检查更新…」发现更高构建号，点「查看更新日志」前往官网。

`Twinly-0.3.3-universal.dmg` 的 SHA-256 为 `104fdccdbcd8332b15c34313752a82f8ecf133a334b21ab0181a856701c70e5f`。

GitHub 保留以下历史安装包和校验文件。

| 手动安装版 | 构建号 | 构建提交 |
| --- | --- | --- |
| [0.3.2](https://github.com/bsqgm/Twinly/releases/tag/v0.3.2-preview.1) | 7 | [`5633c18`](https://github.com/bsqgm/Twinly/commit/5633c186e76e98e0790430749984a3f4878390bf) |
| [0.3.1](https://github.com/bsqgm/Twinly/releases/tag/v0.3.1-preview.1) | 6 | [`51a77ea`](https://github.com/bsqgm/Twinly/commit/51a77ea17be8f914acc471c06b6cb293fd38fe6c) |
| [0.3.0](https://github.com/bsqgm/Twinly/releases/tag/v0.3.0-preview.1) | 5 | [`3d8fc49`](https://github.com/bsqgm/Twinly/commit/3d8fc497eda9c46056ad6a498370e451a1d46c14) |

### 发布与核验

1. 从已推送的干净提交在独立工作树执行 `bash Scripts/package.sh`，保留镜像和校验文件。核对镜像内应用的签名类型、版本、构建号、最低系统及双架构。若本机已配置开发身份，确认实际签名类型符合本次分发说明后再继续。
2. 核实没有同名标签、草稿或已发布的附件。将标签 `v0.3.3-preview.1` 指向实际构建提交，在 GitHub 标记为预发布，只上传 `Twinly-0.3.3-universal.dmg` 与 `Twinly-0.3.3-universal.dmg.sha256`。重新构建时使用新序号，不覆盖已公开的文件。若上传中断，先核对远端状态。
3. 用匿名访问下载这两个附件，核对镜像大小、SHA-256 和校验文件。核对通过后，在 [manual-download.json](../Prototype/Website/manual-download.json) 填写 `version`、`build`、`minimum`、`length`（字节数）、`sha256`、`date`、`preview`（预发布序号）和 `commit`（构建提交的完整 SHA）。按[官网流程](../Prototype/Website/README.md#下载与更新源)重新生成评审页、验收下载并发布。

预发布不占用正式标签 `v0.3.3`，不写入 `releases.json`，不进入 Sparkle 更新源。要让旧客户端发现新版，需递增应用的整数构建号，仅改变预发布序号不会触发提醒。清空手动下载记录时写入 `{}`。正式版和手动安装版的 DMG 文件名可能相同，应在各自的独立工作树构建。

## 首次准备正式发布

以下操作仅在已决定打包或发布时由维护者手动执行。日常修改和网站发布不会自动执行。准备 Mac、Xcode 和命令行工具、Python 3、Node.js 18 以上版本、GitHub CLI，以及有发布权限的仓库身份。

1. 在钥匙串中保留同一团队的 Developer ID Application 证书。单独配置 `TWINLY_SIGN_IDENTITY` 和已保存的 `TWINLY_NOTARY_PROFILE` 配置名称。凭据通过 Apple 的钥匙串工具管理，详见 [Apple 公证流程](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。不要把凭据写入仓库、命令历史或网站。
2. 按 [Sparkle 签名说明](https://sparkle-project.org/documentation/)为 Twinly 一次性准备并妥善备份 Ed25519 密钥。钥匙串账户固定为 `io.github.bsqgm.Twinly`，与其他产品隔离。先执行 `work="$(mktemp -d)"`，再执行 `python3 -B Scripts/sparkle_tools.py "$work/Sparkle"` 解压已核对的工具。首次创建使用 `"$work/Sparkle/bin/generate_keys" --account io.github.bsqgm.Twinly`。此后添加 `-p` 仅核对公钥。应用和网站只需要公开密钥。清单强制验签且不允许过期后降级，密钥丢失会影响已有安装的更新。
3. 在 `Resources/Info.plist` 递增显示版本和整数构建号，并在 `Docs/Releases/版本号.json` 中填写八种语言的纯文本说明。先完成源码和网站验证，按项目约定持锁推送主分支。发布时只接受与 GitHub 主分支相同的干净提交。旧网站的规范域名保持不变。

## 人工发布与恢复

获得打包和正式发布授权后，可在本机运行以下命令。`--build` 执行原生测试、双架构构建、公证及装订。`--publish` 创建 GitHub Release。两者都省略时只检查已存在的正式包、签名和更新清单。

```sh
python3 -B Scripts/publish_release.py --build --publish
```

- 版本和 SHA-256 文件有同名目标时停止。有历史版本时，发布前还会匿名下载上一正式版，核对大小与摘要，只读挂载并做新旧应用签名的双向检查。发布只上传对应 DMG 和校验文件，不上传截图、其他目录或密钥。脚本拒绝已有标签、签名团队或更新公钥变更、构建号倒退、来源提交不符、签名或公证无效的包。
- 确认标签与 SHA 后，脚本匿名重新下载比对，并在本地更新 `Prototype/Website/releases.json` 与中文评审页。官网优先展示通过签名校验的正式版。正式版下载地址、更新日志、`latest.json` 中的版本和签名的 `appcast.xml` 由这份清单生成。更新清单已签名，修改任何文案都需重新签名。
- 发布结果不明时先检查 GitHub 的标签、草稿、正式版本和附件，不要重复上传。若已发布成功且工作树仍是对应提交，在原机保留原包并使用 `python3 -B Scripts/publish_release.py --sync` 恢复发布清单。若主分支已变化，先核对并整合变化，禁止强行覆盖。
- 按[官网发布说明](../Prototype/Website/README.md)验证并推送清单，分别持锁检查两站。正式上线后核对正式站的版本摘要、更新源、历史链接和真实下载。最后用一份此前已签名的正式版验证跳过、手动检查、更新重启及文件夹权限。不要把 GitHub 上传成功当成官网和客户端已更新。

## 本地回归

```sh
swift test
python3 Scripts/sync_prototype.py
python3 -B Scripts/test_signing.py
python3 -B Scripts/test_release.py
python3 -B Scripts/test_website.py
python3 -B Scripts/build_website.py
node Scripts/test_analytics.mjs
```

这些检查不打包、不发布、不修改系统权限。真实签名、公证、安装与权限继承仍需在 Mac 上另行验收。
