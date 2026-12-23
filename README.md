> [!IMPORTANT]
> **红笺墨语 · 个人自用修改版（非官方）**
>
> 本仓库由 [entyr233](https://github.com/entyr233) 基于 [cloudmantou 的红笺墨语开源项目](https://github.com/cloudmantou/mtsk-open-source) 修改，主要用于个人学习、研究和日常阅读。感谢原作者和所有贡献者的开源工作。
>
> **[下载修改版 IPA](https://github.com/entyr233/HJMY/releases/latest)** · [查看更新记录](https://github.com/entyr233/HJMY/releases) · [问题反馈 / 功能请求](https://github.com/entyr233/HJMY/issues) · [前往官方 App Store 页面](https://apps.apple.com/us/app/%E7%BA%A2%E7%AC%BA%E5%A2%A8%E8%AF%AD/id6768168121)

## 协作开发

第一次参与请先读[协作开发指南](CONTRIBUTING.md)。认领任务后，先查[模块职责与依赖关系](docs/模块职责与依赖关系.md)和[公共组件与服务复用清单](docs/公共组件与服务复用清单.md)，与其他开发者确认共享接口和文件分工。使用 AI 辅助开发时请先读 [AGENTS.md](AGENTS.md)，提交时按 PR 模板记录影响范围和验证结果。

- [整体架构](docs/App整体架构与开发规范.md) · [原生 UI 与动画](docs/iOS原生UI与动画开发规范.md) · [阅读器模块化](docs/阅读器模块化实施方案.md) · [主题开发](docs/主题架构与开发规范.md)
- [重构计划](docs/全项目模块化重构计划.md) · [回归验证](docs/测试与回归验证规范.md) · [PR 模板](.github/pull_request_template.md)

## 修改版主要变化

> 早期部分改进（如书源二维码/链接导入、换源验证、CloudKit 权限保护、首页统计入口等）已合入上游原项目，以下仅列出当前修改版相对上游的新增与定制内容。

### 排版、外观与预设

- **统一排版编辑与实时预览**：将正文、标题和页眉页脚等设置整合到统一编辑界面并提供实时预览，支持页眉页脚相对安全区定位以及正文上下负边距调节与参考线，滚动模式下同步显示页眉页脚信息。
- **排版预设库与分享试用**：支持保存、管理与快速切换多套排版方案，并支持导入外部排版预设进行试用。
- **全局昼夜方案与单书覆盖**：支持全局白天/夜间阅读方案与单书独立覆盖，隔离 PDF/EPUB 原版样式，删除自定义背景前提供保护；阅读器内 TXT/EPUB 导出及模态弹窗自动跟随当前日夜模式。

### 交互、选字与目录

- **交互面板重构与手势悬浮提示**：重构「交互」设置页，支持直接配置四向滑动菜单并统一在线/本地设置，进入子页后可一键返回交互面板；正文四向手势与底部上滑退出接入顶部悬浮胶囊提示（支持震动反馈与回拉取消，可按需开关）。
- **可定制横向滑动选字栏**：长按选字工具栏改为单行横向连续滑动，新增「净化」（快速创建/编辑净化替换规则）与「搜索」（全书检索选中词），共 9 项内置功能支持单项开关、拖动排序与实时预览，在线与本地阅读共用配置。
- **目录全屏右滑返回**：在线与本地小说目录页支持全屏任意位置向右跟手滑动直达正文并自动收起工具栏；书签与笔记列表支持左滑删除。

### 本地阅读、模式识别与听书

- **本地 TXT / EPUB 增强**：支持正文净化/替换规则、精确定位书签（含手势添加/移除与目录左滑删除）以及本地阅读时长统计。
- **阅读模式自动识别与手动覆盖**：根据正文内容自动识别文本、漫画、音频等阅读模式，并在书籍详情页支持手动指定单书阅读模式。
- **听书服务兼容降级**：未配置官方听书服务时，自动降级至自定义语音服务或系统语音，避免功能不可用或启动异常。

### 阅读统计、备份与同步

- **个人阅读报告与足迹优化**：重绘阅读统计页面（支持近 7 天 / 近 30 天切换、每日趋势与按方式/书籍分布），合并同书排行，补充漫画与本地阅读记录并避免听书重复计时，同时精简阅读足迹视图。
- **WebDAV 与备份兼容增强**：完善坚果云等 WebDAV 目录解析、自动建目录、错误提示及按服务器与账号隔离凭据；增强 `.mtskbackup` 外部导入与旧版备份恢复兼容，并将全局昼夜外观、点击区域、选字栏和手势提示等设置纳入备份与恢复。
- **界面控件统一**：统一全应用多处分段切换控件的样式与交互。

### 构建与发布

- 通过 GitHub Actions 在打包前自动运行 `mtskTests` 单元测试，按提交自动生成递增构建号，打包未签名 `SelfSigned` IPA（工作流支持按需移除桌面小组件以生成 `-no-widgets` 变体）并发布带中英文更新说明的 GitHub Releases。

## 安装与反馈

- **自签与商店版共存须修改包名**：修改版默认使用与 App Store 官方版相同的包名（Bundle ID：`com.mantou.mtsk`，小组件：`com.mantou.mtsk.widgets`）。如需与商店版共存，自签安装前**务必在签名工具中修改包名**，否则会与商店版冲突或覆盖，无法同时安装。
- **安装包与更新**：本仓库 Releases 提供未签名 IPA，需要自行签名安装（使用免费个人账号侧载时，若签名工具不支持扩展或受 App ID 数量限制，可移除 `PlugIns` 或选择文件名带 `-no-widgets` 的构建）。更新前请先备份书源、书架和阅读进度，版本可按文件名中的构建号与提交号区分。
- **侧载限制**：侧载签名通常不支持 CloudKit 多设备同步；未配置官方听书服务时，可使用自定义语音服务或系统语音。
- **问题反馈与功能请求**：本仓库不保证持续维护或各版本稳定性。无论是仅在修改版出现的问题，还是新功能建议与功能请求，均请提交到[本仓库的 Issues](https://github.com/entyr233/HJMY/issues)；反馈问题时请附上 App 版本、构建号/提交号和复现步骤，避免给原作者增加排查负担。

---

## 原项目 README

以下为原作者的项目介绍。App Store 下载链接和本地构建命令均指向原项目。

<p align="center">
  <img src="mtsk/Assets.xcassets/AppIcon.appiconset/icon-60@3x.png" alt="红笺墨语应用图标" width="88">
</p>

<h1 align="center">红笺墨语</h1>

<p align="center">在 iPhone 和 iPad 上读小说、看漫画、听故事。</p>

<p align="center">
  <a href="docs/images/iphone/reader.png"><img src="docs/images/iphone/reader.png" width="31%" alt="iPhone 上的羊皮纸阅读主题，《旧书店的灯》正文"></a>
  <a href="docs/images/iphone/comic.png"><img src="docs/images/iphone/comic.png" width="31%" alt="在 iPhone 上阅读内置漫画《红笺小日记》"></a>
  <a href="docs/images/iphone/read-aloud.png"><img src="docs/images/iphone/read-aloud.png" width="31%" alt="在 iPhone 上听《山海旧信》，当前朗读句子随进度高亮"></a>
</p>

## 从书架开始

从「文件」导入 EPUB、TXT 或 PDF，就能离线阅读。也可以导入自己的书源规则，把在线书籍放进同一个书架。第一次打开时，可以先读内置的原创小说和漫画。

<p align="center">
  <a href="docs/images/iphone/bookshelf.png"><img src="docs/images/iphone/bookshelf.png" width="31%" alt="书架中的本地书籍和阅读进度"></a>
  <a href="docs/images/iphone/typesetting-themes.png"><img src="docs/images/iphone/typesetting-themes.png" width="31%" alt="阅读设置中的字号、字重和纸张主题"></a>
  <a href="docs/images/iphone/night-mode.png"><img src="docs/images/iphone/night-mode.png" width="31%" alt="《旧书店的灯》的深色夜间阅读界面"></a>
</p>

- **阅读** · 调整字体、行距、页边距和翻页方式。白天用喜欢的纸张底色，晚上切换深色主题。
- **听书** · 用系统语音朗读，跟着高亮文字逐句听。调整语速、设置定时停止，锁屏后也能继续播放。
- **Pro 终身版** · 导入自己的字体和阅读背景，给对白着色，或为旁白和不同角色分别选择音色。

<details>
<summary><strong>查看 iPad 阅读和听书界面</strong></summary>

<p align="center">
  <a href="docs/images/ipad/reader.png"><img src="docs/images/ipad/reader.png" width="48%" alt="iPad 上的护眼绿阅读主题"></a>
  <a href="docs/images/ipad/read-aloud.png"><img src="docs/images/ipad/read-aloud.png" width="48%" alt="iPad 上的听书界面与逐句高亮"></a>
</p>

</details>

## 开发与交流

**协作开发** 请先阅读[贡献指南](CONTRIBUTING.md)，按[应用架构与开发规范](docs/App整体架构与开发规范.md)定位模块，查阅[公共组件与服务复用清单](docs/公共组件与服务复用清单.md)。使用 AI 辅助开发时请先读 [AGENTS.md](AGENTS.md)，提交变更时按 [PR 模板](.github/pull_request_template.md)记录影响范围和验证结果。

[GitHub 源码仓库](https://github.com/cloudmantou/mtsk-open-source) · [加入红笺墨语交流群（QQ）](https://qm.qq.com/q/jjXsObH9du) · [开发者 X](https://x.com/cloud8813942671) · [墨点无痕的个人空间 · 哔哩哔哩](https://bili2233.cn/EQjJDx3)

### 本地构建

```sh
git clone https://github.com/cloudmantou/mtsk-open-source.git
cd mtsk-open-source
open mtsk.xcodeproj
```

在 Xcode 中选择 `mtsk` scheme 和 iOS 模拟器，等 Swift Package 依赖解析完成后按 ⌘R 运行。按 ⌘U 可运行单元测试。

公开源码可直接构建。官方模型需要维护者的本机服务配置，省略时该功能会提示服务不可用。贡献代码请提交 Pull Request，由 `cloudmantou` 或 `entyr233` 合并到 `main`，本地审计为可选。详见[仓库维护说明](docs/REPOSITORY_MAINTENANCE.md)。

## 开源许可

项目自有代码采用 [GPL-3.0-only](LICENSE)。你可以修改和再分发，分发衍生版本时须按同一许可证提供对应源代码。

再分发时须保留[署名声明](NOTICE.md)，包括[原项目 GitHub 仓库](https://github.com/cloudmantou/mtsk-open-source)和[开发者 X 主页](https://x.com/cloud8813942671)。第三方组件继续适用各自的许可证，请一并保留相应声明。
