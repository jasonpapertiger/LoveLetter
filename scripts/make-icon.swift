#!/usr/bin/env swift
// RETIRED: the app icon is now Jason's own artwork ("Golden Envelope Leather Icon.png"), not this drawing.
// This script would overwrite it, so it refuses to run unless given --force.
// (It drew "Aa" in Source Serif 4 on warm tan and wrote every macOS size into the AppIcon set.)
// Run from the repo root: swift scripts/make-icon.swift --force [preview.png]
import AppKit
import CoreText

guard CommandLine.arguments.contains("--force") else {
    print("make-icon: retired (the app icon is Jason's artwork now). Pass --force to overwrite it anyway.")
    exit(1)
}
CommandLine.arguments.removeAll { $0 == "--force" }

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconSet = root.appendingPathComponent("LoveLetter/Resources/Assets.xcassets/AppIcon.appiconset")
let fontURL = root.appendingPathComponent("LoveLetter/Resources/Fonts/SourceSerif4-Variable.ttf")

// Look: tune here.
let tanTop = NSColor(srgbRed: 0xDD / 255, green: 0xC9 / 255, blue: 0xA8 / 255, alpha: 1)
let tanBottom = NSColor(srgbRed: 0xD2 / 255, green: 0xBC / 255, blue: 0x97 / 255, alpha: 1)   // around #D8C3A0
let ink = NSColor(srgbRed: 0x3A / 255, green: 0x2E / 255, blue: 0x22 / 255, alpha: 1)
let fontWeight: CGFloat = 400      // Source Serif 4's wght axis (200-900): the heading weight
let opticalSize: CGFloat = 60      // opsz axis (8-60): the display cut, for letters this large
let letterSize: CGFloat = 430      // on the 1024 canvas
let opticalDrop: CGFloat = 8       // the pair sits a hair below centre

func drawIcon(_ side: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(side) / 1024
    NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)

    // Apple's grid: an 824x824 body centred on the 1024 canvas, ~185 corner radius.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    NSGradient(starting: tanTop, ending: tanBottom)!.draw(in: shape, angle: -90)

    let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as! [CTFontDescriptor]
    let wght: UInt32 = 0x77676874 // 'wght'
    let opsz: UInt32 = 0x6F70737A // 'opsz'
    let varied = CTFontDescriptorCreateCopyWithAttributes(descriptors[0], [
        kCTFontVariationAttribute: [wght: fontWeight, opsz: opticalSize],
    ] as CFDictionary)
    let font = CTFontCreateWithFontDescriptor(varied, letterSize, nil) as NSFont
    let text = NSAttributedString(string: "Aa", attributes: [.font: font, .foregroundColor: ink])
    let line = CTLineCreateWithAttributedString(text)
    let bounds = CTLineGetImageBounds(line, nil)
    // Centre the letters' ink (not their line box) on the icon, drawn from the baseline.
    let context = NSGraphicsContext.current!.cgContext
    context.textPosition = CGPoint(x: 512 - bounds.midX, y: 512 - bounds.midY - opticalDrop)
    CTLineDraw(line, context)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let slots: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
for (size, scale) in slots {
    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    try drawIcon(size * scale).representation(using: .png, properties: [:])!.write(to: iconSet.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconSet.appendingPathComponent("Contents.json"))

if CommandLine.arguments.count > 1 {
    try drawIcon(512).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
print("make-icon: wrote \(slots.count) sizes to \(iconSet.path)")
