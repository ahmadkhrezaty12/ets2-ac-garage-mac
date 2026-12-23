// Draws the app icon (own artwork, no system symbols) and writes Garage.icns.
// Run: swift make_icon.swift
import AppKit

func draw(_ px: Int) -> Data {
	let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
		samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
	NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
	let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
	NSGradient(starting: NSColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1),
		ending: NSColor(red: 0.04, green: 0.45, blue: 0.62, alpha: 1))!.draw(in: bg, angle: 60)
	NSColor.white.setStroke()
	let c = NSPoint(x: 512, y: 512)
	// flat-bottomed rim
	let rim = NSBezierPath()
	rim.appendArc(withCenter: c, radius: 260, startAngle: -50, endAngle: 230)
	rim.close()
	rim.lineWidth = 62; rim.lineJoinStyle = .round; rim.stroke()
	let spokes = NSBezierPath()
	spokes.move(to: NSPoint(x: 262, y: 540)); spokes.line(to: NSPoint(x: 762, y: 540))
	spokes.move(to: c); spokes.line(to: NSPoint(x: 512, y: 318))
	spokes.lineWidth = 58; spokes.stroke()
	NSColor(red: 1, green: 0.72, blue: 0.2, alpha: 1).setFill()
	NSBezierPath(ovalIn: NSRect(x: 432, y: 452, width: 160, height: 160)).fill()
	NSGraphicsContext.restoreGraphicsState()
	return rep.representation(using: .png, properties: [:])!
}
let fm = FileManager.default, set = "Garage.iconset"
try? fm.createDirectory(atPath: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
	try! draw(s).write(to: URL(fileURLWithPath: "\(set)/icon_\(s)x\(s).png"))
	try! draw(s * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(s)x\(s)@2x.png"))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Garage.icns"]; try! p.run(); p.waitUntilExit()
try? fm.removeItem(atPath: set)
