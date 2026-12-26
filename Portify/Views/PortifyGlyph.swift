import AppKit

enum PortifyGlyph {
    /// A "P" whose bowl is a port. A template image, so macOS colours it to suit the menu bar.
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()

            let outline = NSBezierPath(ovalIn: NSRect(x: 4, y: 5.5, width: 10.5, height: 10.5))
            outline.move(to: NSPoint(x: 4, y: 10.75))
            outline.line(to: NSPoint(x: 4, y: 2))
            outline.lineWidth = 2
            outline.lineCapStyle = .round
            outline.stroke()

            NSBezierPath(ovalIn: NSRect(x: 7.25, y: 8.75, width: 4, height: 4)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Portify"
        return image
    }()
}
