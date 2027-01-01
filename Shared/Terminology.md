# 名称与术语指南

更新于 2026-12-28

简体中文统一写 **鼠标指针**。选择这个名称是为了契合中文用户的日常用语习惯，让用户一眼就能看懂应用管理的是什么。

英文标题和独立标签写 **Mouse Pointer**，句子中写 **mouse pointer**。繁体中文写 **滑鼠指標**，其他语言使用当地通用的完整名称。

产品名 `MousePointer` 连写。界面中的应用显示名由 [AppBrand](../macOS/MousePointer/Utilities/AppBrand.swift) 按语言提供。描述鼠标指针时使用完整名称，避免缩写成「指针」或添加「主题」「皮肤」「Theme」等后缀。

## 适用范围

- App 界面、菜单、按钮、设置、引导、帮助、通知和错误信息。
- 项目文件类型说明、导出模板、安装说明、脚本输出和应用自带的创意工坊文案。
- 源码注释、测试名称与自拟样例、开发文档、文件名及文档链接。
- 翻译资源、官网、更新日志、发布说明和 Steam 商店文案。

## 常用名称

| 使用场景 | 中文 | 英文界面标签 |
| --- | --- | --- |
| 库中的条目 | 鼠标指针 | Mouse Pointer |
| 编辑和文件管理 | 鼠标指针项目 | Mouse Pointer Project |
| 导航和页面标题 | 库 | Library |
| 需要明确库的内容 | 鼠标指针库 | Mouse Pointer Library |
| 状态 | 鼠标指针状态 | Mouse Pointer State |
| 大小 | 鼠标指针大小 | Mouse Pointer Size |
| 预览 | 鼠标指针预览 | Mouse Pointer Preview |
| 应用 | 应用鼠标指针 | Apply Mouse Pointer |
| 恢复 | 恢复系统鼠标指针 | Restore System Mouse Pointer |
| 新建 | 新建鼠标指针 | New Mouse Pointer |
| 文件 | 鼠标指针文件 | Mouse Pointer File |

## 保持原样的内容

- 系统 API、代码标识符和技术名称沿用原拼写，包括 `NSCursor`、`CGSCursor`、`CursorDisplayItem`、`CursorLibraryService`、`cursor`、`IDC_ARROW`、`IDC_IBEAM`、CUR、ANI 和 Xcursor。
- 保留现有文件格式、存储键、路径约定和模板占位符。Xcursor 主题目录、系统的「颜色与主题」菜单和 `{{主题名}}` 均有特定技术含义。
- 引用系统菜单时按系统原文书写。需要说明操作时，可引用到上一级菜单，再用统一术语描述操作，例如「在『系统设置 → 辅助功能 → 显示』中调整鼠标指针大小」。
- 原样保留 Steam 官方分类、远端作品标题、作者描述、标签、用户文件名和项目内容。测试和文档使用自拟样例。

## 修改与验收

1. 修改界面文字时，同步更新 `macOS/Translations/source.json` 和各语言的 JSON，运行 `python3 macOS/Translations/generate.py` 生成本地化资源。翻译用词见[翻译术语表](../macOS/Translations/GLOSSARY.md)。
2. 修改文档文件名时，同步更新 Markdown 链接、正文引用和源码注释中的路径。
3. 提交前检查变更中的术语和大小写，确认同一概念的写法一致，技术标识符、占位符和用户数据保持原样。
4. 涉及界面时，核对中英文显示及小尺寸窗口下的换行和截断。跨平台差异在变更说明中列出，并附上可复现的样例。
