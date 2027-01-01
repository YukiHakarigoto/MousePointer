# App 更新指南（GitHub Releases）

非 Steam 版使用 [YukiHakarigoto/MousePointer](https://github.com/YukiHakarigoto/MousePointer/releases) 的最新正式发布。两端共用一个 Release。

> macOS 本地测试可用环境变量 MOUSEPOINTER_GITHUB_REPOSITORY=owner/repo 指定更新源。请勿将测试更新部署到正式渠道。

## 整体策略

| 构建 | 检查更新 | 自动更新 | 提示位置 |
| --- | --- | --- | --- |
| Windows 非 Steam 版 | 启动时后台检查（6 小时内不重复）及 设置 → 更新 → 检查更新 | 支持：下载 ZIP 并验签 → 退出后替换程序目录 → 自动重启，失败回滚 | 侧边栏底部 + 设置页底部 |
| macOS 非 Steam 版 | 启动时后台检查（6 小时内不重复）及 设置页 → 更新 → 检查更新 | 支持：下载 zip → 解压 → 替换 App → 自动重启 | 侧边栏「关于」上方 + 设置页底部 |
| Steam 版（`STEAM_BUILD`） | 不做 | 不做（由 Steam 客户端负责） | 不显示 |

## Windows 检查更新

在「设置 → 更新」中点击「检查更新」。版本号取自 Windows 项目的 ApplicationVersion，前三段与 GitHub 的正式版本号比较。若仓库尚未公开或没有正式 Release，页面会提示暂时没有可访问的正式版本。网络故障可重试。「自动检查更新」默认开启：启动时后台检查，6 小时内不重复请求。

发现新版本时，只有对应的 Windows x64 ZIP 和随附的 <code>.sig</code> 都已上传，才显示「下载并安装」。只上传了 ZIP 时提示「未找到更新签名，无法自动安装」；没有 Windows 包时只提示新版本并提供发布页入口，仍可查看 Mac 包。侧边栏底部会出现「发现新版本」入口，点击进入设置页。

## Windows 自动更新（非 Steam 版）

1. 安装要求应用位于可写的独立文件夹：包含 `MousePointer.files` 清单和清单内的全部文件，没有额外文件、目录或符号链接/目录联接。不符合时（例如向安装目录加入了别的文件，或只复制了 EXE）停止安装并提示从发布页手动更新，当前版本不受影响。
2. 从当前正式 Release 下载 Windows x64 ZIP 和 `<ZIP 文件名>.sig`。两个地址都由仓库名、Release 标签和约定文件名构造，只接受对应的 GitHub 官方地址。
3. 校验分离签名（ECDSA P-256 / SHA-256，公钥内嵌在 `WindowsPackage.cs`），并检查下载上限、解压体积和必需文件。`MousePointer.dll` 的程序集版本必须与 Release 标签一致，包内不得包含 `steam_api64.dll`。下载、验签或校验失败时删除临时文件，当前版本不变。
4. 安装前会先关闭已打开的编辑器窗口（用户取消则停止）。更新助手 `MousePointer.Update.exe` 会复制到 `%LOCALAPPDATA%\MousePointer\Updates\<id>\` 并启动，随后应用退出。
5. 助手等待旧进程退出后，把当前目录改名为 `<当前目录>.previous-<id>`，将解压好的新版本目录移到原位置并启动新版本，等待新版本处理首轮界面调度后发出启动信号。如果新进程提前退出，或 30 秒内没有确认启动，助手会在必要时结束本次启动的进程，然后把旧版本换回来并重新启动，设置页显示「安装失败，已恢复原版本。」。成功升级后旧版本目录仍保留在旁边，确认新版本正常后可手动删除。

> 更新助手和 `MousePointer.files` 清单都在 Windows ZIP 内。不要手动修改清单或向安装目录添加文件，否则该文件夹将不再满足自动替换条件。

## macOS 检查更新

- API：`https://api.github.com/repos/YukiHakarigoto/MousePointer/releases/latest`
- 版本号比较按语义化版本处理：`v1.2.0` 与 `1.2.0` 等价，正式版高于预发布版。
- 设置页 **底部 → 更新**：
  - **检查更新**：手动请求 GitHub，显示「已是最新」或「发现新版本」；
  - **自动检查更新**（默认开启）：启动时后台检查，默认 6 小时内不重复请求；
  - 有更新时展示版本号、更新摘要、「查看详情」「发布页」「下载并安装」。
- 非 Steam 版发现更新后，侧边栏「关于」上方会出现 **发现新版本 vX.Y.Z** 提示；
  点击打开更新弹窗。下载 / 安装过程中提示会变成「正在下载更新… / 正在安装更新…」。

## macOS 自动更新（非 Steam 版）

1. 从 GitHub Release 的 assets 里选择 zip：
   - 只选择以 `MousePointer-` 开头、以 `-macOS.zip` 结尾的 ZIP；
   - **不自动处理 dmg**；如果只有 dmg，弹窗会引导去发布页手动下载。
2. 使用 `ditto -x -k` 解压到临时目录，找到其中的 `MousePointer.app`。
3. 校验：
   - 新 App 的 Bundle Identifier 必须与当前 App 一致；
   - 新版本号不能低于当前版本。更新包必须满足当前 App 的签名身份要求，临时签名的开发构建请手动更新。
4. 在同一磁盘卷上原子交换新旧应用。交换成功后再清理旧版本。解压、验证或交换失败时，旧版仍保留在原位置；文件系统不支持交换时请手动更新。
5. 启动新 App，然后退出当前进程。

> 如果 App 所在目录不可写（例如受限的 `/Applications`），会提示手动更新。

## 发布 Release 的要求

1. 更新 macOS 的 MARKETING_VERSION 和 Windows 的 ApplicationVersion。以 1.0.0 为例，Windows 填 1.0.0.0。使用普通 Release 构建，排除 Steam 原生运行库、调试文件和账号配置。
2. macOS 包命名为 `MousePointer-1.0.0-macOS.zip`，内部包含 `MousePointer.app`。正式发行时使用同一开发者身份签名并完成公证。
3. Windows 包命名为 `MousePointer-1.0.0-Windows-x64.zip`，包含完整的 x64 自包含输出、许可声明、`MousePointer.Update.exe` 和 `MousePointer.files` 清单；单独一个 EXE 无法运行或自动更新。另需生成同名 ZIP 的分离签名 `MousePointer-1.0.0-Windows-x64.zip.sig`。签名使用维护者持有的更新签名私钥，公钥已内嵌在 `WindowsPackage.cs`；私钥、凭据和签名产物都不加入仓库。该签名只用于应用内更新包完整性验证，不等同于 Windows Authenticode 代码签名。
4. 在 GitHub 创建草稿（标签例如 `v1.0.0`），将 macOS ZIP、Windows ZIP 和 Windows ZIP 的 `.sig` 三个文件作为附件上传。草稿、预发布或缺少 Windows `.sig` 时，应用不会提供 Windows 自动安装。确认解压、签名和启动结果后再发布正式版。仓库公开且存在可访问的正式版本后，使用旧版本分别验证两端的提示、下载和安装。

## macOS 开发页模拟

「开发 → 更新测试」可以模拟：

- 模拟发现新版本（驱动侧边栏提示、设置页状态、更新弹窗）；
- 模拟已是最新版本 / 检查失败；
- 模拟下载进度与安装完成；
- 清除模拟。

模拟不会访问网络、下载文件或替换 App。


## 更新回归测试

在 macOS 工程运行 UpdateExchangeTests，覆盖目录交换、交换失败和损坏压缩包。Windows 的 InstallSwapTests 校验清单、安装与回滚。GitHub Actions 中的 Windows release checks 可手动运行，使用隔离目录和模拟应用测试更新助手的正常启动、提前退出和无响应三种情况。构建产物尚未签名，不能直接用作正式更新包。
