# MousePointer · Windows

在 Windows x64 上安装 .NET 9 SDK、Visual Studio 的 WinUI 开发组件和 Windows SDK。用 Visual Studio 打开 [MousePointer.Windows.sln](MousePointer.Windows.sln)，选择 `Debug | x64`，启动项目设为 `MousePointer.Windows`。首次构建需要通过 NuGet 还原依赖。

也可在仓库根目录打开 PowerShell，运行以下命令。

```powershell
dotnet build Windows/MousePointer.Windows.sln -c Debug -p:Platform=x64
dotnet test Windows/tests/MousePointer.Core.Tests/MousePointer.Core.Tests.csproj -c Debug -p:Platform=x64
```

将 `Debug` 换为 `Release` 可验证普通发布配置。应用采用 unpackaged 模式，需从交互式 Windows 桌面运行。保留输出目录的资源和运行库，单独复制 EXE 无法运行。

## 开发入口

- `src/MousePointer.Core` 包含文件格式、导入导出、库管理、系统应用与恢复。
- `src/MousePointer.Windows` 包含 WinUI 3 界面、托盘、文件关联和平台服务。
- `tests/MousePointer.Core.Tests` 使用 xUnit，构建时读取仓库根目录的 [Shared/Fixtures](../Shared/Fixtures)。默认测试不启用真实鼠标指针方案应用测试。请勿在日常测试环境中设置 `MOUSEPOINTER_APPLY_TEST=1`。
- 应用启动后会处理当前用户的文件关联。手动应用鼠标指针会更新当前用户的设置，验证后请在应用中恢复。

## 可选的 Steam 配置

默认 Debug 和 Release 均不启动 Steam。仅在拥有相应权限时，提供 `src/MousePointer.Windows/Resources/steam_api64.dll`，配置自己的服务标识，并使用 Debug 的 `-p:EnableSteam=true` 或 `Release-Steam`。托管绑定与许可位于 [libs/Steamworks.NET](libs/Steamworks.NET)。不要把原生库或本地调试凭据加入仓库。
