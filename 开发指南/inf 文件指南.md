当导入的文件夹没有 inf 文件时，文件夹内已有的鼠标指针名称如何生成对应 inf 文件的映射：

| 可能的各种名称（可能会有大小写、有无空格、差几个字母的些许不同，请尽可能适配）            | Windows 系统内名称   |
| -------------------------------------------------- | --------------- |
| Normal、Normal select、Arrow、Pointer                 | IDC_ARROW       |
| Text、Text select、IBeam                             | IDC_IBEAM       |
| Busy、Wait                                          | IDC_WAIT        |
| Precision、Precision select、crosshair、precisionhair | IDC_CROSS       |
| Alternate、Alternate select、UpArrow                 | IDC_UPARROW     |
| Diagonal 1、Diagonal resize 1、SizeNWSE、dgn1         | IDC_SIZENWSE    |
| Diagonal 2、Diagonal resize 2、SizeNESW、dgn2         | IDC_SIZENESW    |
| Horizontal、Horizontal resize、SizeWE、horz           | IDC_SIZEWE      |
| Vertical、Vertical resize、SizeNS、vert               | IDC_SIZENS      |
| Move、SizeAll、                                      | IDC_SIZEALL     |
| Unavailable、No                                     | IDC_NO          |
| Link、Link select、Hand                              | IDC_HAND        |
| Work、Working、Working in background                 | IDC_APPSTARTING |
| Help、Help select                                   | IDC_HELP        |
| Location、Location select、Pin                       | IDC_PIN         |
| Person、Person select                               | IDC_PERSON      |
| Handwriting、NWPen                             | %handwriting% 或 %hand% |
| ZoomIn、Zoom In                                     | IDC_ZOOMIN      |
| ZoomOut、Zoom Out                                   | IDC_ZOOMOUT     |
| Copy                                               | IDC_COPY        |
| Grab、Open hand                                     | IDC_GRAB        |
| Grabbing、Close hand                                | IDC_GRABBING    |

## 生成 inf 时 [Scheme.Reg] 的顺序

必须与 Windows「鼠标属性 → 指针」列表一致，顺序写错会让两个状态在 Windows 上互换。

```
pointer, help, working, busy, precision, text, hand,
unavailable, vert, horz, dgn1, dgn2, move, alternate, link, pin, person
```

共 17 项。注意 `help`（帮助选择）在第 2 位、`working`（在后台工作）在第 3 位。命名样例见 [PointerNames.json](../Shared/Fixtures/PointerNames.json)。

## 读取第三方安装方案

macOS 导入时优先按 `[Wreg]` 的注册表角色分配鼠标指针。没有指定的角色按 `[Scheme.Reg]` 的固定位置补齐，空位置仍占一项。路径可以直接写文件名，也可以引用 `[Strings]` 中作者自定义的变量。只读取文件名和方案数据，不执行安装脚本。

变量名本身不决定状态。例如第 3 个位置的 `%slot_C%` 若在 `[Strings]` 里指向 `unknown1.ani`，这个文件就对应在后台工作。忽略目录、方案名和数字占位符，包括 `%SCHEME_NAME%`、`%CUR_DIR%` 和 `%10%`。自定义变量需要指向 CUR 或 ANI 文件。区分同名的 `.cur` 与 `.ani`，其余文件按[导入指南](鼠标指针导入指南.md)处理。
