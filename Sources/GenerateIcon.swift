import AppKit

final class CatIcon: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        let silhouette = NSBezierPath(roundedRect: bounds, xRadius: 2.5, yRadius: 2.5)
        let head = NSBezierPath()
        head.move(to: NSPoint(x: 5.5, y: 7.25))
        head.line(to: NSPoint(x: 5.75, y: 13.25))
        head.line(to: NSPoint(x: 9, y: 11.25))
        head.curve(to: NSPoint(x: 13, y: 11.25),
                   controlPoint1: NSPoint(x: 10, y: 11.6),
                   controlPoint2: NSPoint(x: 12, y: 11.6))
        head.line(to: NSPoint(x: 16.25, y: 13.25))
        head.line(to: NSPoint(x: 16.5, y: 7.25))
        head.curve(to: NSPoint(x: 5.5, y: 7.25),
                   controlPoint1: NSPoint(x: 16.5, y: 1.3),
                   controlPoint2: NSPoint(x: 5.5, y: 1.3))
        head.close()
        silhouette.append(head)
        silhouette.appendOval(in: NSRect(x: 7.9, y: 7.2, width: 1.6, height: 1.6))
        silhouette.appendOval(in: NSRect(x: 12.5, y: 7.2, width: 1.6, height: 1.6))
        silhouette.windingRule = .evenOdd
        silhouette.fill()
    }
}

let icon = CatIcon(frame: NSRect(x: 0, y: 0, width: 22, height: 16))
try icon.dataWithPDF(inside: icon.bounds).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
