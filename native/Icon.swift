import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

// Draw the installed icon without requiring a window server during packaging.
let size = 512
let ctx = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(red:0.08,green:0.13,blue:0.21,alpha:1))
ctx.addPath(CGPath(roundedRect:CGRect(x:20,y:20,width:472,height:472),cornerWidth:108,cornerHeight:108,transform:nil))
ctx.fillPath()
ctx.setFillColor(CGColor(red:0.19,green:0.79,blue:0.49,alpha:1))
ctx.fillEllipse(in:CGRect(x:92,y:92,width:328,height:328))
ctx.setLineWidth(29); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.setStrokeColor(CGColor(gray:1,alpha:1))
ctx.move(to:CGPoint(x:166,y:256)); ctx.addLine(to:CGPoint(x:229,y:197)); ctx.addLine(to:CGPoint(x:348,y:321)); ctx.strokePath()
let url = URL(fileURLWithPath:CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
CGImageDestinationAddImage(destination,ctx.makeImage()!,nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
