import AXSwift
import AppKit
import OSLog

struct Accessibility {

    struct Element: Positionable, Equatable {
        let role: String

        let subrole: String?

        let title: String?

        let description: String?

        let valueDescription: String?

        /// True, if the element responds to user.
        let enabled: Bool

        /// A real control (button, link, cell...), as opposed to an element
        /// that only reports the AXPress action.
        let isControl: Bool

        /// Where the label's centre goes, in Cocoa screen coordinates; set by
        /// `placeLabels`.
        var labelCentre: CGPoint? = nil

        /// The screen that the element is located on.
        let screen: NSScreen

        /// The element's frame, in Cocoa/AppKit screen (*not* window) coordinates.
        let frame: CGRect

        /// The element's frame, in Cocoa/AppKit screen coordinates.
        var screenRect: CGRect {
            frame
        }

        /// The element's frame, in Cocoa/AppKit window coordinates.
        var windowRect: CGRect {
            CGRect(x: frame.origin.x - screen.visibleFrame.origin.x,
                   y: frame.origin.y - screen.visibleFrame.origin.y,
                   width: frame.width,
                   height: frame.height)
        }

        /// The element's width.
        var width: CGFloat {
            frame.width
        }

        /// The element's height.
        var height: CGFloat {
            frame.height
        }

    }

    static func checkIfProcessIsTrusted(withPrompt showPrompt: Bool = false) -> Bool {
        UIElement.isProcessTrusted(withPrompt: showPrompt)
    }

    @discardableResult
    static func enableEnhancedUserInterfaceIfNecessary(for runningApp: NSRunningApplication) -> Bool {

        guard let app = Application(runningApp) else {
            return false
        }

        let enhancedUserInterfaceAlreadyEnabled = (try? app.attribute(.enhancedUserInterface) ?? false) ?? false

        if !enhancedUserInterfaceAlreadyEnabled {

            OSLog.main.log("Enabling AXEnhancedUserInterface for \(String(describing: runningApp.localizedName ?? "<unknown>"), privacy: .private(mask: .hash))")

            try? app.setAttribute(.enhancedUserInterface, value: true)
        }

        return enhancedUserInterfaceAlreadyEnabled
    }

    static func disableEnhancedUserInterface(for runningApp: NSRunningApplication) {
        guard let app = Application(runningApp) else {
            return
        }

        OSLog.main.log("Disabling AXEnhancedUserInterface for \(String(describing: runningApp.localizedName ?? "<unknown>"), privacy: .private(mask: .hash))")

        try? app.setAttribute(.enhancedUserInterface, value: false)
    }

    // Some apps are not accessible unless an assistive client (such as
    // VoiceOver) is enabled. (VoiceOver sets the `AXEnhancedUserInterface`
    // attribute on the main application window.)
    //
    // In order to ensure that Scoot can see what a screenreader sees,
    // Scoot adds this attribute to all running apps.
    //
    // Note that in earlier releases, Scoot added the `AXEnhancedUserInterface`
    // attribute (when necessary) immediately before traversing the element
    // tree; however, this solution was not ideal because apps may take some
    // time to enable their accessibility APIs, resulting in Scoot seeing an
    // incomplete picture of all available elements.
    //
    // For additional notes and discussion, see: https://github.com/mjrusso/scoot/issues/11
    static func enableEnhancedUserInterfaceForAllApps() {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
        }.forEach { app in
            Accessibility.enableEnhancedUserInterfaceIfNecessary(for: app)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }

            Accessibility.enableEnhancedUserInterfaceIfNecessary(for: app)
        }
    }

    static func disableEnhancedUserInterfaceForAllApps() {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
        }.forEach { app in
            Accessibility.disableEnhancedUserInterface(for: app)
        }
    }

    /// Controls that are labelled whatever their actions. Text fields are left
    /// out: a wide message box would crowd out the buttons around it.
    static let controlRoles: Set<String> = [
        "AXCell", "AXButton", "AXRadioButton", "AXLink", "AXCheckBox", "AXSlider",
        "AXPopUpButton", "AXMenuButton", "AXIncrementor", "AXHandle",
        "AXDisclosureTriangle", "AXMenuItem", "AXMenuBarItem", "AXTab", "AXComboBox",
    ]

    /// Text inputs: never labelled, and a pressable wrapper around one (Slack's
    /// message box) is not labelled either.
    static let inputRoles: Set<String> = ["AXTextField", "AXTextArea"]

    /// Elements that report AXPress but are never a useful target themselves.
    static let ignoredRoles: Set<String> = [
        "AXSplitter", "AXToolbar", "AXWebArea", "AXScrollArea", "AXScrollBar", "AXWindow", "AXApplication",
    ]

    /// The focused window, then the app's floating windows (a call's mini
    /// window, a palette), frontmost first. Floating means a window-server
    /// layer above normal windows or a floating subrole. Without a focused
    /// window, as with a non-activating panel, only the floating ones: the
    /// app's ordinary windows may sit behind other apps.
    static func targetWindows(of app: Application, pid: pid_t) -> (focused: (window: UIElement, frame: CGRect)?, floating: [(window: UIElement, frame: CGRect)]) {
        let focused: UIElement? = try? app.attribute(.focusedWindow)

        // On-screen windows, frontmost first; bounds use the same top-left
        // coordinates as accessibility frames.
        let serverWindows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
            .compactMap { info -> (frame: CGRect, layer: Int)? in
                guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
                return (frame, info[kCGWindowLayer as String] as? Int ?? 0)
            }

        let floating: [(window: UIElement, frame: CGRect, order: Int)] = ((try? app.windows()) ?? []).compactMap { window in
            guard window != focused,
                  let frame: CGRect = try? window.attribute(.frame),
                  let order = serverWindows.firstIndex(where: { $0.frame.isRoughly(frame) }) else { return nil }
            let subrole: String? = try? window.attribute(.subrole)
            let isFloating = serverWindows[order].layer > 0 || ["AXFloatingWindow", "AXSystemFloatingWindow"].contains(subrole ?? "")
            return isFloating ? (window, frame, order) : nil
        }

        let focusedEntry = focused.flatMap { window -> (window: UIElement, frame: CGRect)? in
            guard let frame: CGRect = try? window.attribute(.frame) else { return nil }
            return (window, frame)
        }
        return (focusedEntry, floating.sorted { $0.order < $1.order }.map { ($0.window, $0.frame) })
    }

    static func getAccessibleElementsForFocusedWindow(of runningApp: NSRunningApplication) -> [Element] {
        var elements = [Element]()

        guard let app = Application(runningApp) else {
            return elements
        }

        let windows = targetWindows(of: app, pid: runningApp.processIdentifier)
        let floatingFrames = windows.floating.map { $0.frame }

        // Each window with the floating windows in front of it: all of them
        // for the focused window, the ones listed earlier for a floating one.
        let scans = (windows.focused.map { [($0, floatingFrames)] } ?? []) +
            windows.floating.enumerated().map { ($1, Array(floatingFrames.prefix($0))) }

        for (entry, inFront) in scans {
            var found = [Element]()
            traverse(entry.window, clip: entry.frame, into: &found)
            // Drop what a window in front covers.
            elements += found.filter { element in
                let centre = CGPoint(x: element.frame.midX, y: element.frame.midY).convertToCG()
                return !inFront.contains { $0.contains(centre) }
            }
        }

        OSLog.main.debug("Found \(elements.count) accessibility elements.")

        return elements
    }

    /// Adds the targets under `node`; returns true if it found any target or
    /// text input. `clip` is the window, narrowed by enclosing scroll areas,
    /// so content scrolled out of view is skipped.
    @discardableResult
    private static func traverse(_ node: UIElement, clip: CGRect, into elements: inout [Element]) -> Bool {
        guard let children: [UIElement] = try? node.arrayAttribute(.children) else {
            return false
        }

        var foundAny = false

        for child in children {

            // Bail, if the parent and child are (somehow?) the same node.
            //
            // See: https://github.com/mjrusso/scoot/issues/13
            guard child != node else {
                continue
            }

            guard let frame: CGRect = try? child.attribute(.frame) else {
                continue
            }

            // Skip what lies outside the window or scrolled out of view. Only
            // the element itself, when barely visible: a container may report
            // a tiny frame around full-size children (Slack's message list is
            // 1x1).
            guard clip.intersects(frame) else {
                continue
            }
            let visible = clip.intersection(frame)

            // The raw role: AXSwift's Role enum has no AXHeading, which
            // Catalyst apps (WhatsApp) make pressable.
            let role: String? = try? child.attribute(.role)

            let childClip = role == "AXScrollArea" ? visible : clip
            let foundInside = traverse(child, clip: childClip, into: &elements)

            // 8px: a sliver of a row scrolled under a header would put its
            // label, and its click, on the header.
            guard let role = role, visible.width >= 8, visible.height >= 8 else {
                foundAny = foundAny || foundInside
                continue
            }

            if inputRoles.contains(role) {
                foundAny = true
                continue
            }

            let isControl = controlRoles.contains(role)
            // The visible part: a row half scrolled out of view is clicked in
            // the half that shows.
            let convertedFrame = visible.convertToCocoa()

            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(convertedFrame) }),
                  isControl || isPressable(child, role: role, frame: frame, hasTargetInside: foundInside) else {
                foundAny = foundAny || foundInside
                continue
            }

            elements.append(Element(
                role: role,
                subrole: try? child.attribute(.subrole),
                title: try? child.attribute(.title),
                description: try? child.attribute(.description),
                valueDescription: try? child.attribute(.valueDescription),
                enabled: (try? child.attribute(.enabled)) ?? false,
                isControl: isControl,
                screen: screen,
                frame: convertedFrame
            ))
            foundAny = true
        }

        return foundAny
    }

    /// Anything else the app says can be pressed (web apps' clickable rows and
    /// divs, Catalyst list items), when nothing labelled sits inside it, so a
    /// clickable sidebar or message row never takes the place of its buttons.
    /// Strips and empty boxes (resize handles, spacers) are skipped.
    private static func isPressable(_ element: UIElement, role: String, frame: CGRect, hasTargetInside: Bool) -> Bool {
        guard !hasTargetInside, !ignoredRoles.contains(role), frame.width >= 10, frame.height >= 10 else {
            return false
        }
        let subrole: String? = try? element.attribute(.subrole)
        guard subrole != "AXEmptyGroup" else {
            return false
        }
        let actions = (try? element.actionsAsStrings()) ?? []
        return actions.contains("AXPress")
    }

    /// Picks the elements to label and where each label goes.
    ///
    /// One target, one label: an element is dropped when its centre, where
    /// its click lands, lies inside a smaller element of its kind (a card
    /// wrapping its link), or, when it is only pressable, inside a control
    /// of about its size or smaller (a tab wrapping a clickable group). A
    /// pressable inside a much larger control keeps its label: WhatsApp's
    /// chat rows report frames reaching under its sidebar tabs.
    ///
    /// Then labels are placed controls first, larger before smaller: on a
    /// large element's left edge or else its middle, avoiding targets inside
    /// it when it can; on a small one's centre or else just below or above
    /// it, so neighbouring icons alternate. A spot is taken when an earlier
    /// label covers more than a quarter of it; with every spot taken, the
    /// element gets no label.
    ///
    /// Returns them in reading order, so the shortest labels go to the top.
    static func placeLabels(_ elements: [Element], labelSize: CGSize) -> [Element] {
        let targets = elements.enumerated().filter { index, element in
            let centre = CGPoint(x: element.frame.midX, y: element.frame.midY)
            return !elements.enumerated().contains { otherIndex, other in
                guard otherIndex != index, other.frame.contains(centre) else { return false }
                let area = element.frame.width * element.frame.height
                let otherArea = other.frame.width * other.frame.height
                if element.isControl != other.isControl { return other.isControl && otherArea <= area * 1.2 }
                return otherArea < area || (otherArea == area && otherIndex < index)
            }
        }.map { $0.element }

        let ordered = targets.sorted { a, b in
            if a.isControl != b.isControl { return a.isControl }
            return a.frame.width * a.frame.height > b.frame.width * b.frame.height
        }

        let pillArea = labelSize.width * labelSize.height
        var kept = [Element]()
        var pills = [CGRect]()

        for var element in ordered {
            let frame = element.frame
            let leftEdge = CGPoint(x: frame.minX - 2 + labelSize.width / 2, y: frame.midY)
            let middle = CGPoint(x: frame.midX, y: frame.midY)
            let step = labelSize.height * 0.8
            func pill(at centre: CGPoint) -> CGRect {
                CGRect(x: centre.x - labelSize.width / 2, y: centre.y - labelSize.height / 2,
                       width: labelSize.width, height: labelSize.height)
            }

            var spots: [CGRect]
            if frame.width >= labelSize.width * 2 {
                // A row's label should not sit on a button inside it (or, in
                // WhatsApp, on the sidebar tabs its frame reaches under).
                let inside = targets.filter { $0.frame != frame && frame.contains($0.frame) }.map { $0.frame }
                let all = [leftEdge, middle].map(pill(at:))
                let clear = all.filter { spot in !inside.contains { $0.intersects(spot) } }
                spots = clear.isEmpty ? all : clear
            } else {
                spots = [middle, CGPoint(x: middle.x, y: middle.y - step), CGPoint(x: middle.x, y: middle.y + step)].map(pill(at:))
            }

            let free = spots.first { pill in
                !pills.contains { placed in
                    let overlap = placed.intersection(pill)
                    return !overlap.isNull && overlap.width * overlap.height > pillArea * 0.25
                }
            }
            guard let pill = free else {
                continue
            }
            element.labelCentre = CGPoint(x: pill.midX, y: pill.midY)
            kept.append(element)
            pills.append(pill)
        }

        // Reading order: top to bottom (Cocoa y grows upwards), then left to right.
        return kept.sorted { a, b in
            let rowA = (a.frame.maxY / 8).rounded(), rowB = (b.frame.maxY / 8).rounded()
            return rowA != rowB ? rowA > rowB : a.frame.minX < b.frame.minX
        }
    }

}

private extension CGRect {
    /// Window-server bounds and accessibility frames can differ by rounding.
    func isRoughly(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 2 && abs(minY - other.minY) < 2 &&
            abs(width - other.width) < 2 && abs(height - other.height) < 2
    }
}
