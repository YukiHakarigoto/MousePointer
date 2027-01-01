<p align="center">
  <img src="Windows/src/MousePointer.Windows/Assets/AppIcon.png" width="104" alt="鼠标指针">
</p>
<h1 align="center">鼠标指针</h1>
<p align="center"><a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">雪谋酱</a>第一次做开源项目，还请大家指导和照顾，谢谢大家喵❤️</p>
<p align="center">为 macOS 和 Windows 制作、管理和应用鼠标指针。</p>
<p align="center">
  <strong><a target="_blank" rel="noopener noreferrer" href="https://store.steampowered.com/app/4855690/">在 Steam 免费获取</a></strong>
  · <a target="_blank" rel="noopener noreferrer" href="https://github.com/YukiHakarigoto/MousePointer/releases">GitHub Releases</a>
</p>

<div align="center">

简体中文 · <a href="README.en.md" target="_blank" rel="noopener noreferrer">English</a>

</div>

导入已有的 `.cur` 或 `.ani`，也可以从一张图开始。调整点击位置和动画节奏，预览不同状态，再把整套鼠标指针应用到系统。保存为 `.poi` 后，可以换一台电脑继续编辑。

![鼠标指针 · macOS](docs/images/screenshot_2_schinese.png)

## 下载

想直接订阅和分享创意工坊作品，请在 <a href="https://store.steampowered.com/app/4855690/" target="_blank" rel="noopener noreferrer">Steam</a> 免费获取。Steam 客户端会管理更新。

<p align="center"><a target="_blank" rel="noopener noreferrer" href="https://store.steampowered.com/app/4855690/"><img src="docs/images/library_header_schinese.png" width="460" alt="在 Steam 免费获取"></a></p>

也可以打开 <a href="https://github.com/YukiHakarigoto/MousePointer/releases" target="_blank" rel="noopener noreferrer">GitHub Releases</a>，在最新正式版的 **Assets** 中选择对应平台的压缩包。GitHub 版不含 Steam 创意工坊。

| 系统 | 下载文件 | 如何运行 |
| --- | --- | --- |
| macOS 14 及以上，Apple 芯片或 Intel | `MousePointer-版本号-macOS.zip` | 解压，将 `MousePointer.app` 拖入「应用程序」 |
| Windows x64 | `MousePointer-版本号-Windows-x64.zip` | 完整解压到独立文件夹，在其中运行 `MousePointer.exe` |

如果还没有对应的压缩包，请先使用 Steam 版。**Source code** 是源码。GitHub 版默认在后台检查更新。发现新版本后，可在「设置 → 更新」点击「下载并安装」。Windows 首次安装只需 ZIP，旁边的 <code>.sig</code> 文件供自动更新验签。

## 关于作者

<img align="left" width="64" src="macOS/MousePointer/Assets.xcassets/AuthorAvatar.imageset/AuthorAvatar.png" alt="雪谋酱">

**<a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">雪谋酱（YukiHakarigoto）</a>** · <a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">哔哩哔哩</a>

我是雪谋酱，鼠标指针的开发者。遇到问题、想要新功能，或者想给大家看看你做的鼠标指针，都欢迎来聊聊。

<a href="https://qun.qq.com/universal-share/share?ac=1&amp;authKey=mJJw7cageoY%2BSZLfQDRs82cMRyfG%2BgqrEehxc3TDzufFx07R5Opfkss4UqlGVgRJ&amp;busi_data=eyJncm91cENvZGUiOiIxMTMyMTIyMTMwIiwidG9rZW4iOiJ2bjFZZ00yMDJNYUNtcFRGclUzRFArVmJNYjQ0dENoZ1hueGxreUVkM1pWQ2NhbkRvMWpZd1lPVGxsM0V4SnhzIiwidWluIjoiMjMzNjIwMjQ3MCJ9&amp;data=67LwEj-xXqgGr0lp13ZwtwiV6I8Yqt1rAA4P8YZ1tW2bQj-PWtGJPIoGrDDgaKz-dWfIlKFhxXxrFu90RolvCw&amp;svctype=4&amp;tempid=h5_group_info" target="_blank" rel="noopener noreferrer">QQ 群</a> · <a href="https://pd.qq.com/s/9y56otx1w1" target="_blank" rel="noopener noreferrer">QQ 频道</a> · <a href="https://t.me/+94Pwm1rYU3o4ZmVl" target="_blank" rel="noopener noreferrer">Telegram</a> · <a href="https://discord.gg/5AZv99axs7" target="_blank" rel="noopener noreferrer">Discord</a>

## 开发与许可

从<a href="开发指南/README.md" target="_blank" rel="noopener noreferrer">开发指南</a>开始，查看 <a href="macOS/README.md" target="_blank" rel="noopener noreferrer">macOS</a> 和 <a href="Windows/README.md" target="_blank" rel="noopener noreferrer">Windows</a> 的构建步骤。两端共用 <a href="Shared/README.md" target="_blank" rel="noopener noreferrer">Shared</a> 中的格式规范和测试样例。macOS 应用和恢复鼠标指针依赖<a href="macOS/docs/CGS-API-独立研究记录.md" target="_blank" rel="noopener noreferrer">未公开的系统接口</a>，系统升级可能影响兼容性。

本项目采用 <a href="LICENSE" target="_blank" rel="noopener noreferrer">MousePointer 非商业源码许可协议 1.0</a>。欢迎分享官方链接，或按许可免费转发官方原包。允许个人学习、修改和编译自用。未经书面授权，禁止商业使用、分发自行编译或修改的版本、另行发行或上架。你使用本软件独立创作的鼠标指针作品仍归你所有。

提交 PR 前请阅读<a href="CONTRIBUTING.md" target="_blank" rel="noopener noreferrer">贡献指南</a>，其中包含对维护者的商业使用与再许可授权。另见<a href="THIRD_PARTY_NOTICES.md" target="_blank" rel="noopener noreferrer">第三方声明</a>。
