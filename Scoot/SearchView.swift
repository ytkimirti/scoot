import Cocoa

/// Search mode's overlay: a box around every match on this screen (the one
/// Return clicks stands out), and a Vim-style search bar at the bottom of the
/// screen the search started on.
class SearchView: NSView {

    weak var viewController: JumpViewController!

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard let input = viewController?.keyboardInputWindow,
              let window = window,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        let base = UserSettings.shared.primaryColor
        let current = input.currentSearchMatch

        func local(_ screenRect: CGRect) -> CGRect {
            convert(window.convertFromScreen(screenRect), from: nil)
        }

        for match in input.searchMatches where window.frame.intersects(match) {
            let isCurrent = match == current
            let rect = local(match).insetBy(dx: -3, dy: -2)
            let path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.saveGState()
            if isCurrent {
                ctx.setShadow(offset: .zero, blur: 6, color: base.withAlphaComponent(0.9).cgColor)
            }
            ctx.addPath(path)
            ctx.setFillColor(base.withAlphaComponent(isCurrent ? 0.4 : 0.18).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(path)
            ctx.setStrokeColor(base.withAlphaComponent(isCurrent ? 1 : 0.7).cgColor)
            ctx.setLineWidth(isCurrent ? 2.5 : 1)
            ctx.strokePath()
        }

        if let barScreen = input.searchBarScreenFrame,
           barScreen.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) {
            drawBar(for: input)
        }
    }

    private func drawBar(for input: KeyboardInputWindow) {
        let font = NSFont.monospacedSystemFont(ofSize: 17, weight: .medium)
        let small = NSFont.systemFont(ofSize: 13, weight: .regular)

        let query = NSAttributedString(string: "/" + input.searchQuery + "▏", attributes: [
            .font: font,
            .foregroundColor: NSColor.white,
        ])

        let status: String
        if let problem = input.searchProblem, input.searchMatches.isEmpty {
            status = problem
        } else if input.searchMatches.isEmpty && input.isReadingScreen {
            switch input.searchPendingAction {
            case .click?: status = "reading screen, then clicking…"
            case .moveOnly?: status = "reading screen, then moving…"
            case nil: status = "reading screen…"
            }
        } else if input.searchQuery.isEmpty {
            status = "type text you see"
        } else if input.searchMatches.isEmpty {
            status = "no match"
        } else {
            status = "\(input.searchIndex + 1)/\(input.searchMatches.count)\(input.isReadingScreen ? "+" : "")   ⇥ next   ⏎ click   ⇧⏎ move"
        }
        let hint = NSAttributedString(string: status, attributes: [
            .font: small,
            .foregroundColor: NSColor.white.withAlphaComponent(0.6),
        ])

        let padding = CGSize(width: 14, height: 9)
        let gap: CGFloat = 24
        let width = min(bounds.width - 40, max(420, query.size().width + gap + hint.size().width + padding.width * 2))
        let height = query.size().height + padding.height * 2
        var bar = CGRect(x: bounds.midX - width / 2, y: bounds.minY + 48, width: width, height: height).integral
        // Never cover the match Return clicks: move to the top instead.
        if let current = input.currentSearchMatch, let window = window,
           convert(window.convertFromScreen(current), from: nil).intersects(bar.insetBy(dx: -8, dy: -8)) {
            bar.origin.y = bounds.maxY - 48 - height
        }

        let path = NSBezierPath(roundedRect: bar, xRadius: 9, yRadius: 9)
        NSColor.black.withAlphaComponent(0.82).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.15).setStroke()
        path.lineWidth = 1
        path.stroke()

        query.draw(at: CGPoint(x: bar.minX + padding.width, y: bar.minY + padding.height))
        hint.draw(at: CGPoint(x: bar.maxX - padding.width - hint.size().width,
                              y: bar.midY - hint.size().height / 2))
    }

}
