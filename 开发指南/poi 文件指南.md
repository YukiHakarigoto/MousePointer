# poi 文件指南

“poi 文件”实际上只是扩展名为 poi 的 **zip 压缩包**，且包内文件用 **store（不压缩）** 方式存储。
**这是固定原则：`.poi` 始终保持 store，不启用压缩。**

当前格式版本为 **v2**（2026-10 起）。旧版 poi（v1，根目录直接放 `.cur/.ani`）仍可读取，
首次收尾保存时自动升级为 v2。

## 目录结构（v2）

```
项目名.poi
├── MousePointer.json          项目元数据 + 派生物校验信息
├── MousePointer/              唯一数据源：状态精灵图 + 状态 JSON
│   ├── Normal.png             垂直精灵图（例 32 × 32×8 = 32×256）
│   ├── Normal.json            该状态元数据
│   ├── Busy.png / Busy.json
│   └── ...
├── Windows/                   精简的 Windows 鼠标指针派生文件
│   ├── Normal.cur / Busy.ani
│   ├── install.inf
│   └── README.txt
├── Linux/                     与「导出为 Linux 鼠标指针」逐字节一致
│   ├── 安装说明.txt
│   ├── install.sh
│   └── <主题名>/
│       ├── index.theme
│       └── cursors/left_ptr、xterm、watch…
├── Cover.png                   有背景的工坊封面（根目录，解压一眼可见）
├── Details.png                 有背景的状态总览（根目录）
├── README.md                  三平台使用说明（Markdown，给不用 App 的人）
├── README.txt                 同内容纯文本版（去 Markdown 符号，记事本直接看）
└── original/                  导入时的原始文件备份
    └── 原始文件或 原始文件夹.zip
```

- `MousePointer/` 与 `MousePointer.json` 同名但类型不同（目录 / 文件），各文件系统都允许共存。
- `MousePointer/` 内的 PNG 与 JSON **成对出现**；没有 JSON 的 PNG 视为损坏，读取时忽略并记录告警。
- `Windows/`、`Linux/` 永远不作为读取数据源；它们只是可以随时重建的**分发产物**。
- `Cover.png` / `Details.png` 是工坊用的有背景封面与状态总览图：放在根目录便于直接查看；
  上传工坊时仍走预览图上传通道，**不放进发布的 `pointer.poi`**，也不进 Windows/Linux 导出。
- 编辑期间只写 `MousePointer/`；`Windows/`、`Linux/` 只在**收尾**（点「完成」、关窗、退出、导出、发布前）更新。

## 数据源（MousePointer/）

- 每个状态 = 一张 PNG 精灵图 + 一个同名 JSON。
- 精灵图默认**垂直排列**（macOS 注册需要这种形态）；支持横向，读取时按 `layout` 兼容。
- 帧数、单帧尺寸、每帧延时、热点、画布尺寸、导入来源都在 JSON 里，见[共享格式说明](../Shared/Format/POI-v2.md)。
- 单张精灵图过高/过大时按规则分片成 `Normal-1.png`、`Normal-2.png`，JSON 用 `spriteSheets` 描述。
- 只有 JSON 没有 PNG 同样视为损坏。

## 根元数据（MousePointer.json）

在原有项目信息（名称、作者、标签、工坊信息等）基础上新增：

| 字段 | 说明 |
| --- | --- |
| `schemaVersion` | 当前为 `2` |
| `states` | 状态名索引（权威来源仍是 `MousePointer/*.json`） |
| `derived.sourceHash` | 跨平台派生指纹（v1，语义化内容 + 共享规范版本 + 预览背景/自选封面；见 [指纹规范](../Shared/Format/Fingerprints-v1.md)） |
| `derived.fingerprintVersion` | 指纹规范版本；缺省视为旧算法，当前为 1 |
| `derived.converterVersion` | 转换器版本；升级后自动重建派生物 |
| `derived.generatedAt` / `windows` / `linux` | 各派生物的生成信息 |

`derived` 缺失或 `sourceHash` 不匹配 = 派生物过期，本地补齐即可，**不是错误**。

## Windows/ 目录

- 每个状态一个 `.cur`（单帧）或 `.ani`（多帧），文件名用规范状态名。
- 为控制 `.poi` 体积，包内 Windows 派生文件刻意只使用 `32 / 48 / 64` 像素三档。大尺寸会按像素面积和动画帧数增加体积。不要将独立导出的高清档位写回包内，也不要据此缩小 `MousePointer/` 的项目原图。
- 独立「导出为 Windows 鼠标指针」从 `MousePointer/` 重新生成，候选档位为 `32 / 48 / 64 / 96 / 128 / 192 / 256`。两种输出都只选不超过画布边长的档位，小于 32 像素时保留原尺寸。
- 两种输出均使用带透明度的 32 位 BGRA 位图，保留半透明边缘。每档按画布比例换算热点，动画保持播放顺序和各帧时长。
- 必须带 `install.inf`；`install.inf` 的生成规则见《inf 文件指南》。
- `README.txt` 说明两种安装方式：
  - 右键 `install.inf` → 安装（复制到 `C:\Windows\Cursors`，需管理员）
  - 设置 → 辅助功能 → 鼠标指针 → 逐个「浏览」选择（不需要管理员）

## Linux/ 目录

- 文件格式是 **Xcursor**（`Xcur` 二进制），不是 `.cur/.ani`。
- 目录结构为 `<主题名>/index.theme` + `<主题名>/cursors/<角色名>`。
- 尺寸档只生成 GNOME 默认的 `24`：Linux 分发包是 `.poi` 的"够用"附加价值，
  不为此扩大项目体积；完美尺寸体验用 App 应用鼠标指针。
- 动画帧在同一 nominal 尺寸下顺序存放，每帧带毫秒延时。
- `install.sh` 把主题复制到 `${XDG_DATA_HOME:-$HOME/.local/share}/icons` 并打开该目录；
  `安装说明.txt` 写明目标路径与 GNOME/KDE 的选择入口。
- 体积参考（17 状态 × 8 帧 × 32px）：master 57KB、Windows 406KB、Linux 306KB、完整 poi ≈ 1.2MB。
- 不生成「~/.local/share/icons 符号链接」：zip 内符号链接跨解压工具不可靠、`~` 无法展开，
  解压动作也不应直接写用户家目录。

## original/ 目录

- 只在**导入**时生成：用户导入的文件夹压成 `original/<文件夹名>.zip`，导入的 zip 原样放进去。
- 已经是 poi 的文件再导入时**不再包一层**，直接作为项目使用。
- 只作备份，**不参与**应用鼠标指针、导出、发布；用户编辑后也不会更新。
- 用途：将来转换逻辑改进后，可以从备份重新处理。

## 命名规则

| 场景 | 规则 |
| --- | --- |
| 导入 | 沿用来源名称，**保留大小写**（`Foo.zip` → `Foo.poi`） |
| 导出 | `名称-作者.poi`；作者为空 → `名称.poi` |
| 重名 | 在项目名后加序号：`名称 2-作者.poi` |
| 清洗 | 去掉 `/`、`:`、控制字符与首尾空格/点号，限长 |

## 导出/发布时的内容

| 场景 | 内容 |
| --- | --- |
| 本地导出 `.poi`（完整版） | `MousePointer.json` + `MousePointer/` + `Windows/` + `Linux/` + `Cover.png` + `Details.png` + `README.md` + `README.txt`（不含 `original/`） |
| 导出 Windows 鼠标指针 | 直接从项目帧生成高清文件夹，不改变包内 `Windows/` |
| 导出 Linux 鼠标指针 | 与包内 `Linux/` 完全一致（打包成 zip） |
| 上传创意工坊 | **精简版**：只含 `MousePointer.json` + `MousePointer/`（不含 Windows/、Linux/、封面/详情图、original/、README） |

- 发布用精简版在发布时临时生成，不修改本地项目文件。
- 下载/复制到本地后，`derived` 为空 → 首次收尾保存时自动补齐 `Windows/`、`Linux/`。
- 工坊内容只服务 App 用户，因此不内嵌两平台派生物，体积更小（通常 1~3MB）。

## 三平台说明文件从哪来

根目录 `README.md`、`Windows/README.txt`、`Linux/安装说明.txt` 的文案统一来自
**开发 → 使用说明**（需开启开发者模式）：

- **公共说明**：三份文件共享的介绍部分，顺序是先作者与作品、再 MousePointer 与 Steam 商店页；
- 三个平台模板里可用占位符：
  - `{{公共说明}}`：引用公共说明全文；
  - `{{主题名}}`：当前主题名；
  - `{{作者}}`：作者名（未填写时显示「未署名」）；
  - `{{作者链接}}`：作者主页链接（为空时整行消失）；
  - `{{作品简介}}`：项目说明（未填写时显示占位提示）；
  - `{{版本}}`：版本号；
  - `{{标签}}`：标签（「、」分隔，无标签显示「无」）；
  - `{{作品链接}}`：项目发布/宣传页链接（为空时整行消失）；
  - `{{创意工坊链接}}`：作品的 Steam 创意工坊页面链接（未发布时整行消失）；
  - `{{许可证}}`：许可证标题与全文链接；
  - `{{Linux目录名}}`：清洗后的 Linux 主题目录名。
- 修改后自动保存；新的收尾/导出会重新生成这些文件（模板内容也计入派生哈希，
  已有项目下次收尾会自动更新说明文案）。
- 根目录同时生成 `README.md`（Markdown）与 `README.txt`（纯文本）；`Windows/README.txt`
  与 `Linux/安装说明.txt` 也会自动去掉 Markdown 符号（标题、**、反引号、链接等），方便用户直接用记事本查看。
  开发页预览里的「TXT 纯文本预览」可以看到去符号后的效果。
