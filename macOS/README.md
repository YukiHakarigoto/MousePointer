# MousePointer · macOS

用 Xcode 打开 [MousePointer.xcodeproj](MousePointer.xcodeproj)，选中 `MousePointer` 方案和 “My Mac”。按 ⌘R 运行，按 ⌘U 运行测试。默认使用本机签名，无需填写原作者的开发团队。请保留相邻的 `Shared` 目录。

在仓库根目录也可以运行以下命令。

```sh
xcodebuild -project macOS/MousePointer.xcodeproj -scheme MousePointer -configuration Debug -destination 'platform=macOS' test
xcodebuild -project macOS/MousePointer.xcodeproj -scheme MousePointer -configuration Release -destination 'platform=macOS' build
```

## 开发入口

- `MousePointer/Entry/` 管理窗口、菜单栏和启动行为。测试宿主会跳过登录项、单实例锁及上次鼠标指针方案的自动恢复。
- [系统名称枚举](MousePointer/Services/SystemCursorCatalog.swift)、[状态映射](MousePointer/Models/CursorMappings.swift)和[应用与恢复](MousePointer/Services/SystemCursorInstaller.swift)负责系统集成。它们依赖未公开接口，详见[项目原有研究记录](docs/CGS-API-独立研究记录.md)。系统升级后应手工检查应用与恢复。
- 更新 `Translations/` 的源文案和各语言 JSON 后，在仓库根目录执行 `python3 macOS/Translations/generate.py`。参见[术语表](Translations/GLOSSARY.md)。
- 用临时项目测试文件读写。开发构建可能与已安装版本共用偏好设置和本地库，建议先备份自己的项目。

## 可选的 Steam 配置

普通构建跳过原生库嵌入。`Release-Steam` 需要自行准备有权使用的 SDK，使 `macOS/Steamworks/sdk/redistributable_bin/osx/libsteam_api.dylib` 存在，并配置自己的签名团队、证书及服务标识。仓库不包含发布凭据。构建配置本身不授予发布权。

本地启动脚本及 SDK 链接方法见[本地运行指南](../开发指南/本地运行指南.md)。
