//
//  ThemeColorSampler.swift
//  MousePointer
//
//  从鼠标指针项目中提取主色调，用于生成 Steam 线上展示用的不透明预览图。
//
//  设计目标：
//  - 背景色**来自鼠标指针本身**，和主题风格一致；
//  - 背景必须和鼠标指针有足够明度差，保证鼠标指针轮廓、颜色仍然可辨；
//  - 拿不到彩色信息时退回中性灰，不要出现奇怪的偏色。
//

import AppKit

/// 一个 sRGB 颜色（不依赖 NSColor，方便测试与比较）
nonisolated struct RGBColor: Equatable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// 相对亮度（sRGB → 线性后按 0.2126/0.7152/0.0722 加权）
    var relativeLuminance: CGFloat {
        func linear(_ v: CGFloat) -> CGFloat {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// 主题预览图的背景配色
nonisolated struct ThemeColorPalette: Equatable {
    /// 渐变顶部颜色
    let backgroundTop: RGBColor
    /// 渐变底部颜色
    let backgroundBottom: RGBColor
    /// 是否选了浅色背景（鼠标指针偏暗时）
    let usesLightBackground: Bool
    /// 鼠标指针主体的平均亮度（0…1），调试/测试用
    let cursorLuminance: CGFloat

    /// 根据鼠标指针帧提取背景配色。
    ///
    /// 算法：
    /// 1. 把所有状态的第一帧缩到 24×24 采样，忽略透明像素；
    /// 2. 按「饱和度越高权重越大」统计色相直方图，取峰值作为主色相；
    /// 3. 背景明度选在鼠标指针平均亮度的**反方向**（鼠标指针亮→深底，鼠标指针暗→浅底），
    ///    并保证两者亮度差足够大；
    /// 4. 背景饱和度取主题平均饱和度的一半左右并设上限，避免背景比鼠标指针还抢眼；
    /// 5. 主色相信息太弱（近似黑白主题）时退回中性灰。
    static func make(from items: [CursorDisplayItem]) -> ThemeColorPalette {
        var hueWeights = [CGFloat](repeating: 0, count: 36)
        var luminanceSum: CGFloat = 0
        var saturationSum: CGFloat = 0
        var totalWeight: CGFloat = 0

        for item in items {
            // 动图取前两帧就够代表整体色调了
            for frame in item.frames.prefix(2) {
                for sample in sampleColors(from: frame) {
                    let weight = sample.weight
                    totalWeight += weight
                    luminanceSum += sample.luminance * weight
                    saturationSum += sample.saturation * weight
                    let bucket = min(35, max(0, Int(sample.hue * 36)))
                    hueWeights[bucket] += weight
                }
            }
        }

        let cursorLuminance = totalWeight > 0 ? luminanceSum / totalWeight : 0.5
        let averageSaturation = totalWeight > 0 ? saturationSum / totalWeight : 0

        // 主色相：权重最高的桶；权重太小时视为无彩色主题
        var dominantHue: CGFloat?
        if let peak = hueWeights.max(), peak > 0.5, totalWeight > 1 {
            let bucket = hueWeights.firstIndex(of: peak) ?? 0
            dominantHue = (CGFloat(bucket) + 0.5) / 36
        }

        // 背景明度：选和鼠标指针亮度差更大的一侧
        let darkL: CGFloat = 0.16
        let lightL: CGFloat = 0.88
        let useLight = abs(lightL - cursorLuminance) > abs(cursorLuminance - darkL)
        let baseLightness = useLight ? lightL : darkL

        // 背景饱和度：比鼠标指针低，纯黑/纯白主题直接 0
        var backgroundSaturation: CGFloat = 0
        if dominantHue != nil {
            backgroundSaturation = min(0.42, max(0.12, averageSaturation * 0.55))
            if useLight { backgroundSaturation = min(backgroundSaturation, 0.32) }
        }

        let hue = dominantHue ?? 0
        let top = hslToRGB(hue: hue,
                           saturation: backgroundSaturation,
                           lightness: min(0.98, max(0.04, baseLightness + 0.02)))
        let bottom = hslToRGB(hue: hue,
                              saturation: backgroundSaturation,
                              lightness: min(0.98, max(0.04, baseLightness - 0.02)))

        return ThemeColorPalette(backgroundTop: top,
                                 backgroundBottom: bottom,
                                 usesLightBackground: useLight,
                                 cursorLuminance: cursorLuminance)
    }

    /// H/S/L → 颜色（不含渐变）
    static func color(hue: Double, saturation: Double, lightness: Double) -> RGBColor {
        hslToRGB(hue: CGFloat(min(1, max(0, hue))),
                 saturation: CGFloat(min(1, max(0, saturation))),
                 lightness: CGFloat(min(1, max(0, lightness))))
    }

    /// 按作者手动填的 H/S/L 生成背景（渐变幅度与自动一致）
    static func manual(hue: Double, saturation: Double, lightness: Double) -> ThemeColorPalette {
        let h = CGFloat(min(1, max(0, hue)))
        let s = CGFloat(min(1, max(0, saturation)))
        let l = CGFloat(min(0.96, max(0.04, lightness)))
        return ThemeColorPalette(
            backgroundTop: hslToRGB(hue: h, saturation: s,
                                    lightness: min(0.98, l + 0.02)),
            backgroundBottom: hslToRGB(hue: h, saturation: s,
                                       lightness: min(0.98, max(0.04, l - 0.02))),
            usesLightBackground: l > 0.5,
            cursorLuminance: 0
        )
    }

    /// 颜色 → `#RRGGBB`（大写）
    static func hexString(from color: RGBColor) -> String {
        func channel(_ value: CGFloat) -> Int {
            Int((min(1, max(0, value)) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X",
                      channel(color.red), channel(color.green), channel(color.blue))
    }

    /// `#RRGGBB` / `RRGGBB` / `#RGB` → 颜色；解析失败返回 nil
    static func color(fromHex raw: String) -> RGBColor? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if text.hasPrefix("#") { text.removeFirst() }
        if text.hasPrefix("0X") { text.removeFirst(2) }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
        }
        guard text.count == 6,
              text.allSatisfy({ $0.isHexDigit }),
              let value = UInt32(text, radix: 16) else { return nil }
        return RGBColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                        green: CGFloat((value >> 8) & 0xFF) / 255,
                        blue: CGFloat(value & 0xFF) / 255)
    }

    /// 从图片的某个归一化位置取色（point 的 (0,0) 是图片左上角，1,1 是右下角）。
    /// 用于「从状态总览取色」：界面把点击坐标换算成归一化坐标后调用。
    static func color(atNormalized point: CGPoint, in image: NSImage) -> RGBColor? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        guard width > 0, height > 0 else { return nil }

        let nx = min(0.9999, max(0, point.x))
        let ny = min(0.9999, max(0, point.y))
        let x = Int(nx * CGFloat(width))
        // NSBitmapImageRep 的像素行从顶部往下数
        let y = Int(ny * CGFloat(height))
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        guard color.alphaComponent > 0.05 else { return nil }
        return RGBColor(red: color.redComponent,
                        green: color.greenComponent,
                        blue: color.blueComponent,
                        alpha: color.alphaComponent)
    }

    /// 从颜色反解 H/S/L（把 HSB 的 B 换算成 HSL 的 L），供滑块回填
    static func hslComponents(of color: RGBColor) -> (hue: Double, saturation: Double, lightness: Double) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        color.nsColor.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        let lightness = b * (1 - s / 2)
        let saturation: CGFloat
        if lightness <= 0 || lightness >= 1 {
            saturation = 0
        } else {
            saturation = (b - lightness) / min(lightness, 1 - lightness)
        }
        return (Double(h), Double(saturation), Double(lightness))
    }

    /// 按项目设置出背景：自动取色，或作者手动的 H/S/L
    static func palette(from items: [CursorDisplayItem],
                        background: PosterBackground?) -> ThemeColorPalette {
        guard let background, !background.automatic else {
            return make(from: items)
        }
        return manual(hue: background.hue,
                      saturation: background.saturation,
                      lightness: background.lightness)
    }

    // MARK: - 采样

    private struct ColorSample {
        var hue: CGFloat
        var saturation: CGFloat
        var luminance: CGFloat
        var weight: CGFloat
    }

    /// 把一帧缩到 24×24 后逐像素采样；权重 = alpha ×（0.2 + 饱和度）
    private static func sampleColors(from image: NSImage) -> [ColorSample] {
        let side = 24
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return [] }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
                   from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        var samples: [ColorSample] = []
        samples.reserveCapacity(side * side)
        for y in 0..<side {
            for x in 0..<side {
                guard let raw = rep.colorAt(x: x, y: y),
                      let color = raw.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.15 else { continue }

                var hue: CGFloat = 0
                var saturation: CGFloat = 0
                var brightness: CGFloat = 0
                color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)

                let rgb = RGBColor(red: color.redComponent,
                                   green: color.greenComponent,
                                   blue: color.blueComponent,
                                   alpha: color.alphaComponent)
                let weight = color.alphaComponent * (0.2 + saturation)
                samples.append(ColorSample(hue: hue,
                                           saturation: saturation,
                                           luminance: rgb.relativeLuminance,
                                           weight: weight))
            }
        }
        return samples
    }

    // MARK: - HSL → RGB

    private static func hslToRGB(hue: CGFloat, saturation: CGFloat, lightness: CGFloat) -> RGBColor {
        guard saturation > 0 else {
            return RGBColor(red: lightness, green: lightness, blue: lightness)
        }
        let q = lightness < 0.5
            ? lightness * (1 + saturation)
            : lightness + saturation - lightness * saturation
        let p = 2 * lightness - q
        func channel(_ t: CGFloat) -> CGFloat {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6 }
            return p
        }
        return RGBColor(red: channel(hue + 1.0 / 3.0),
                        green: channel(hue),
                        blue: channel(hue - 1.0 / 3.0))
    }
}
