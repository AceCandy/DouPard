import Cocoa
import CoreGraphics

let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// 1. Standard macOS continuous squircle: 824x824 centered inside 1024x1024
let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let iconPath = NSBezierPath(roundedRect: iconRect, xRadius: 186, yRadius: 186).cgPath

// Ambient drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 44, color: rgba(0.05, 0.12, 0.32, 0.30))
ctx.addPath(iconPath)
ctx.setFillColor(rgba(0.14, 0.42, 0.98, 1.0))
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle
ctx.saveGState()
ctx.addPath(iconPath)
ctx.clip()

// 2. Clean luminous sapphire-azure-indigo gradient (zero radial-dot artifacts)
let baseGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        rgba(0.13, 0.23, 0.74, 1.0),
        rgba(0.15, 0.45, 0.98, 1.0),
        rgba(0.28, 0.72, 1.00, 1.0)
    ] as CFArray,
    locations: [0.0, 0.55, 1.0]
)!
ctx.drawLinearGradient(
    baseGrad,
    start: CGPoint(x: iconRect.maxX, y: iconRect.minY),
    end: CGPoint(x: iconRect.minX, y: iconRect.maxY),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Smooth top-left atmospheric glow
let auraTopLeft = CGGradient(
    colorsSpace: cs,
    colors: [
        rgba(0.62, 0.92, 1.00, 0.50),
        rgba(0.32, 0.74, 1.00, 0.16),
        rgba(0.20, 0.50, 1.00, 0.0)
    ] as CFArray,
    locations: [0.0, 0.45, 1.0]
)!
ctx.drawRadialGradient(
    auraTopLeft,
    startCenter: CGPoint(x: iconRect.minX + 160, y: iconRect.maxY - 120),
    startRadius: 0,
    endCenter: CGPoint(x: iconRect.minX + 160, y: iconRect.maxY - 120),
    endRadius: 560,
    options: [.drawsBeforeStartLocation]
)

// Smooth bottom-right violet-indigo depth
let auraBottomRight = CGGradient(
    colorsSpace: cs,
    colors: [
        rgba(0.40, 0.22, 0.95, 0.52),
        rgba(0.26, 0.22, 0.86, 0.16),
        rgba(0.16, 0.24, 0.75, 0.0)
    ] as CFArray,
    locations: [0.0, 0.50, 1.0]
)!
ctx.drawRadialGradient(
    auraBottomRight,
    startCenter: CGPoint(x: iconRect.maxX - 80, y: iconRect.minY + 90),
    startRadius: 0,
    endCenter: CGPoint(x: iconRect.maxX - 80, y: iconRect.minY + 90),
    endRadius: 540,
    options: [.drawsBeforeStartLocation]
)

// 3. Minimal elevated frosted-glass sheet (clean silhouette, generous breathing room)
let cardRect = CGRect(x: 238, y: 262, width: 530, height: 500)
let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 108, yRadius: 108).cgPath

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgba(0.04, 0.12, 0.38, 0.26))
ctx.addPath(cardPath)
ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.15))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()
let glassGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        rgba(1.0, 1.0, 1.0, 0.09),
        rgba(1.0, 1.0, 1.0, 0.27)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(
    glassGrad,
    start: CGPoint(x: cardRect.midX, y: cardRect.minY),
    end: CGPoint(x: cardRect.midX, y: cardRect.maxY),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
ctx.restoreGState()

// Fine top-biased specular glass border
ctx.saveGState()
ctx.addPath(cardPath)
ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.34))
ctx.setLineWidth(2.5)
ctx.strokePath()
ctx.restoreGState()

// 4. Clean highlighted selection pill + refined minimal text bars
let selPill = CGRect(x: 304, y: 562, width: 398, height: 112)
let selPath = NSBezierPath(roundedRect: selPill, xRadius: 36, yRadius: 36).cgPath
ctx.saveGState()
ctx.addPath(selPath)
ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.24))
ctx.fillPath()
ctx.restoreGState()

// Primary crisp white text pill inside selection
let line1 = CGRect(x: 338, y: 595, width: 330, height: 46)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: rgba(0.06, 0.16, 0.48, 0.16))
ctx.addPath(NSBezierPath(roundedRect: line1, xRadius: 23, yRadius: 23).cgPath)
ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.98))
ctx.fillPath()
ctx.restoreGState()

// Second line
let line2 = CGRect(x: 312, y: 462, width: 254, height: 42)
ctx.saveGState()
ctx.addPath(NSBezierPath(roundedRect: line2, xRadius: 21, yRadius: 21).cgPath)
ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.60))
ctx.fillPath()
ctx.restoreGState()

// Third quiet line
let line3 = CGRect(x: 312, y: 374, width: 172, height: 38)
ctx.saveGState()
ctx.addPath(NSBezierPath(roundedRect: line3, xRadius: 19, yRadius: 19).cgPath)
ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.34))
ctx.fillPath()
ctx.restoreGState()

// 5. Sculpted luminous 4-point AI star with crisp bevel feel
func drawSpark(center: CGPoint, outerR: CGFloat, innerR: CGFloat) {
    let p = CGMutablePath()
    let top = CGPoint(x: center.x, y: center.y + outerR)
    let right = CGPoint(x: center.x + outerR, y: center.y)
    let bottom = CGPoint(x: center.x, y: center.y - outerR)
    let left = CGPoint(x: center.x - outerR, y: center.y)

    p.move(to: top)
    p.addQuadCurve(to: right, control: CGPoint(x: center.x + innerR, y: center.y + innerR))
    p.addQuadCurve(to: bottom, control: CGPoint(x: center.x + innerR, y: center.y - innerR))
    p.addQuadCurve(to: left, control: CGPoint(x: center.x - innerR, y: center.y - innerR))
    p.addQuadCurve(to: top, control: CGPoint(x: center.x - innerR, y: center.y + innerR))
    p.closeSubpath()

    // Luminous halo
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 34, color: rgba(0.48, 0.86, 1.0, 0.68))
    ctx.addPath(p)
    ctx.setFillColor(rgba(1.0, 1.0, 1.0, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle cool-white sculptural gradient
    ctx.saveGState()
    ctx.addPath(p)
    ctx.clip()
    let g = CGGradient(
        colorsSpace: cs,
        colors: [
            rgba(0.86, 0.95, 1.0, 1.0),
            rgba(1.00, 1.00, 1.0, 1.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(g, start: bottom, end: top, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

drawSpark(center: CGPoint(x: 688, y: 390), outerR: 130, innerR: 20)
drawSpark(center: CGPoint(x: 766, y: 504), outerR: 38, innerR: 7)

// 6. Delicate outer inner-rim specular highlight
ctx.saveGState()
ctx.addPath(iconPath)
ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.25))
ctx.setLineWidth(4.5)
ctx.strokePath()
ctx.restoreGState()

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: "/tmp/doubao_icon_v4.png"))
print("ICON_V4_CLEAN_OK")
