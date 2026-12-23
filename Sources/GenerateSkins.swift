import AppKit
import Foundation

// Generates built-in cat-ear skin packages with crisp @2x vector PNG assets.
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: GenerateSkins <output-Skins-directory>\n", stderr)
    exit(64)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fm = FileManager.default

func writePNG(width: Int, height: Int, to url: URL, draw: (CGContext, CGSize) -> Void) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { fatalError("Unable to create bitmap") }
    rep.size = NSSize(width: CGFloat(width) / 2, height: CGFloat(height) / 2)
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("Unable to create context") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: rep.size.width, height: rep.size.height))
    draw(cg, rep.size)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
    try data.write(to: url, options: .atomic)
}

func drawCatEars(cg: CGContext, size: CGSize, fur: NSColor, inner: NSColor, stroke: NSColor) {
    func drawEar(x0: CGFloat, peakX: CGFloat, peakY: CGFloat, x1: CGFloat, baseY: CGFloat) {
        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: x0, y: baseY))
        outer.addQuadCurve(to: CGPoint(x: peakX, y: peakY), control: CGPoint(x: x0 + (peakX - x0) * 0.25, y: peakY + 0.5))
        outer.addQuadCurve(to: CGPoint(x: x1, y: baseY), control: CGPoint(x: x1 - (x1 - peakX) * 0.25, y: peakY + 0.5))
        outer.closeSubpath()
        cg.addPath(outer)
        cg.setFillColor(fur.cgColor)
        cg.fillPath()
        cg.addPath(outer)
        cg.setStrokeColor(stroke.cgColor)
        cg.setLineWidth(1.2)
        cg.setLineJoin(.round)
        cg.strokePath()

        let earInner = CGMutablePath()
        let ix0 = x0 + 3.2, ix1 = x1 - 3.2, iPeakY = peakY - 4.0
        earInner.move(to: CGPoint(x: ix0, y: baseY + 0.6))
        earInner.addQuadCurve(to: CGPoint(x: peakX, y: iPeakY), control: CGPoint(x: ix0 + (peakX - ix0) * 0.2, y: iPeakY + 0.4))
        earInner.addQuadCurve(to: CGPoint(x: ix1, y: baseY + 0.6), control: CGPoint(x: ix1 - (ix1 - peakX) * 0.2, y: iPeakY + 0.4))
        earInner.closeSubpath()
        cg.addPath(earInner)
        cg.setFillColor(inner.cgColor)
        cg.fillPath()
    }
    // AppKit image coordinate origin is bottom-left.
    let baseY: CGFloat = 0.0
    drawEar(x0: 2.5, peakX: 10.5, peakY: size.height - 2.0, x1: 19.5, baseY: baseY)
    drawEar(x0: 24.5, peakX: 33.5, peakY: size.height - 2.0, x1: 41.5, baseY: baseY)
}

func drawBackground(cg: CGContext, size: CGSize, fill: NSColor, border: NSColor, radius: CGFloat) {
    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75)
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.addPath(path)
    cg.setFillColor(fill.cgColor)
    cg.fillPath()
    cg.addPath(path)
    cg.setStrokeColor(border.cgColor)
    cg.setLineWidth(1.2)
    cg.strokePath()
}

func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: alpha)
}

let presets: [(dir: String, manifest: [String: Any], fur: NSColor, inner: NSColor, stroke: NSColor, bg: NSColor, border: NSColor)] = [
    (
        "cat-ear-cream",
        [
            "id": "cat-ear-cream",
            "name": "奶猫耳朵",
            "background": "#FFFBF4",
            "border": "#E6CFAF",
            "borderWidth": 1,
            "cornerRadius": 10,
            "highlight": "#FFE3B8",
            "text": "#3B2D20",
            "highlightedText": "#2A1C10",
            "label": "#A68C73",
            "highlightedLabel": "#7A5736",
            "accent": "#F29D4B",
            "backgroundImage": "bg.png",
            "capInsets": ["top": 12, "left": 12, "bottom": 12, "right": 12],
            "topSpace": 14,
            "overlays": [
                [
                    "image": "cat_ears.png",
                    "anchor": "topLeft",
                    "width": 44,
                    "height": 18,
                    "offsetX": 12,
                    "offsetY": -13
                ]
            ]
        ],
        rgb(0xFFFBF4), rgb(0xF8B8C0), rgb(0xDFC19A), rgb(0xFFFBF4), rgb(0xE6CFAF)
    ),
    (
        "cat-ear-dark",
        [
            "id": "cat-ear-dark",
            "name": "黑猫耳朵",
            "background": "#1B1B1F",
            "border": "#3A3A44",
            "borderWidth": 1,
            "cornerRadius": 10,
            "highlight": "#3B82F6",
            "text": "#E5E5EA",
            "highlightedText": "#FFFFFF",
            "label": "#9090A0",
            "highlightedLabel": "#EBF3FF",
            "accent": "#3B82F6",
            "backgroundImage": "bg.png",
            "capInsets": ["top": 12, "left": 12, "bottom": 12, "right": 12],
            "topSpace": 14,
            "overlays": [
                [
                    "image": "cat_ears.png",
                    "anchor": "topLeft",
                    "width": 44,
                    "height": 18,
                    "offsetX": 12,
                    "offsetY": -13
                ]
            ]
        ],
        rgb(0x1B1B1F), rgb(0xE68EA0), rgb(0x454552), rgb(0x1B1B1F), rgb(0x3A3A44)
    )
]

for item in presets {
    let dir = root.appendingPathComponent(item.dir, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try writePNG(width: 88, height: 36, to: dir.appendingPathComponent("cat_ears.png")) { cg, size in
        drawCatEars(cg: cg, size: size, fur: item.fur, inner: item.inner, stroke: item.stroke)
    }
    try writePNG(width: 96, height: 96, to: dir.appendingPathComponent("bg.png")) { cg, size in
        drawBackground(cg: cg, size: size, fill: item.bg, border: item.border, radius: 10)
    }
    let json = try JSONSerialization.data(withJSONObject: item.manifest, options: [.prettyPrinted, .sortedKeys])
    try json.write(to: dir.appendingPathComponent("skin.json"), options: .atomic)
}
print("Generated \(presets.count) cat-ear skins in \(root.path)")
