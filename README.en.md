<p align="center">
  <img src="Windows/src/MousePointer.Windows/Assets/AppIcon.png" width="104" alt="MousePointer">
</p>
<h1 align="center">MousePointer</h1>
<p align="center">This is my first open source project! Your tips and support mean a lot to me. Thank you, meow ❤️ — <a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">雪谋酱</a></p>
<p align="center">Create, organize, and apply custom mouse pointers on macOS and Windows.</p>
<p align="center">
  <strong><a target="_blank" rel="noopener noreferrer" href="https://store.steampowered.com/app/4855690/">Get it free on Steam</a></strong>
  · <a target="_blank" rel="noopener noreferrer" href="https://github.com/YukiHakarigoto/MousePointer/releases">GitHub Releases</a>
</p>

<div align="center">

<a href="README.md" target="_blank" rel="noopener noreferrer">简体中文</a> · English

</div>

Import a `.cur` or `.ani` file, or start with an image. Set the hotspot, adjust animation timing, and preview each pointer state before applying the set. Save a `.poi` project to keep editing on another computer.

![MousePointer · macOS](docs/images/screenshot_2_english.png)

## Download

Get MousePointer for free on <a href="https://store.steampowered.com/app/4855690/" target="_blank" rel="noopener noreferrer">Steam</a> to share your work and subscribe to sets from the Steam Workshop. Steam handles updates.

<p align="center"><a target="_blank" rel="noopener noreferrer" href="https://store.steampowered.com/app/4855690/"><img src="docs/images/library_header_english.png" width="460" alt="Get it free on Steam"></a></p>

For the standalone edition, open <a href="https://github.com/YukiHakarigoto/MousePointer/releases" target="_blank" rel="noopener noreferrer">GitHub Releases</a> and expand **Assets** on the latest stable release. This edition does not include Steam Workshop.

| Platform | Download | Run |
| --- | --- | --- |
| macOS 14 or later, Apple silicon or Intel | `MousePointer-<version>-macOS.zip` | Unzip and drag `MousePointer.app` to Applications. |
| Windows x64 | `MousePointer-<version>-Windows-x64.zip` | Extract everything into a dedicated folder and run `MousePointer.exe` inside the folder. |

If a package is not available yet, use the Steam edition. The **Source code** archives are for developers. The standalone app checks for updates in the background. Choose **Download and install** under **Settings → Update** when a new version is available. On Windows, you only need the ZIP for initial setup. The app uses the accompanying <code>.sig</code> file to verify future updates.

## About the author

<img align="left" width="64" src="macOS/MousePointer/Assets.xcassets/AuthorAvatar.imageset/AuthorAvatar.png" alt="雪谋酱">

**<a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">雪谋酱 (YukiHakarigoto)</a>** · <a href="https://space.bilibili.com/3099872" target="_blank" rel="noopener noreferrer">Bilibili</a>

I’m 雪谋酱, the developer of MousePointer. Come say hello, suggest a feature, report a problem, or show us the pointers you’ve made.

<a href="https://qun.qq.com/universal-share/share?ac=1&amp;authKey=mJJw7cageoY%2BSZLfQDRs82cMRyfG%2BgqrEehxc3TDzufFx07R5Opfkss4UqlGVgRJ&amp;busi_data=eyJncm91cENvZGUiOiIxMTMyMTIyMTMwIiwidG9rZW4iOiJ2bjFZZ00yMDJNYUNtcFRGclUzRFArVmJNYjQ0dENoZ1hueGxreUVkM1pWQ2NhbkRvMWpZd1lPVGxsM0V4SnhzIiwidWluIjoiMjMzNjIwMjQ3MCJ9&amp;data=67LwEj-xXqgGr0lp13ZwtwiV6I8Yqt1rAA4P8YZ1tW2bQj-PWtGJPIoGrDDgaKz-dWfIlKFhxXxrFu90RolvCw&amp;svctype=4&amp;tempid=h5_group_info" target="_blank" rel="noopener noreferrer">QQ Group</a> · <a href="https://pd.qq.com/s/9y56otx1w1" target="_blank" rel="noopener noreferrer">QQ Channel</a> · <a href="https://t.me/+TSpjNN1vkEc0OWI1" target="_blank" rel="noopener noreferrer">Telegram</a> · <a href="https://discord.gg/2yg43avJ3k" target="_blank" rel="noopener noreferrer">Discord</a>

## Development and license

See the <a href="开发指南/README.md" target="_blank" rel="noopener noreferrer">developer guide</a> and the build notes for <a href="macOS/README.md" target="_blank" rel="noopener noreferrer">macOS</a> and <a href="Windows/README.md" target="_blank" rel="noopener noreferrer">Windows</a>. Both apps use the specifications and test fixtures in <a href="Shared/README.md" target="_blank" rel="noopener noreferrer">Shared</a>. Applying and restoring pointers on macOS relies on <a href="macOS/docs/CGS-API-独立研究记录.md" target="_blank" rel="noopener noreferrer">undocumented system interfaces</a> that may change across OS versions.

The <a href="LICENSE" target="_blank" rel="noopener noreferrer">MousePointer Non-Commercial Source License 1.0</a> permits personal study, modification, and local builds. Share official links and pass along eligible, unmodified official packages under the license. Commercial use, distributing your own builds or modifications, and publishing separate releases or store listings require prior written permission. You retain ownership of the mouse pointer works you create using the software.

Before submitting a pull request, read the <a href="CONTRIBUTING.md" target="_blank" rel="noopener noreferrer">contribution terms</a>, including the commercial use and sublicensing rights granted to the maintainer. See also <a href="THIRD_PARTY_NOTICES.md" target="_blank" rel="noopener noreferrer">third-party notices</a>.
