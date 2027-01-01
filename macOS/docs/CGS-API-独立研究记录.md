# macOS 系统鼠标指针接口研究记录

记录一次**从系统二进制出发、独立推导**「程序化替换 macOS 系统鼠标指针」的过程。
目的：留下可复现的证据链，说明实现里每个系统接口、每个参数语义是怎么得到的。

- 环境：macOS 27.0.1（26A434）、Xcode 27.1、Apple Silicon
- 前置：不需要安装额外 SDK 或依赖库；只需要本机系统文件与命令行工具
- 相关实现：`MousePointer/Services/SystemCursorInstaller.swift`、`SystemCursorCatalog.swift`

---

## 0. 结论先行

系统鼠标指针由窗口服务器管理，公开 API 无法替换。可行路径是调用它导出的 C 接口：

1. 按名称**注册**鼠标指针图像（`CGSRegisterCursorWithImages`）
2. 按系统鼠标指针 **ID 激活**（`CGSSetSystemDefinedCursor`）
3. 应用前把原始鼠标指针以另一套名称**再注册一份**作为备份，恢复时写回

这 13 个接口全部来自 **CoreGraphics 与 AppKit 的导出符号**，没有加载私有框架。

---

## 1. 枚举候选符号

系统框架本体在 dyld 共享缓存里。共享缓存的符号表是明文，可以直接检索：

```bash
CACHE=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld
grep -a -o "CGS[A-Za-z]*Cursor[A-Za-z]*" \
  "$CACHE/dyld_shared_cache_arm64e.79.dyldlinkedit" | sort -u
```

得到 **44 个**与鼠标指针相关的符号（节选，按类分组）：

| 用途 | 符号 |
|---|---|
| 注册 | `CGSRegisterCursorWithImages`、`CGSRegisterCursorWithImage`、`CGSRegisterCursorWithData`、`CGSRegisterCursorImages` |
| 移除 | `CGSRemoveRegisteredCursor` |
| 激活 | `CGSSetSystemDefinedCursor`、`CGSSetSystemDefinedCursorWithSeed`、`CGSSetRegisteredCursor` |
| 读取 | `CGSCopyRegisteredCursorImages`、`CGSGetRegisteredCursorData`、`CGSGetSystemDefinedCursorData` |
| 查询 | `CGSCursorNameForSystemCursor`、`CGSGetCursorScale`、`CGSGetCurrentCursorLocation` |
| 缩放 | `CGSSetCursorScale` |
| 显示控制 | `CGSHideCursor`、`CGSShowCursor`、`CGSWarpCursorPosition`、… |

同一个符号名还能用另一种方式确认：`nm`/`strings` 对缓存文件做同样的检索，结果一致。

---

## 2. 确认这些符号由哪个框架导出

名称存在不等于可调用。用 `dlopen` + `dlsym` 探针验证：

```c
// probe.c — 编译：clang -o probe probe.c
#include <dlfcn.h>
#include <stdio.h>

int main(void) {
    const char *syms[] = {
        "CGSMainConnectionID", "CGSRegisterCursorWithImages",
        "CGSRemoveRegisteredCursor", "CGSSetSystemDefinedCursor",
        "CGSCopyRegisteredCursorImages", "CGSGetCursorScale",
        "CGSSetCursorScale", "CGSCursorNameForSystemCursor",
        "CGSGetRegisteredCursorDataSize", "CGSSetDockCursorOverride",
        "CoreCursorSet", "CoreCursorUnregisterAll", "CoreCursorCopyImages",
        NULL
    };
    void *cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY);
    void *ak = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY);
    for (int i = 0; syms[i]; i++) {
        printf("%-32s CG:%s  AppKit:%s\n", syms[i],
               dlsym(cg, syms[i]) ? "有" : "—",
               dlsym(ak, syms[i]) ? "有" : "—");
    }
    return 0;
}
```

实测结果：

| 符号组 | 导出框架 |
|---|---|
| `CGS*Cursor*`（10 个） | **CoreGraphics**（SkyLight 里也有同名镜像） |
| `CoreCursor*`（3 个） | **AppKit** |

结论：**不需要加载任何私有框架**，两个公开框架就够。

---

## 3. 枚举系统鼠标指针 ID 与名称

系统鼠标指针的数字 ID 与名称是**数据**，不在符号表里。用导出的查询接口枚举即可：

```c
typedef const char *(*NameFn)(int);
NameFn nameForID = (NameFn)dlsym(cg, "CGSCursorNameForSystemCursor");
for (int i = 0; i < 128; i++) {
    const char *n = nameForID(i);
    if (n) printf("ID %3d → %s\n", i, n);
}
```

本机（macOS 27）输出：

```
ID   0 → com.apple.coregraphics.Arrow
ID   1 → com.apple.coregraphics.IBeam
ID   2 → com.apple.coregraphics.IBeamXOR
ID   3 → com.apple.coregraphics.Alias
ID   4 → com.apple.coregraphics.Copy
ID   5 → com.apple.coregraphics.Move
ID   6 → com.apple.coregraphics.ArrowCtx
ID   7 → com.apple.coregraphics.Wait
ID   8 → com.apple.coregraphics.Empty
ID 100 → com.apple.coregraphics.ArrowS
ID 101 → com.apple.coregraphics.IBeamS
```

两个要点：

1. **ID 有空洞，且会随系统版本增加**（100/101 就是新版才有的）。所以实现里不能写死一份清单，
   应当在运行时枚举 —— 见 `SystemCursorCatalog.entries()`。
2. 名称分两类命名空间：`com.apple.coregraphics.*`（命名鼠标指针）与 `com.apple.cursor.N`（按数字注册的鼠标指针）。
   应用时两类都要覆盖。

开发页的「系统鼠标指针总览」就是这份枚举的可视化：未映射的会标橙，系统升级新增的鼠标指针会直接暴露出来。

---

## 4. 参数与行为标定

以下结论都来自本机实验，不是文档抄录。

### 4.1 注册：动画要传整张精灵图

`CGSRegisterCursorWithImages` 的参数：

```
(cid, name, setGlobally, instantly, cursorSize, hotspot,
 frameCount, frameDuration, imageArray, &seed)
```

- `frameCount > 1` 时，`imageArray` 传**整张纵向精灵图**（单张 CGImage），由系统按帧数自行切分。
- **反面验证**：改为传逐帧 CGImage 数组时，画面会被整体上下拉伸 —— 说明系统把数组首张当成了整图。
- `setGlobally` 传 `true` 才是全局生效；`instantly` 传 `true` 可立即替换屏幕上正在显示的鼠标指针。

### 4.2 激活：注册不等于生效

注册完必须用 `CGSSetSystemDefinedCursor(cid, systemID)` 激活一次。
只注册不激活时，界面上看不到任何变化。

### 4.3 帧数与帧时长

- `frameCount` 上限 **24**，超出注册失败。
- 动画帧时长传 **0 会导致画面不前进**；实现里对多帧强制一个最小正值（0.01 s）。

### 4.4 Dock 覆盖

`Arrow` 与 `IBeam` 系列在 Dock 上会被系统自己的鼠标指针覆盖。
需要 `CGSSetDockCursorOverride(cid, false)` 关闭该覆盖，否则这些位置仍显示默认鼠标指针。

### 4.5 缩放

`CGSGetCursorScale` / `CGSSetCursorScale`，`1.0` 对应 32×32 pt。
自定义鼠标指针会重置缩放，所以恢复后需要重新应用一次用户选定的大小。

### 4.6 备份与恢复

- 读取原始鼠标指针：`CGSCopyRegisteredCursorImages`（命名鼠标指针）/ `CoreCursorCopyImages`（数字 ID）。
- 备份方式：把读到的图像与原尺寸/热点，**以自定义名称再注册一份**（本项目用 `com.mousepointer.backup.` 前缀）。
- 恢复：把备份数据按原名称写回；没有备份的则直接按 ID 重置为系统定义鼠标指针。
- 是否已注册的判定：`CGSGetRegisteredCursorDataSize` 返回非 0。

---

## 5. 一条龙复现

```bash
CACHE=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld

# 1) 枚举鼠标指针相关符号
grep -a -o "CGS[A-Za-z]*Cursor[A-Za-z]*" \
  "$CACHE/dyld_shared_cache_arm64e.79.dyldlinkedit" | sort -u

# 2) 编译并运行探针，确认导出框架
clang -o /tmp/probe /tmp/probe.c && /tmp/probe

# 3) 枚举系统鼠标指针 ID 与名称
clang -o /tmp/cursornames /tmp/cursornames.c && /tmp/cursornames

# 4) App 内验证：开发页 → 系统鼠标指针总览（名称→ID 的映射应与第 3 步一致）
```

代码侧的对应关系：

| 文件 | 作用 |
|---|---|
| `MousePointer/Services/SystemCursorCatalog.swift` | 运行时枚举系统鼠标指针（ID/名称/是否已映射） |
| `MousePointer/Services/SystemCursorInstaller.swift` | 注册、激活、备份、恢复、缩放 |
| `MousePointer/Models/CursorMappings.swift` | 鼠标指针状态 → 系统标识符的映射 |
| `MousePointer/DeveloperView.swift` | 系统鼠标指针总览（诊断页） |

---

## 6. 已知边界

- **私有接口**，不保证跨版本稳定。每个 macOS 大版本应跑一次「应用 → 恢复」回归，
  开发页的总览可以快速发现新增/更名的鼠标指针。
- 注册统一按 **32×32 pt**（系统鼠标指针标准尺寸），热点按原图比例缩放后夹取。
- 数字 ID 的探测范围设为 `0..<45`（覆盖常见系统注册鼠标指针）；越界调用只返回错误，不会崩溃。
- 备份只在首次应用时生成一次，之后不会覆盖，避免把「上一次应用的主题」误存成原始鼠标指针。
- 退出 App 不会自动恢复系统鼠标指针（主题按设计保持生效，下次启动自动重新应用）；
  恢复入口在菜单栏与库页面。

---

## 7. 变更记录

- 2026-10：系统鼠标指针模块按本记录整理，接口声明与业务逻辑分离；
  名称→ID 查询统一走运行时枚举，不再逐 ID 线性扫描。
