# Twinly 官网设计稿

保留仓库的目录结构，用浏览器打开 [index.html](index.html) 即可评审。页面不需要构建，未配置域名或部署。网页、演示图片和应用截图都不参与原生版构建。

## 首页怎么讲 Twinly

- **换了 Mac，习惯不用换。** 首屏面向熟悉 Windows 资源管理器的人，直接展示 Mac 上的双栏窗口。背景取自窗口里的风景照片，浅色用日照雪山，深色用银河。点击窗口可以放大。
- **先试一次整理。** 在右栏点选照片，再点「复制」或「移动」，也可以在演示区里按 F5 或 F6。重复复制会生成副本名，移动时遇到同名照片则保留两边的文件。所有变化只在页面内生效，点「重置」可重新体验。
- **再看日常使用。** 快捷键速查和常见问题解释改名、输入路径、从模板新建和访达设置。小屏保留两栏并排，照片改成单列，操作按钮移到演示下方。

## 入口与素材

「在线体验」打开仓库里的 [离线交互原型](../Luma.html)，仅使用示例文件。主页的「安装指南」说明源码构建条件，链接到 [GitHub 安装步骤](https://github.com/bsqgm/Twinly#安装)。正式上线前需确认安装包的公开地址和签名状态，并检查页面的 `noindex` 设置。

页面使用仓库的[应用图标](../../Resources/Twinly.svg)、[浅色截图](../../Docs/Twinly-Light.png)和[深色截图](../../Docs/Twinly-Dark.png)。`images/` 下四张 JPEG 取自离线原型，保留原图数据。对应的 Unsplash 来源为[日照雪山](https://images.unsplash.com/photo-1549880338-65ddcdfd017b)、[极光](https://images.unsplash.com/photo-1531366936337-7c912a4589a7)、[银河](https://images.unsplash.com/photo-1519681393784-d120267933ba)和[海浪](https://images.unsplash.com/photo-1518837695005-2083093ee35b)。
