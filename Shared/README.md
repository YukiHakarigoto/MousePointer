# 跨平台开发

这里保存两个客户端共同遵守的文件格式、用词和验收样例。平台代码各自实现，应用发布包无需附带此目录。

| 文件 | 维护内容 |
| --- | --- |
| [POI-v2.md](Format/POI-v2.md) | 项目容器、状态元数据、导出目录 |
| [Fingerprints-v1.md](Format/Fingerprints-v1.md) | 如何判断派生文件是否过期 |
| [Fingerprint-v1.json](Fixtures/Fingerprint-v1.json) | 两端读写相同输入，校验内容和派生指纹。样例使用固定的短字节串，不用作可解码图片 |
| [PointerNames.json](Fixtures/PointerNames.json) | 15 组混合语言文件名与预期状态，数组顺序也用于验证热点和动画帧数 |
| [Terminology.md](Terminology.md) | 产品名、界面文案和翻译约定 |

## 一次跨平台修改

例如新增一种文件名别名，先把输入和预期状态加入 `PointerNames.json`，再更新各端识别逻辑。分别运行 Swift 的 `CursorFilenameRecognitionTests` 和 C# 的 `CursorAlignmentTests`。如果涉及文件格式，还要验证两个方向的打开、编辑、保存和重开，检查热点与每帧时长。

修改指纹输入或排序方式时，保留旧样例并新增版本。避免只改预期值来消除测试失败。新增平台沿用同级目录和这些测试数据，系统接口与工程设置留在平台目录中。
