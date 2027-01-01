# Steam 云同步指南

最后更新：2026-12-22

## 目标

Steam 版把用户自己导入/新建的鼠标指针项目同步到 Steam Cloud，换电脑后主题自动回来。
工坊订阅作品不走这里，由 Steam Workshop 自己同步。

## 首版发布策略（2026-12-22）

首版 Steam 正式版**暂不开放 Steam 云同步**，原因是要把云同步留到全平台版本统一上线时作为更新内容发布。

当前行为：

- Release / Release-Steam 构建隐藏设置里的「Steam 云」分组
- Release-Steam 启动时保留用户的 Steam Cloud 偏好。首版暂停项目同步由后台的 Auto-Cloud 文件规则控制。
- Debug 构建保留 Steam 云开关，供开发测试
- Steamworks 后台先停用所有指向本地库的 `*.poi` Auto-Cloud 规则，保留本地文件。设置足够的每用户字节配额和文件数，保存并一并发布。两项都必须大于 0，[创意工坊预览图需要 Steam Cloud 存储](https://partner.steamgames.com/doc/features/workshop/implementation)。隐藏 Steam 云界面与配额是两个独立设置。

未来开放时再恢复设置开关和 Steamworks Auto-Cloud 配置。

## Steamworks Auto-Cloud 配置（未来开放项目同步时使用）

位置：Steamworks App Admin → Steam Cloud → 自动云配置。

| 字段 | 值 |
| --- | --- |
| 根 | `MacAppSupport` |
| 子目录 | `MousePointer/SteamCloud` |
| 模式 | `*.poi` |
| 递归 | ✅ |
| 操作系统限制 | `[跨平台]` |

配额建议：1 GiB、1000 个文件（可在 App Admin 里随时调整）。

`MacAppSupport` 对应 macOS 的 `~/Library/Application Support/`，所以实际同步目录为：

```
~/Library/Application Support/MousePointer/SteamCloud
```

只匹配 `.poi` 是为了避免 Steam 把这里当成通用云盘；App 导入/新建的项目本来就统一存成 `.poi`，因此 Steam 版主库里所有主题都会被同步。

## 设置里的「Steam 云」开关（当前仅 Debug）

Steam 版设置页底部（开发者模式上方）有 **Steam 云同步** 开关：

- 读取 `ISteamRemoteStorage::IsCloudEnabledForAccount` 与 `IsCloudEnabledForApp`
- 切换时调用 `SetCloudEnabledForApp`，与 Steam 客户端的「属性 → 通用 → Steam 云」是同一个开关
- Steam 账号级云同步被关闭时，开关会禁用并提示先去 Steam 设置里开启
- 关闭后 App 仍使用固定的 `SteamCloud` 目录，只是 Steam 客户端不再上传/下载；
  重新开启即可继续同步

## App 侧行为

- **Steam 版和非 Steam 版主库统一固定为 `SteamCloud`**，设置页不再暴露更改入口。
  非 Steam 版只保存在本机；以后安装 Steam 版会直接使用同一目录并接入云同步。
- **设置里的 Steam 云开关只影响 Steam 版**；关掉不会删除本地 `SteamCloud` 的内容。
- 导入 / 新建 / 复制主题 → 一律写入主库（Steam 版即云目录）。
- 工坊订阅主题固定在 `WorkshopThemes`，始终不进入云目录。
- **旧库迁移**：Steam 版首次启动时，会把旧 `CursorThemes`（以及旧自定义位置）里的 `.poi`
  复制进 `SteamCloud`；如果旧库里还有文件夹 / zip 形式的主题，会把这些旧目录自动加为
  「额外库文件夹」，保证还能看到。
- 迁移只做一次，不会反复覆盖云目录里已有的同名文件。

## 额外库文件夹

用户可以在「库」页工具栏点文件夹加号，或在开发页「库与数据」里添加额外文件夹。

- 库页面聚合显示：主库 + 额外文件夹 + 工坊订阅
- 同名主题以主库优先，只显示一份
- 导入/新建仍然进主库，不会写进额外文件夹
- 额外文件夹里的主题可以编辑、重命名、删除，操作只影响所在文件夹
- **额外文件夹不会上传到 Steam Cloud**（Auto-Cloud 只盯 `SteamCloud`）

## 测试流程

1. Steamworks 后台启用 Cloud，测试阶段可勾选「仅允许开发者使用云支持」。
2. **必须通过 Steam 客户端启动 Steam 版安装包**，不要用 `run-local.sh` / `steam_appid.txt` 启动。
3. 导入一个主题，退出 App，等待 Steam 完成云同步。
4. 换一台 Mac，同一 Steam 账号启动 App，确认主题出现。

### 为什么本地脚本看不到云同步

本地脚本通过 `steam_appid.txt` 直接初始化 Steam API，Steam 客户端不会把它当成正常的
云同步启动。`~/Library/Application Support/Steam/logs/cloud_log.txt` 里会看到：

```
[AppID 4855690] AutoCloud is disabled. Run "testappcloudpaths 4855690" in the console to enable it
[AppID 4855690] Starting sync (AC ... Sync Disabled,)
```

所以：

- 本地脚本启动时，设置页的 Steam 云开关会显示为「本地调试启动」并禁用
- 此时不会上传/下载，属于调试模式的预期行为
- 真正测试需要把构建装到 Steam 库，或通过 Steamworks 上传 dev 分支后从 Steam 启动

也可以查看日志确认当前是否真的在同步：

```bash
grep "\[AppID 4855690\]" "$HOME/Library/Application Support/Steam/logs/cloud_log.txt" | tail -20
```

## 注意

- Steam Cloud 的同步发生在 App 退出后 / 启动前，运行中不会实时上传。
- 不要在两台电脑同时编辑同一个主题，Auto-Cloud 是文件级同步，可能互相覆盖。
- 云目录只放 `.poi`；额外文件夹里的文件夹/zip 主题不会同步。
- 当前不云同步「当前应用主题」、库索引和设置。

## 排查：从 Steam 启动后开关仍然弹回关闭

如果确认是从 Steam 客户端启动，但 `cloud_log.txt` 仍出现：

```text
AutoCloud is disabled. Run "testappcloudpaths 4855690" in the console to enable it
Starting sync (AC Launch,Sync Disabled,)
```

说明 Steamworks 后台的 **Auto-Cloud 还没启用**，不是 App 的开关写错了。此时 `SetCloudEnabledForApp` 会被 Steam 读回为关闭，所以切换页面后开关看起来又关了。

处理：

1. Steamworks → App Admin → Steam Cloud，确认 Auto-Cloud 根目录/子目录/文件模式已配置并启用。
2. 开发测试可临时在 Steam 客户端控制台（`steam://open/console`）执行：

   ```text
   testappcloudpaths 4855690
   ```

   重启 Steam 后再测试。该命令只用于开发阶段，正式发布仍需在后台配置好 Auto-Cloud。
3. Steam 云同步发生在 App 退出后 / 启动前；运行中不会实时上传。
