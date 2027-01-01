# Windows 开发约定

遵循[根目录开发约定](../AGENTS.md)。本目录是 Windows 源码的维护位置。远端机器只用于构建和验证，排查问题后把修复带回本目录。

- 使用 .NET 9、C# 和 WinUI 3，优先原生控件和系统主题。保持 unpackaged 部署，不引入 MSIX 依赖。Windows App SDK 自包含和 .NET 自包含需分别核实。
- `src/MousePointer.Core` 负责模型、文件格式和系统集成，`src/MousePointer.Windows` 负责界面和平台服务，`tests/MousePointer.Core.Tests` 存放 xUnit 测试。
- 在 .poi 包内，`MousePointer/` 是数据源，`Windows/` 是只读派生结果。按[共享规范](../Shared/README.md)生成，勿将其当作可编辑的源文件。
- 注册表角色为 Arrow、Help、AppStarting、Wait、Crosshair、IBeam、NWPen、No、SizeNS、SizeWE、SizeNWSE、SizeNESW、SizeAll、UpArrow、Hand、Pin、Person。
- 应用前备份原始值、默认值和类型，恢复时保留原始类型。使用 `SystemParametersInfo(SPI_SETCURSORS, 0, IntPtr.Zero, 0)` 刷新，避免附加 SPIF_UPDATEINIFILE 或 SPIF_SENDCHANGE。
- 按 [README](README.md) 构建和运行单元测试。自动化测试不得改写日常用户的 `HKCU\Control Panel\Cursors`。需要真实验证时，在获准的交互式测试桌面上操作并恢复原设置。
- 不从 SSH 非交互会话直接启动 WinUI。已登录的交互桌面用于窗口、托盘和真实系统行为验证。
