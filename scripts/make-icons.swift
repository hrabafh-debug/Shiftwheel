#!/usr/bin/env swift
// Generates the original Shiftwheel app icon and menu bar template icon (CoreGraphics only, no assets from elsewhere).
// Usage: swift scripts/make-icons.swift Shiftwheel/Assets.xcassets
import AppKit
import CoreGraphics
import Foundation

let petalCount = 8
let accent = CGColor(srgbRed: 0xF5 / 255, green: 0x89 / 255, blue: 0x3A / 255, alpha: 1)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Annular sector (petal) `index` of `count`, index 0 centred at 12 o'clock, clockwise, with parallel gaps and rounded corners.
func petalPath(index: Int, count: Int, center: CGPoint, inner: CGFloat, outer: CGFloat, gap: CGFloat, corner: CGFloat) -> CGPath {
    let step = 2 * Double.pi / Double(count)
    let mid = -Double.pi / 2 + Double(index) * step // y-up context: clockwise = decreasing angle, handled below
    let coreInner = inner + corner, coreOuter = outer - corner
    let half = gap / 2 + corner
    func inset(_ r: CGFloat) -> Double { asin(min(1, Double(half / r))) }
    let halfSpan = step / 2
    let path = CGMutablePath()
    // Work in screen-style angles (clockwise from 12 o'clock) and convert to CG's y-up coordinates.
    func point(_ r: CGFloat, _ a: Double) -> CGPoint {
        CGPoint(x: center.x + r * CGFloat(sin(a)), y: center.y + r * CGFloat(cos(a)))
    }
    let centreAngle = Double(index) * step
    _ = mid
    let oStart = centreAngle - halfSpan + inset(coreOuter), oEnd = centreAngle + halfSpan - inset(coreOuter)
    let iStart = centreAngle - halfSpan + inset(coreInner), iEnd = centreAngle + halfSpan - inset(coreInner)
    let steps = 24
    path.move(to: point(coreOuter, oStart))
    for i in 1...steps { path.addLine(to: point(coreOuter, oStart + (oEnd - oStart) * Double(i) / Double(steps))) }
    path.addLine(to: point(coreInner, iEnd))
    for i in 1...steps { path.addLine(to: point(coreInner, iEnd - (iEnd - iStart) * Double(i) / Double(steps))) }
    path.closeSubpath()
    return path
}

func fillRounded(_ ctx: CGContext, _ path: CGPath, corner: CGFloat) {
    ctx.addPath(path); ctx.fillPath()
    ctx.addPath(path)
    ctx.setLineWidth(corner * 2); ctx.setLineJoin(.round)
    ctx.strokePath()
}

func makeContext(_ px: Int) -> CGContext? {
    CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
}

func png(_ ctx: CGContext, to url: URL) throws {
    guard let image = ctx.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url)
}

/// App icon at `px` pixels: macOS squircle body (824/1024 of the canvas), dark gradient, petal ring, orange petal.
func appIcon(px: Int) -> CGContext? {
    guard let ctx = makeContext(px) else { return nil }
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Soft drop shadow under the body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.45))
    ctx.setFillColor(rgb(0x1A1A1D))
    ctx.addPath(squircle); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0x34343A), rgb(0x141416)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    let center = CGPoint(x: 512, y: 512)
    let corner: CGFloat = 20
    for i in 0..<petalCount {
        let path = petalPath(index: i, count: petalCount, center: center, inner: 150, outer: 372, gap: 22, corner: corner)
        ctx.saveGState()
        if i == 1 { // the highlighted petal, upper right
            ctx.setShadow(offset: .zero, blur: 40, color: rgb(0xF5893A, 0.55))
            ctx.setFillColor(accent); ctx.setStrokeColor(accent)
            fillRounded(ctx, path, corner: corner)
        } else {
            ctx.setFillColor(rgb(0x3E3E45)); ctx.setStrokeColor(rgb(0x3E3E45))
            fillRounded(ctx, path, corner: corner)
        }
        ctx.restoreGState()
    }
    // Centre pill
    ctx.setFillColor(rgb(0x0E0E10))
    ctx.fillEllipse(in: CGRect(x: 512 - 92, y: 512 - 92, width: 184, height: 184))
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.10)); ctx.setLineWidth(4)
    ctx.strokeEllipse(in: CGRect(x: 512 - 92, y: 512 - 92, width: 184, height: 184))
    ctx.setFillColor(accent)
    ctx.fillEllipse(in: CGRect(x: 512 - 34, y: 512 - 34, width: 68, height: 68))
    // Inner edge highlight of the body
    ctx.restoreGState()
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.10)); ctx.setLineWidth(3)
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
    ctx.strokePath()
    return ctx
}

/// Menu bar template: black petals on transparent, one petal drawn solid and the rest at lower weight is not possible
/// for a template, so the ring of 8 petals with a hollow centre is used.
func menuBarIcon(px: Int) -> CGContext? {
    guard let ctx = makeContext(px) else { return nil }
    let s = CGFloat(px) / 36
    ctx.scaleBy(x: s, y: s)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
    let center = CGPoint(x: 18, y: 18)
    for i in 0..<petalCount {
        let path = petalPath(index: i, count: petalCount, center: center, inner: 7, outer: 16.5, gap: 2.0, corner: 0.7)
        fillRounded(ctx, path, corner: 0.7)
    }
    return ctx
}

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write(Data("usage: make-icons.swift <Assets.xcassets>\n".utf8)); exit(2)
}
let catalog = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
let iconDir = catalog.appendingPathComponent("AppIcon.appiconset")
let menuDir = catalog.appendingPathComponent("MenuBarIcon.imageset")
try fm.createDirectory(at: iconDir, withIntermediateDirectories: true)
try fm.createDirectory(at: menuDir, withIntermediateDirectories: true)

var images: [String] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = "icon_\(base)x\(base)@\(scale)x.png"
        guard let ctx = appIcon(px: px) else { exit(1) }
        try png(ctx, to: iconDir.appendingPathComponent(name))
        images.append("    {\"idiom\":\"mac\",\"size\":\"\(base)x\(base)\",\"scale\":\"\(scale)x\",\"filename\":\"\(name)\"}")
    }
}
try "{\n  \"images\":[\n\(images.joined(separator: ",\n"))\n  ],\n  \"info\":{\"version\":1,\"author\":\"xcode\"}\n}\n"
    .write(to: iconDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

for scale in [1, 2] {
    guard let ctx = menuBarIcon(px: 18 * scale) else { exit(1) }
    try png(ctx, to: menuDir.appendingPathComponent("menubar@\(scale)x.png"))
}
try """
{
  "images":[
    {"idiom":"universal","scale":"1x","filename":"menubar@1x.png"},
    {"idiom":"universal","scale":"2x","filename":"menubar@2x.png"}
  ],
  "info":{"version":1,"author":"xcode"},
  "properties":{"template-rendering-intent":"template"}
}

""".write(to: menuDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
try """
{ "info":{"version":1,"author":"xcode"} }

""".write(to: catalog.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Icons written to \(catalog.path)")
