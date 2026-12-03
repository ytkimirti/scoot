import Cocoa

/// Draws one small rounded label per clickable element, pinned to the
/// element's left edge, in the style of Homerow and Vimium. Nothing else is
/// drawn: the app underneath stays fully readable.
///
/// While a sequence is being typed, labels that cannot match any more are
/// hidden, and the already-typed prefix of the remaining labels is dimmed.
class ElementView: NSView {

    weak var viewController: JumpViewController!

    /// The size of a wide label with this many letters, used to keep labels
    /// from covering each other before their letters are known.
    static func estimatedLabelSize(letters: Int) -> CGSize {
        let fontSize = UserSettings.shared.elementViewFontSize
        let text = NSAttributedString(string: String("WMSDA".prefix(max(1, letters))), attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .kern: fontSize * 0.04,
        ]).size()
        return CGSize(width: ceil(text.width + max(3, fontSize * 0.35) * 2),
                      height: ceil(text.height + max(1, fontSize * 0.12) * 2))
    }

    func redraw() {
        setNeedsDisplay(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard let elements = viewController?.elements,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        let fontSize = UserSettings.shared.elementViewFontSize
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let typed = String(viewController.keyboardInputWindow?.currentSequence ?? []).uppercased()

        // White labels: Space was pressed, the next label moves without clicking.
        let base = viewController.keyboardInputWindow?.moveOnlyNextLabel == true ? NSColor.white : UserSettings.shared.primaryColor
        // The contrast setting sets how opaque labels are; never so faint they can't be read.
        let fillAlpha = min(1, max(0.3, viewController.elementLabelBackgroundAlphaComponent + 0.1))
        let fill = base.withAlphaComponent(fillAlpha)
        // Dark text on a light highlight colour, light text on a dark one.
        let rgb = base.usingColorSpace(.sRGB)
        let luminance = rgb.map { 0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent } ?? 1
        let ink: NSColor = luminance > 0.55 ? .black : .white
        let text = ink.withAlphaComponent(0.88)
        let dimmed = ink.withAlphaComponent(0.35)
        // A see-through label shows the app behind it: outline the text so it stays legible.
        let halo = NSShadow()
        halo.shadowColor = (ink == .black ? NSColor.white : NSColor.black).withAlphaComponent(fillAlpha < 0.7 ? 0.9 : 0)
        halo.shadowBlurRadius = 2
        halo.shadowOffset = .zero

        let padding = CGSize(width: max(3, fontSize * 0.35), height: max(1, fontSize * 0.12))
        let radius = max(3, fontSize * 0.3)

        for (element, sequence) in elements {
            let label = sequence.uppercased()
            if !typed.isEmpty && !label.hasPrefix(typed) {
                continue
            }

            let string = NSMutableAttributedString(string: label, attributes: [
                .font: font,
                .foregroundColor: text,
                .kern: fontSize * 0.04,
                .shadow: halo,
            ])
            if !typed.isEmpty {
                string.addAttribute(.foregroundColor, value: dimmed, range: NSRange(location: 0, length: typed.count))
            }

            let textSize = string.size()
            let size = CGSize(width: ceil(textSize.width + padding.width * 2),
                              height: ceil(textSize.height + padding.height * 2))

            // Where placeLabels put it (else the left edge); kept on screen.
            let rect = element.windowRect
            let visibleOrigin = element.screen.visibleFrame.origin
            let centre = element.labelCentre.map { CGPoint(x: $0.x - visibleOrigin.x, y: $0.y - visibleOrigin.y) }
                ?? CGPoint(x: rect.minX - 2 + size.width / 2, y: rect.midY)
            var origin = CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2)
            origin.x = min(max(origin.x, bounds.minX + 1), bounds.maxX - size.width - 1)
            origin.y = min(max(origin.y, bounds.minY + 1), bounds.maxY - size.height - 1)
            let pill = CGRect(origin: origin, size: size).integral

            let path = CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil)

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.restoreGState()

            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.25).cgColor)
            ctx.setLineWidth(0.5)
            ctx.strokePath()

            string.draw(at: CGPoint(x: pill.minX + (pill.width - textSize.width) / 2,
                                    y: pill.minY + (pill.height - textSize.height) / 2))
        }
    }

}
