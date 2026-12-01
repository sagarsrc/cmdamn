import AppKit

@MainActor
enum CmdamnBrand {
    /// Load our artwork directly: accessory apps may return a generic application icon.
    static var image: NSImage {
        if let url = Bundle.main.url(forResource: "Cmdamn", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) { return icon }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packaging/Cmdamn.png")
        return NSImage(contentsOf: source)
            ?? NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "Cmdamn")!
    }
    /// The stacked-window identity simplified for the menu bar's 18pt height.
    /// Template alpha lets macOS supply contrast for light/dark menu bars.
    static var menuBarImage: NSImage {
        let mark = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            for rect in [CGRect(x: 5, y: 1, width: 13, height: 12),
                         CGRect(x: 1, y: 5, width: 13, height: 12)] {
                let path = CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
                context.setBlendMode(.clear)
                context.addPath(path)
                context.fillPath()
                context.setBlendMode(.normal)
                context.setStrokeColor(NSColor.black.cgColor)
                context.setLineWidth(1.3)
                context.addPath(path)
                context.strokePath()
            }
            let symbol = "⌘" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
            let size = symbol.size(withAttributes: attributes)
            symbol.draw(at: NSPoint(x: 7.5 - size.width / 2, y: 11 - size.height / 2), withAttributes: attributes)
            return true
        }
        mark.isTemplate = true
        mark.accessibilityDescription = "Cmdamn"
        return mark
    }
}
