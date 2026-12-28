// ZAKAR 별 아이콘을 모든 앱의 크기로 만든다. 원본은 Dual Brain(ZAKAR 노드 지도)의 아이콘.
// 사용: swift Tools/AppIcon/make_icons.swift [Android 프로젝트 경로]   (저장소 루트에서)
import AppKit

let here = "Tools/AppIcon"
let background = NSColor(srgbRed: 0x1B / 255, green: 0x17 / 255, blue: 0x35 / 255, alpha: 1)

func polygons(_ name: String) -> [(NSColor, [CGPoint])] {
    let svg = try! String(contentsOfFile: "\(here)/\(name)", encoding: .utf8)
    let pattern = try! NSRegularExpression(pattern: ##"<polygon fill="#([0-9A-F]{6})" points="([^"]+)""##)
    return pattern.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).map { m in
        let hex = Int(svg[Range(m.range(at: 1), in: svg)!], radix: 16)!
        let color = NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        let points = svg[Range(m.range(at: 2), in: svg)!].split(separator: " ").map { pair in
            let v = pair.split(separator: ",").map { CGFloat(Double($0)!) }
            return CGPoint(x: v[0], y: v[1])
        }
        return (color, points)
    }
}
let star = polygons("star.svg"), smallStar = polygons("star-small.svg")

enum Shape { case square, rounded, macOS, none }

/// 네 배로 그린 뒤 줄여 면 사이의 실금을 없앤다.
func render(_ size: Int, _ shape: Shape, art: CGFloat = 0.78) -> CGImage {
    func context(_ n: Int, opaque: Bool) -> CGContext {
        CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    }
    let n = size * 4, big = context(n, opaque: shape == .square), s = CGFloat(n)
    // Mac 아이콘 규격: 1024 가운데 824가 둥근 사각형
    let small = size <= 32
    let box = shape == .macOS && !small ? CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 100 / 1024, dy: s * 100 / 1024)
                                        : CGRect(x: 0, y: 0, width: s, height: s)
    big.setFillColor(background.cgColor)
    switch shape {
    case .square: big.fill(box)
    case .rounded, .macOS:
        let r = box.width * 0.225
        big.addPath(CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)); big.fillPath()
    case .none: break
    }
    let shapes = small ? smallStar : star
    let all = shapes.flatMap { $0.1 }
    let mid = CGPoint(x: 50, y: (all.map(\.y).min()! + all.map(\.y).max()!) / 2)
    let k = box.width / 100 * (small ? 1 : art)
    for (color, points) in shapes {
        big.setFillColor(color.cgColor)
        big.addLines(between: points.map { CGPoint(x: box.midX + ($0.x - mid.x) * k, y: box.midY - ($0.y - mid.y) * k) })
        big.fillPath()
    }
    let out = context(size, opaque: shape == .square)
    out.interpolationQuality = .high
    out.draw(big.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
    return out.makeImage()!
}

func png(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])! }
func save(_ path: String, _ size: Int, _ shape: Shape, art: CGFloat = 0.78) {
    try! png(render(size, shape, art: art)).write(to: URL(fileURLWithPath: path))
    print(path)
}

save("ZAKAR/Assets.xcassets/AppIcon.appiconset/ZAKAR XCODE.png", 1024, .square)
save("ZAKAR/Assets.xcassets/AppLogo.imageset/ZAKAR XCODE.png", 512, .square)
for app in ["ZAKARMac", "ZAKARAdmin"] {
    for n in [16, 32, 64, 128, 256, 512, 1024] { save("\(app)/Assets.xcassets/AppIcon.appiconset/icon_\(n).png", n, .macOS) }
}
save("Windows/assets/icon.png", 256, .square)

// Windows .ico: 크기별 PNG를 묶은 파일
let sizes = [16, 24, 32, 48, 64, 128, 256], images = sizes.map { png(render($0, .rounded)) }
var ico = Data(), offset = 6 + 16 * sizes.count
func put(_ v: Int, _ bytes: Int) { for i in 0..<bytes { ico.append(UInt8(v >> (8 * i) & 255)) } }
put(0, 2); put(1, 2); put(sizes.count, 2)
for (n, data) in zip(sizes, images) {
    put(n % 256, 1); put(n % 256, 1); put(0, 2); put(1, 2); put(32, 2); put(data.count, 4); put(offset, 4)
    offset += data.count
}
images.forEach { ico.append($0) }
try! ico.write(to: URL(fileURLWithPath: "Windows/windows/runner/resources/app_icon.ico"))

if CommandLine.arguments.count > 1 {
    let android = CommandLine.arguments[1]
    save("\(android)/assets/icon/icon_legacy.png", 1024, .rounded)
    save("\(android)/assets/icon/icon_adaptive_fg.png", 1024, .none)
    save("\(android)/assets/images/app_logo.png", 512, .square)
}
