# MousePointer 跨平台内容与派生指纹规范 v1

状态：已实施（macOS Swift + Windows C#）。后续 Linux、iOS、Android 客户端应以本文件为共同契约。

## 为什么需要它

`.poi` 项目的根 `MousePointer.json` 里，`derived.sourceHash` 决定“派生物（Windows/、Linux/、预览图等）是否过期”。
历史实现里 macOS 叫它 `derivationHash`，Windows 曾直接写裸 `sourceHash`，两端的输入、排序、JSON 格式和模板版本都不同，所以同一项目在两端保存后会得到不同值，导致另一端重复重建派生。
从 v1 起，两端统一使用**二进制、语义化、与 JSON 排版和平台无关**的指纹。

本文保留历史字段名 `derived.sourceHash`，但它保存的是**派生指纹（derivation fingerprint）**；新增 `derived.fingerprintVersion = 1` 便于未来客户端识别算法版本（缺省表示旧算法）。

## 1. 基本编码

全部使用网络字节序（big-endian），不含任何平台换行、locale、路径分隔符或时间戳。

- `int32`：4 字节有符号补码。
- `int64`：8 字节有符号补码。
- `bool`：1 字节，`0` = false，`1` = true。
- `double`：IEEE-754 binary64 的 8 字节；`-0.0` 先归一化为 `+0.0`。
- `string`：`int32(UTF-8 字节数)` + UTF-8 字节。空字符串长度 0。
- `bytes`：`int64(字节数)` + 原始字节。缺失的文件按 0 字节处理。
- 哈希：SHA-256，输出 64 位小写十六进制 ASCII 字符串。

文件遍历顺序固定：`MousePointer/` 下所有名字以 `.json` 结尾的文件，按**文件名的 UTF-8 字节字典序**升序（不是本地化自然排序；与 `.NET Ordinal` 可能不同，跨平台客户端请按 UTF-8 字节比较）。目录内没有这类文件也合法（空项目）。

## 2. 内容指纹 contentFingerprint

用于表达“权威数据源”的语义内容。文件头字节固定为 ASCII：

```
MousePointer content fingerprint v1\0
```

随后按上述顺序对每个状态文件写入：

1. `string` 文件名（仅 basename，如 `Normal.json`）
2. `int32` schemaVersion
3. `string` state
4. `int32` spriteSheets 数量
5. 对每个 spriteSheet（数组原顺序）依次写：
   - `string` file
   - `string` layout（`vertical` 或 `horizontal`）
   - `int32` rows
   - `int32` columns
6. `int32` canvas.width、`int32` canvas.height
7. `int32` frameWidth、`int32` frameHeight、`int32` frameCount
8. `int32` frameDelaysMs 数量，随后每个 `double` frameDelaysMs
9. `int32` hotspot.x、`int32` hotspot.y
10. `bool` 是否有 source；若有：`string` source.file（缺省空串）、`string` source.format（缺省空串）
11. 再写一次 `int32` spriteSheets 数量；对每个 spriteSheet（同样顺序）写：
    - `string` file
    - `bytes` 对应 `MousePointer/<file>` 的完整文件内容（不存在按 0 字节）

注意：不写 state JSON 的原始字节；不依赖键顺序、缩进、转义方式、数值书写格式（`100` 与 `100.0` 语义相同）、文件系统顺序或 locale。状态文件名仍属于身份的一部分。

## 3. 派生指纹 derivationFingerprint

用于判断平台派生物是否需要重建。文件头：

```
MousePointer derived fingerprint v1\0
```

随后：

1. `contentFingerprint` 的小写十六进制 ASCII 字符串（64 字节）
2. `int32` 共享推导规范版本 `derivationSpecVersion`（当前 `1`）
3. `bool` 是否存在 `posterBackground`；若存在：
   - `bool` automatic
   - `double` hue
   - `double` saturation
   - `double` lightness
4. `bool` `workshop.customPosterFile` 是否非空；若非空：
   - `string` 该文件名
   - `bytes` 项目根下该文件内容（不存在按 0 字节）

**故意不包含**：`generatedAt`、任何时间、`converterVersion`（平台实现版本）、说明/使用模板 revision、平台名、绝对路径、`derived` 自身、published ID、UI 状态。这些都不是项目内容的跨平台身份。
当派生格式或共享输出契约发生变化时（例如说明文件模板、大小档、预览算法影响派生有效性），必须在**同一次改动中同时提升 macOS 和 Windows 的 `derivationSpecVersion`**；仅某一平台内部实现改动而输出契约不变时不要提升它。

## 4. 版本演进规则

- 修改字段含义、字段集合、排序或输入范围：新增 `v2` 函数并更换文件头，保留 v1 读取/验证函数用于打开旧项目；不能静默改变 v1 语义。
- 根清单 `derived.fingerprintVersion` 记录最后写入的算法版本；打开项目时若版本 != 当前，或 `sourceHash` 不等于当前指纹，则重建派生并写回当前版本。
- 所有客户端（macOS、Windows、未来 Linux/iOS/Android）必须共享同一组**黄金测试向量**（见下）；新客户端在能读写项目前先通过向量。
- 文件内部路径一律使用 `/`；ID 与名字保持原样，不做 Unicode 归一化、大小写折叠或本地化转换。
- 共享的 `derivationSpecVersion` 是唯一跨平台版本号；写进各平台代码的常量必须相同。

## 5. 黄金向量

两端测试读取同一份 [Fingerprint-v1.json](../Fixtures/Fingerprint-v1.json)。其中 JSON 对象按文件写入，二进制字段经 Base64 解码后原样写入，无需图像解码。

- `MousePointer.json`：schemaVersion 2，posterBackground `{automatic:false,hue:0.25,saturation:0.4,lightness:0.6}`，workshop.customPosterFile `"custom-cover.bin"`；根下 `custom-cover.bin` 字节 `09 08 07 06`。
- `MousePointer/Normal.json`：schemaVersion 2，state `"Normal"`，spriteSheets `[{file:"Normal.png",layout:"vertical",rows:2,columns:1}]`，canvas `{width:8,height:16}`，frameWidth 8，frameHeight 8，frameCount 2，frameDelaysMs `[100,125.5]`，hotspot `{x:2,y:3}`，source `{file:"Normal.cur",format:"cur"}`；`Normal.png` 字节 `00 01 02 03 FA FB`。
- `MousePointer/Text.json`：schemaVersion 2，state `"Text"`，spriteSheets `[{file:"Text.png",layout:"horizontal",rows:1,columns:2}]`，canvas `{width:16,height:8}`，frameWidth 8，frameHeight 8，frameCount 2，frameDelaysMs `[80,80]`，hotspot `{x:0,y:0}`，无 source；`Text.png` 字节 `FF 00 80`。
- 状态文件名 UTF-8 字节排序：`Normal.json` 在 `Text.json` 之前。

期望值：

```
contentFingerprint = 3480f32fcf999cd5ea3c8f7c88e09b894691866c6ba30d0fc664c54e18152f2d
derivationFingerprint = 294e83e7b5e4fc4c9d44886170dcd87a1fd6b33ae0bcf0565c9305f6b3a0d67f
```

当前实现测试：
- macOS：`macOS/MousePointerTests/CrossPlatformFingerprintTests.swift`
- Windows：`Windows/tests/MousePointer.Core.Tests/FingerprintTests.cs`

## 6. Linux 别名策略

为跨平台输出一致，所有平台的 Linux 导出都把角色别名写成**真实文件的硬拷贝**，不使用符号链接（Windows 无符号链接权限问题，zip 工具也可能丢失链接）。`cursors/` 中每个别名与主名逐字节一致；体积统计计入全部真实文件。macOS 与 Windows 导出器已统一。

## 7. 未来客户端清单

Linux / iOS / Android 客户端实现时：

1. 按第 2、3 节写一个纯函数库（不依赖 UI/文件格式细节），并用第 5 节黄金向量做单元测试。
2. 用 `derived.fingerprintVersion` 判断旧算法；无法识别的新版本应拒绝重建并提示升级客户端，不要覆盖 `derived`。
3. 读写 `posterBackground` 与 `workshop.customPosterFile` 时保留字段（即使 UI 暂不支持编辑）。
4. 遇到状态元数据中未知字段：本版指纹只包含上述字段；未来加入影响身份的字段必须升 v2。
