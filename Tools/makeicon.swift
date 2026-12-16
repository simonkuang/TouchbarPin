import AppKit

guard CommandLine.arguments.count == 2 else {
    print("Usage: makeicon <output.png>")
    exit(2)
}

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

// Squircle clip
let inset: CGFloat = 40
let rect = CGRect(x: inset, y: inset, width: S - 2*inset, height: S - 2*inset)
let radius: CGFloat = 225
let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.addPath(squircle); ctx.clip()

// Background vertical gradient (indigo -> midnight blue)
let cs = CGColorSpaceCreateDeviceRGB()
let bgColors = [rgb(0.42, 0.36, 0.96), rgb(0.20, 0.20, 0.62), rgb(0.09, 0.11, 0.36)] as CFArray
let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: S/2, y: S), end: CGPoint(x: S/2, y: 0), options: [])

// Soft radial glow behind sun
let sunCenter = CGPoint(x: S/2, y: S*0.60)
let glowColors = [rgb(1.0, 0.82, 0.45, 0.55), rgb(1.0, 0.70, 0.30, 0.0)] as CFArray
let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter, endRadius: 320, options: [])

// Sun rays
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 30, color: rgb(1.0, 0.78, 0.40, 0.9))
ctx.setStrokeColor(rgb(1.0, 0.86, 0.55))
ctx.setLineWidth(26)
ctx.setLineCap(.round)
let rayInner: CGFloat = 118, rayOuter: CGFloat = 168
for i in 0..<8 {
    let a = CGFloat(i) * .pi / 4
    let p1 = CGPoint(x: sunCenter.x + cos(a)*rayInner, y: sunCenter.y + sin(a)*rayInner)
    let p2 = CGPoint(x: sunCenter.x + cos(a)*rayOuter, y: sunCenter.y + sin(a)*rayOuter)
    ctx.move(to: p1); ctx.addLine(to: p2); ctx.strokePath()
}
// Sun core
let coreColors = [rgb(1.0, 0.96, 0.82), rgb(1.0, 0.78, 0.38)] as CFArray
let coreGrad = CGGradient(colorsSpace: cs, colors: coreColors, locations: [0, 1])!
let coreRect = CGRect(x: sunCenter.x-92, y: sunCenter.y-92, width: 184, height: 184)
ctx.addEllipse(in: coreRect); ctx.clip()
ctx.drawLinearGradient(coreGrad, start: CGPoint(x: sunCenter.x, y: sunCenter.y+92), end: CGPoint(x: sunCenter.x, y: sunCenter.y-92), options: [])
ctx.restoreGState()

// Touch Bar strip with glow
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 45, color: rgb(1.0, 0.72, 0.30, 0.95))
let barW: CGFloat = 640, barH: CGFloat = 78
let barRect = CGRect(x: (S-barW)/2, y: S*0.27, width: barW, height: barH)
let barPath = CGPath(roundedRect: barRect, cornerWidth: barH/2, cornerHeight: barH/2, transform: nil)
ctx.addPath(barPath)
let barColors = [rgb(1.0, 0.84, 0.46), rgb(1.0, 0.62, 0.22)] as CFArray
let barGrad = CGGradient(colorsSpace: cs, colors: barColors, locations: [0, 1])!
ctx.clip()
ctx.drawLinearGradient(barGrad, start: CGPoint(x: 0, y: barRect.maxY), end: CGPoint(x: 0, y: barRect.minY), options: [])
ctx.restoreGState()

// Bright core line on the bar
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 16, color: rgb(1.0, 0.98, 0.85, 1.0))
ctx.setStrokeColor(rgb(1.0, 0.97, 0.86, 0.95))
ctx.setLineWidth(10); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: barRect.minX+60, y: barRect.midY))
ctx.addLine(to: CGPoint(x: barRect.maxX-60, y: barRect.midY))
ctx.strokePath()
ctx.restoreGState()

// Top sheen
ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
let sheenColors = [rgb(1,1,1,0.16), rgb(1,1,1,0.0)] as CFArray
let sheen = CGGradient(colorsSpace: cs, colors: sheenColors, locations: [0,1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: S/2, y: S), end: CGPoint(x: S/2, y: S*0.55), options: [])
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("icon written")
