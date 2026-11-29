import AppKit
import CoreGraphics
import Foundation
guard CommandLine.arguments.count == 2 else { fatalError("output path required") }
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("cannot create icon context")
}
let colors = [
    CGColor(red: 0.035, green: 0.10, blue: 0.25, alpha: 1),
    CGColor(red: 0.10, green: 0.43, blue: 0.88, alpha: 1)
] as CFArray
let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0),
                       end: CGPoint(x: size, y: size), options: [])
let shield = CGMutablePath()
shield.move(to: CGPoint(x:512,y:820)); shield.addLine(to: CGPoint(x:690,y:720))
shield.addLine(to: CGPoint(x:750,y:560)); shield.addLine(to: CGPoint(x:750,y:330))
shield.addLine(to: CGPoint(x:512,y:235)); shield.addLine(to: CGPoint(x:274,y:330))
shield.addLine(to: CGPoint(x:274,y:560)); shield.addLine(to: CGPoint(x:334,y:720))
shield.closeSubpath()
ctx.addPath(shield); ctx.setFillColor(CGColor(red:0.94,green:0.97,blue:1,alpha:1)); ctx.fillPath()
let inner = CGMutablePath()
inner.move(to: CGPoint(x:512,y:745)); inner.addLine(to: CGPoint(x:635,y:675))
inner.addLine(to: CGPoint(x:680,y:545)); inner.addLine(to: CGPoint(x:680,y:370))
inner.addLine(to: CGPoint(x:512,y:305)); inner.addLine(to: CGPoint(x:344,y:370))
inner.addLine(to: CGPoint(x:344,y:545)); inner.addLine(to: CGPoint(x:389,y:675))
inner.closeSubpath()
ctx.addPath(inner); ctx.setFillColor(CGColor(red:0.06,green:0.25,blue:0.52,alpha:1)); ctx.fillPath()
let check = CGMutablePath()
check.move(to: CGPoint(x:410,y:520)); check.addLine(to: CGPoint(x:485,y:445))
check.addLine(to: CGPoint(x:625,y:590))
ctx.addPath(check); ctx.setStrokeColor(CGColor(red:0.30,green:0.91,blue:0.66,alpha:1))
ctx.setLineWidth(48); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
guard let cg = ctx.makeImage() else { fatalError("cannot render icon") }
let bitmap = NSBitmapImageRep(cgImage: cg)
guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("cannot encode icon") }
let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
try png.write(to: output)
