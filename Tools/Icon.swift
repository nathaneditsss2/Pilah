import AppKit
let directory = URL(fileURLWithPath:".build/Pilah.iconset")
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let edge = base*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:edge,pixelsHigh:edge,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)!
        let transform = NSAffineTransform()
        transform.scale(by:CGFloat(edge)/1024)
        transform.concat()
        let brand = NSColor(srgbRed:0.29,green:0.26,blue:0.86,alpha:1)
        let outline = NSBezierPath(roundedRect:NSRect(x:90,y:90,width:844,height:844),xRadius:190,yRadius:190)
        NSGradient(starting:NSColor(srgbRed:0.47,green:0.49,blue:1,alpha:1),ending:brand)!.draw(in:outline,angle:-76)
        for (x,y,a,alpha) in [(432,560,13,0.62),(588,476,-8,1.0)] {
            NSGraphicsContext.saveGraphicsState()
            let m = NSAffineTransform()
            m.translateX(by:CGFloat(x),yBy:CGFloat(y))
            m.rotate(byDegrees:CGFloat(a))
            m.concat()
            NSColor.white.withAlphaComponent(CGFloat(alpha)).setFill()
            NSBezierPath(roundedRect:NSRect(x:-170,y:-211,width:340,height:422),xRadius:52,yRadius:52).fill()
            if alpha == 1 {
                let mark = NSBezierPath()
                mark.move(to:NSPoint(x:-84,y:4))
                mark.line(to:NSPoint(x:-22,y:-52))
                mark.line(to:NSPoint(x:88,y:64))
                mark.lineWidth = 39
                mark.lineCapStyle = .round
                mark.lineJoinStyle = .round
                brand.setStroke()
                mark.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(base)x\(base)"+(scale==2 ? "@2x" : "")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(filename))
    }
}
