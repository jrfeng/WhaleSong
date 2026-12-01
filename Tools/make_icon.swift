#!/usr/bin/env swift
// 生成 1024x1024 的应用图标底图：系统圆角方块 + SF Symbol 音符
import AppKit
import Foundation

let size = 1024.0
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
    FileHandle.standardError.write(Data("failed to create bitmap\n".utf8))
    exit(1)
}
rep.size = NSSize(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
guard let context = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
NSGraphicsContext.current = context
context.imageInterpolation = .high

// 系统风格的圆角方块（squircle 近似：半径约为边长的 22.4%）
let bounds = NSRect(x: 0, y: 0, width: size, height: size)
let squircle = NSBezierPath(roundedRect: bounds, xRadius: size * 0.2237, yRadius: size * 0.2237)

// 背景渐变
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.40, green: 0.47, blue: 1.00, alpha: 1),
    NSColor(srgbRed: 0.59, green: 0.27, blue: 0.90, alpha: 1)
])
NSGraphicsContext.saveGraphicsState()
squircle.addClip()
gradient?.draw(in: bounds, angle: 90)

// 顶部高光，让方块更像系统的玻璃质感
NSColor(white: 1, alpha: 0.10).setFill()
NSRect(x: 0, y: size * 0.5, width: size, height: size * 0.5).fill()
NSGraphicsContext.restoreGraphicsState()

// SF Symbol：音符
let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.46, weight: .medium)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
if let symbol = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
    .withSymbolConfiguration(configuration) {
    let symbolSize = symbol.size
    let scale = min(size * 0.54 / symbolSize.height, size * 0.54 / symbolSize.width)
    let width = symbolSize.width * scale
    let height = symbolSize.height * scale
    let target = NSRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height)
    symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
} else {
    FileHandle.standardError.write(Data("SF Symbol music.note unavailable\n".utf8))
    exit(1)
}

NSGraphicsContext.restoreGraphicsState()

guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("icon written to \(CommandLine.arguments[1])")
