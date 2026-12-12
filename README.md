> [!IMPORTANT]
> **红笺墨语 · 个人自用修改版（非官方）**
>
> 本仓库由 [entyr233](https://github.com/entyr233) 基于 [cloudmantou 的红笺墨语开源项目](https://github.com/cloudmantou/mtsk-open-source) 修改，主要用于个人学习、研究和日常阅读。感谢原作者和所有贡献者的开源工作。
>
> **[下载修改版 IPA](https://github.com/entyr233/HJMY/releases/latest)** · [查看更新记录](https://github.com/entyr233/HJMY/releases) · [前往官方 App Store 页面](https://apps.apple.com/us/app/%E7%BA%A2%E7%AC%BA%E5%A2%A8%E8%AF%AD/id6768168121)

## 修改版主要变化

### 阅读体验

- 小说支持自定义上、下、左、右四向滑动操作，工具栏展开和收起时使用同一套设置。漫画单独设置侧滑返回。
- 可为所有书籍配置白天和夜间阅读方案，也可为单本书设置独立方案。
- 阅读器底栏增加文字标签，点击区域和滑动手势集中到「交互」面板。排版设置按正文、标题和页眉页脚分组，扩展行距调节范围。

### 书源管理

- 支持扫描二维码、粘贴链接或通过一键导入链接添加书源，导入前可预览和选择。
- 换源时可查看未命中的书源，长按书源可登录或打开原网页完成验证。
- 批量操作仅处理当前筛选结果中的选中项。启停和删除按书源 ID 执行，避免连带修改同网址的其他书源。

### 首页与设置

- 首页可显示「统计」入口，侧栏可直达 RSS 订阅，发现页可按分组快速定位书源。
- 重新整理书架、阅读、听书、搜索与存储设置，支持启动后继续上次阅读。

### 构建与修复

- 修复内置示例书籍无法阅读、长按选字开关未生效等问题。
- 在启动多设备实时同步前检查 CloudKit 权限，无法确认授权时停用该功能，避免反复闪退。
- 通过 GitHub Actions 自动构建 IPA 并发布到本仓库的 Releases。

## 安装与反馈

- 修改版提供未签名 IPA，需要自行签名安装。更新前请备份书源、书架和阅读进度。多个构建可能显示相同版本号，请按文件名末尾的提交号区分。
- 侧载签名可能不支持 CloudKit。未配置官方听书服务时，可使用系统语音或自行配置的语音服务。
- 本仓库不保证持续维护或各版本的稳定性。若问题仅在修改版出现，请在[本仓库对应的提交](https://github.com/entyr233/HJMY/commits/main/)下留言，附上版本号和复现步骤，避免给原作者增加排查负担。

---

## 原项目 README

以下为原作者的项目介绍。App Store 下载链接和本地构建命令均指向原项目。

<p align="center">
  <img src="mtsk/Assets.xcassets/AppIcon.appiconset/icon-60@3x.png" alt="红笺墨语应用图标" width="88">
</p>

<h1 align="center">红笺墨语</h1>

<p align="center">在 iPhone 和 iPad 上读小说、看漫画、听故事。</p>

<p align="center">
  <a href="https://apps.apple.com/us/app/%E7%BA%A2%E7%AC%BA%E5%A2%A8%E8%AF%AD/id6768168121"><img src="docs/images/app-store-zh-cn.svg" alt="在美区 App Store 下载红笺墨语" height="48"></a>
  <br>
  <a href="https://apps.apple.com/us/app/%E7%BA%A2%E7%AC%BA%E5%A2%A8%E8%AF%AD/id6768168121"><strong>已上架美区 App Store</strong></a> · 免费下载，提供 App 内购买
</p>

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

[GitHub 源码仓库](https://github.com/cloudmantou/mtsk-open-source) · [加入红笺墨语开发交流群（QQ）](https://qm.qq.com/q/izSWsOvSv0) · [开发者 X](https://x.com/cloud8813942671) · [墨点无痕的个人空间 · 哔哩哔哩](https://bili2233.cn/EQjJDx3)

### 本地构建

```sh
git clone https://github.com/cloudmantou/mtsk-open-source.git
cd mtsk-open-source
open mtsk.xcodeproj
```

在 Xcode 中选择 `mtsk` scheme 和 iOS 模拟器，等 Swift Package 依赖解析完成后按 ⌘R 运行。按 ⌘U 可运行单元测试。

公开源码可直接构建。官方模型需要维护者的本机服务配置，省略时该功能会提示服务不可用。贡献代码请提交 Pull Request，由维护者在本地审计后合并。详见[仓库维护说明](docs/REPOSITORY_MAINTENANCE.md)。

## 开源许可

项目自有代码采用 [GPL-3.0-only](LICENSE)。你可以修改和再分发，分发衍生版本时须按同一许可证提供对应源代码。

再分发时须保留[署名声明](NOTICE.md)，包括[原项目 GitHub 仓库](https://github.com/cloudmantou/mtsk-open-source)和[开发者 X 主页](https://x.com/cloud8813942671)。第三方组件继续适用各自的许可证，请一并保留相应声明。
