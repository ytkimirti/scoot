import Cocoa
import Carbon
import OSLog
import SwiftUI

@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {

    @IBOutlet weak var menu: NSMenu!

    var statusItem: NSStatusItem?

    var isProcessTrustedForAccessibilityAccess = false

    @IBOutlet weak var hideMenuItem: NSMenuItem!

    @IBOutlet weak var useElementBasedNavigationMenuItem: NSMenuItem!

    @IBOutlet weak var useGridBasedNavigationMenuItem: NSMenuItem!

    @IBOutlet weak var useFreestyleNavigationMenuItem: NSMenuItem!

    lazy var inputWindow: KeyboardInputWindow = {
        NSApp.orderedWindows.compactMap({ $0 as? KeyboardInputWindow }).first!
    }()

    var jumpWindowControllers = [JumpWindowController]()

    var jumpWindows: [JumpWindow] {
        jumpWindowControllers.compactMap { $0.window as? JumpWindow }
    }

    var jumpViewControllers: [JumpViewController] {
        jumpWindowControllers.compactMap { $0.contentViewController as? JumpViewController }
    }

    /// The frontmost application at the moment when Scoot was most recently
    /// invoked. (If Scoot happens to be the frontmost app when it is invoked,
    /// the previous frontmost app is returned.)
    var currentApp: NSRunningApplication? {
        didSet {
            // Don't allow Scoot to be set as the current app; instead, retain
            // the previous value. (This behaviour provides a simple mechanism
            // for recomputing available elements when using element-based
            // navigation: simply re-invoke Scoot, even if it is frontmost.)
            guard currentApp != .current else {
                currentApp = oldValue
                return
            }
        }
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {

        OSLog.main.log("Scoot: applicationDidFinishLaunching")

        // `Scoot --click-text <text>...` asks the running Scoot (which holds the
        // Screen Recording and Accessibility grants) to click one of the texts
        // in the frontmost app (only `clickTextAllowed`), then quits. For
        // hotkeys that click a fixed button, like 1Password's "Use passkey".
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--click-text") {
            let texts = ProcessInfo.processInfo.arguments.dropFirst(index + 1).filter { !$0.hasPrefix("--") }
            guard !texts.isEmpty else {
                print("usage: Scoot --click-text <text> [<text>...]")
                exit(1)
            }
            // The request goes to the running Scoot; nobody hears it otherwise.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            guard running.contains(where: { $0 != .current }) else {
                print("Scoot isn't running")
                NSSound.beep()
                usleep(300000)
                exit(1)
            }
            DistributedNotificationCenter.default().postNotificationName(
                AppDelegate.clickTextNotification, object: texts.joined(separator: "\n"),
                userInfo: nil, deliverImmediately: true)
            exit(0)
        }

        // Diagnostics: `Scoot --dump-search <text>` reads the screen and prints
        // where search mode would find the text, then quits.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--dump-search"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            let query = ProcessInfo.processInfo.arguments[index + 1]
            let displays = ScreenText.Display.all
            Task {
                let start = Date()
                do {
                    var lines = [ScreenText.Line]()
                    for display in displays {
                        lines += try await ScreenText.read(display)
                    }
                    let matches = ScreenText.matches(of: query, in: lines, firstScreen: NSScreen.main?.frame,
                                                     within: NSScreen.screens.map(\.visibleFrame))
                    print("\(lines.count) lines read in \(Int(Date().timeIntervalSince(start) * 1000)) ms, \(matches.count) matches for \(query)")
                    for match in matches {
                        print("\(Int(match.minX)),\(Int(match.minY)) \(Int(match.width))x\(Int(match.height))")
                    }
                    if ProcessInfo.processInfo.arguments.contains("--lines") {
                        for line in lines {
                            print("| \(line.text)")
                        }
                    }
                } catch {
                    print("reading the screen failed: \(error)")
                }
                exit(0)
            }
            return
        }

        // Diagnostics: `Scoot --dump-labels <app name>` prints the elements that
        // would get a label in that app's windows, then quits.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--dump-labels"), index + 1 < arguments.count {
            let query = arguments[index + 1].lowercased()
            if let app = NSWorkspace.shared.runningApplications.first(where: { ($0.localizedName ?? "").lowercased().contains(query) }) {
                let start = Date()
                let found = Accessibility.getAccessibleElementsForFocusedWindow(of: app)
                let elements = arguments.contains("--raw") ? found : Accessibility.placeLabels(found, labelSize: ElementView.estimatedLabelSize(letters: inputWindow.labelLength(numCandidates: found.count)))
                print("\(elements.count) labels in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                for element in elements {
                    let name = element.description ?? element.title ?? ""
                    print("\(element.role) \(element.isControl ? "control" : "press") label=\(element.labelCentre.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-") \(Int(element.frame.minX)),\(Int(element.frame.minY)) \(Int(element.frame.width))x\(Int(element.frame.height)) \(name.prefix(40))")
                }
            } else {
                print("no running app matches \(query)")
            }
            exit(0)
        }

        #if DEBUG
        guard !isRunningTests && !isRunningSwiftUIPreviews else {
            return
        }
        #endif

        #if !DEBUG
        guard Accessibility.checkIfProcessIsTrusted(withPrompt: true) else {

            OSLog.main.log("Process is not trusted for AX.")

            func showAlert(completion: (Bool) -> Void) {
                let alert = NSAlert()
                alert.messageText = "Allow Scoot to Control Your Mac"
                alert.informativeText = "Grant access in your Mac’s privacy settings, then relaunch Scoot."
                alert.alertStyle = .critical
                alert.addButton(withTitle: "View Documentation")
                alert.addButton(withTitle: "Exit")
                completion(alert.runModal() == .alertFirstButtonReturn)
            }

            showAlert { viewDocumentation in
                if viewDocumentation {
                    self.installationHelpRequested(self)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    OSLog.main.log("Terminating because not trusted as an AX process.")
                    NSApp.terminate(self)
                }
            }
            return
        }
        isProcessTrustedForAccessibilityAccess = true
        #else
        if !Accessibility.checkIfProcessIsTrusted(withPrompt: false) {
            OSLog.main.warning("Process is **not** trusted for AX; some features will not work!")
        } else {
            isProcessTrustedForAccessibilityAccess = true
        }
        #endif

        Accessibility.enableEnhancedUserInterfaceForAllApps()

        // Load the text model now, so the first search is quick.
        if CGPreflightScreenCaptureAccess() {
            ScreenText.warmUp()
        }

        GlobalKeybindings.synchronizeMenuBarItemsWithGlobalKeyboardShortcuts()
        GlobalKeybindings.registerGlobalKeyboardShortcuts()

        self.configureMenuBarExtra()

        OSLog.main.logDetailsForAllConnectedScreens()

        for screen in NSScreen.screens {
            self.spawnJumpWindow(on: screen)
        }

        OSLog.main.logDetailsForAllJumpWindows()

        OSLog.main.log("Using \(UserSettings.shared.keybindingMode.rawValue, privacy: .public) keybindings.")

        self.inputWindow.initializeCoreDataStructuresForGridBasedMovement()

        self.initializeChangeScreenParametersObserver()

        DistributedNotificationCenter.default().addObserver(
            forName: AppDelegate.clickTextNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let texts = (note.object as? String)?.split(separator: "\n").map(String.init) else {
                return
            }
            Task { @MainActor in
                self?.clickText(texts)
            }
        }

        #if DEBUG
        self.bringToForeground(using: .element)
        #endif
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        #if DEBUG
        OSLog.main.log("Scoot: applicationWillTerminate")
        #endif

        // FIXME: Only remove `AXEnhancedUserInterface` attributes that Scoot
        // itself was responsible for adding.
        Accessibility.disableEnhancedUserInterfaceForAllApps()
    }

    func applicationWillBecomeActive(_ notification: Notification) {
        #if DEBUG
        OSLog.main.debug("AppDelegate: applicationWillBecomeActive")
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        #if DEBUG
        OSLog.main.debug("AppDelegate: applicationDidBecomeActive")
        #endif
    }

    func applicationWillResignActive(_ notification: Notification) {
        #if DEBUG
        OSLog.main.debug("AppDelegate: applicationWillResignActive")
        #endif
    }

    // MARK: Handling Screen Changes

    func spawnJumpWindow(on screen: NSScreen) {
        let controller = JumpWindowController.spawn(on: screen)
        jumpWindowControllers.append(controller)
    }

    func closeJumpWindow(managedBy controller: JumpWindowController) {
        controller.close()
        jumpWindowControllers.removeAll(where: {
            $0 == controller
        })
    }

    func rebuildJumpWindows() {
        OSLog.main.log("Closing existing jump windows.")

        for windowController in jumpWindowControllers {
            closeJumpWindow(managedBy: windowController)
        }

        OSLog.main.log("Spawning new jump windows.")

        for screen in NSScreen.screens {
            spawnJumpWindow(on: screen)
        }

        OSLog.main.log("Finished spawning; logging updated state.")
        OSLog.main.logDetailsForAllJumpWindows()

        inputWindow.initializeCoreDataStructuresForGridBasedMovement()
    }

    func initializeChangeScreenParametersObserver() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: NSApplication.shared,
            queue: OperationQueue.main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                OSLog.main.log("Received event: didChangeScreenParametersNotification.")

                guard let self = self else {
                    return
                }

                OSLog.main.logDetailsForAllConnectedScreens()

                // For simplicity (and instead of diffing the current window state),
                // always rebuild all jump windows.
                self.rebuildJumpWindows()

                OSLog.main.log("Finished responding to screen change.")
            }
        }
    }

    // MARK: Convenience

    func jumpWindowController(for screen: NSScreen) -> JumpWindowController? {
        self.jumpWindowControllers.first(where: {
            $0.assignedScreen == screen
        })
    }

    // MARK: Settings UI

    lazy var settingsView: SettingsView = {
        SettingsView()
    }()

    lazy var settingsWindowController: NSWindowController = {
        let hostingController = NSHostingController(rootView: self.settingsView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "Scoot Settings"

        return NSWindowController(window: window)
    }()

    // MARK: About UI

    lazy var aboutView: AboutView = {
        AboutView()
    }()

    lazy var aboutWindowController: NSWindowController = {
        let hostingController = NSHostingController(rootView: self.aboutView)

        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.closable, .titled]
        window.titlebarAppearsTransparent = true
        window.title = ""

        window.center()

        return NSWindowController(window: window)
    }()

    // MARK: Menu Bar

    func configureMenuBarExtra() {
        let item = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength
        )
        item.button?.image = menuBarStatusItemOutlinedImage
        item.menu = menu
        self.statusItem = item
    }

    lazy var menuBarStatusItemFilledImage: NSImage? = {
        let image = NSImage(named: "MenuIcon-Filled")
        image?.size = NSSize(width: 18.0, height: 18.0)
        image?.isTemplate = true
        return image
    }()

    lazy var menuBarStatusItemOutlinedImage: NSImage? = {
        let image = NSImage(named: "MenuIcon-Outlined")
        image?.size = NSSize(width: 18.0, height: 18.0)
        image?.isTemplate = true
        return image
    }()

    func updateMenuBarStatusItemForInactiveState() {
        self.statusItem?.button?.image = isProcessTrustedForAccessibilityAccess ?
            menuBarStatusItemOutlinedImage :
            menuBarStatusItemOutlinedImage?.withTintColor(.systemRed)
    }

    func updateMenuBarStatusItemForActiveState() {
        self.statusItem?.button?.image = isProcessTrustedForAccessibilityAccess ?
            menuBarStatusItemFilledImage :
            menuBarStatusItemFilledImage?.withTintColor(.systemRed)
    }

    // MARK: Activation

    func bringToForeground() {
        self.currentApp = NSWorkspace.shared.frontmostApplication

        OSLog.main.log("Scoot invoked with frontmost app: \(String(describing: self.currentApp?.localizedName ?? "<unknown>"), privacy: .private(mask: .hash))")

        let activeJumpMode = self.inputWindow.activeJumpMode

        if let app = self.currentApp , activeJumpMode == .element {
            // For performance reasons, only traverse the accessibility tree if
            // the user is actually using the element-based navigation mode.
            // See https://github.com/mjrusso/scoot/issues/26 for more details.
            self.inputWindow.initializeCoreDataStructuresForElementBasedMovement(of: app)
        }

        if activeJumpMode == .search {
            self.inputWindow.startSearch()
        }

        OSLog.main.log("Using \(String(describing: activeJumpMode), privacy: .public) jump mode")

        self.inputWindow.showAppropriateJumpView()

        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.async {
            self.jumpWindows.forEach { window in
                window.orderFront(self)
            }
            self.inputWindow.makeMain()
            self.inputWindow.makeKeyAndOrderFront(self)
        }
    }

    func bringToForeground(using jumpMode: JumpMode) {
        inputWindow.activeJumpMode = jumpMode
        bringToForeground()
    }

    // MARK: Deactivation

    func bringToBackground() {
        // Hide the overlay explicitly. `NSApp.hide` alone can leave the labels on
        // screen: the jump windows are borderless, transparent and join all
        // Spaces, and the input window does not always resign main when the app
        // is hidden, so `windowDidResignMain` — the other place that hides the
        // labels — is skipped, and they stay stranded while the target window
        // moves underneath.
        inputWindow.hideJumpViews()
        jumpWindows.forEach { $0.orderOut(nil) }

        NSApp.hide(self)
    }

    /// Safety net: never leave the overlay up when Scoot is no longer active
    /// (for example when another app is activated without going through the
    /// click path).
    func applicationDidResignActive(_ notification: Notification) {

        #if DEBUG
        OSLog.main.debug("AppDelegate: applicationDidResignActive")
        #endif

        // Arriving late, after Scoot came back (= hides Scoot to press the
        // button, then brings it straight back): nothing to clean up.
        guard !NSApp.isActive else {
            return
        }

        for viewController in jumpViewControllers {
            viewController.hideGrid()
            viewController.hideElements()
            viewController.hideSearch()
        }
        inputWindow.cancelSearchReads()

        jumpWindows.forEach { $0.orderOut(nil) }
    }

    // MARK: Actions

    @IBAction func hidePressed(_ sender: NSMenuItem) {
        bringToBackground()
    }

    @IBAction func useElementBasedNavigationPressed(_ sender: NSMenuItem) {
        bringToForeground(using: .element)
    }

    @IBAction func useGridBasedNavigationPressed(_ sender: NSMenuItem) {
        bringToForeground(using: .grid)
    }

    @IBAction func useFreestyleNavigationPressed(_ sender: NSMenuItem) {
        bringToForeground(using: .freestyle)
    }

    @IBAction func settingsPressed(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController.showWindow(sender)
    }

    @IBAction func aboutPressed(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        aboutWindowController.showWindow(sender)
    }

    @IBAction func helpPressed(_ sender: NSMenuItem) {
        NSWorkspace.shared.open(URL(string: "https://github.com/mjrusso/scoot")!)
    }

    @IBAction func installationHelpRequested(_ sender: Any) {
        NSWorkspace.shared.open(URL(string: "https://github.com/mjrusso/scoot#installation")!)
    }

    // MARK: Debug Actions

    @IBAction func logScreenConfigurationAndUserInterfaceState(_ sender: NSMenuItem) {
        OSLog.main.log("Debug: logging screen configuration and UI state.")
        OSLog.main.logDetailsForAllConnectedScreens()
        OSLog.main.logDetailsForAllJumpWindows()
    }

    @IBAction func debugRebuildJumpWindows(_ sender: NSMenuItem) {
        OSLog.main.log("Debug: rebuilding all jump windows.")

        rebuildJumpWindows()

        bringToForeground()
    }

    @IBAction func toggleJumpWindowTint(_ sender: NSMenuItem) {
        OSLog.main.log("Debug: toggling tint of all jump windows.")

        jumpWindows.forEach {
            $0.backgroundColor = $0.backgroundColor == .clear ?
                UserSettings.shared.secondaryColor.withAlphaComponent(0.3) :
                .clear
        }
    }

    // MARK: Clicking Text on Request

    static let clickTextNotification = Notification.Name("com.kimirti.scoot.clickText")

    /// Texts `--click-text` may click. Any app can post the request, so only
    /// these are honoured; built in, since any app could also edit Scoot's
    /// preferences.
    static let clickTextAllowed = ["Use passkey"]

    private static var clickTextTask: Task<Void, Never>?

    /// Reads the screens (the pointer's first) and clicks the first whole-word
    /// match, where the frontmost app's window is on top, of an allowed text in
    /// `requested`, then puts the pointer back. Earlier texts win on the same
    /// screen; a screen read earlier wins over text order. Beeps when nothing
    /// matches.
    @MainActor
    func clickText(_ requested: [String]) {
        // Only right after a real key press (the hotkey): a program without
        // Accessibility access can post the request but can't fake input.
        let anyInput = CGEventType(rawValue: ~0)!
        guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput) < 1 else {
            OSLog.main.error("click-text: refusing a request with no recent key press")
            return
        }
        let allowed = Self.clickTextAllowed
        let texts = requested.filter { allowed.contains($0) }
        guard !texts.isEmpty else {
            OSLog.main.error("click-text: refusing texts that aren't allowed: \(requested.joined(separator: ", "), privacy: .public)")
            NSSound.beep()
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            OSLog.main.error("click-text: no Screen Recording access")
            NSSound.beep()
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else {
            OSLog.main.log("click-text: no frontmost app")
            NSSound.beep()
            return
        }
        Self.clickTextTask?.cancel()
        let pointerScreen = inputWindow.mouse.currentScreen?.frame
        let all = ScreenText.Display.all
        let displays = all.filter { $0.frame == pointerScreen } + all.filter { $0.frame != pointerScreen }
        let visible = NSScreen.screens.map(\.visibleFrame)

        Self.clickTextTask = Task { @MainActor in
            let start = Date()
            @MainActor func inApp(_ rect: CGRect) -> Bool {
                // The front-most window there, at any level, must be the app's:
                // another app's floating window could draw the text over some
                // other button.
                let centre = CGPoint(x: rect.midX, y: rect.midY).convertToCG()
                guard let top = Self.onScreenWindows().first(where: { $0.frame.contains(centre) }) else {
                    return false
                }
                if top.pid != app.processIdentifier {
                    OSLog.main.log("click-text: match covered by a window of \(top.owner, privacy: .public)")
                }
                return top.pid == app.processIdentifier
            }
            var lines = [ScreenText.Line]()
            for display in displays {
                do {
                    lines += try await ScreenText.read(display)
                } catch is CancellationError {
                    return
                } catch {
                    OSLog.main.error("click-text: reading the screen failed: \(String(describing: error), privacy: .public)")
                }
                guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication == app else {
                    return
                }
                for text in texts {
                    let matches = ScreenText.matches(of: text, in: lines, firstScreen: pointerScreen,
                                                     within: visible, wholeWords: true)
                    guard let rect = matches.first(where: inApp) else {
                        continue
                    }
                    OSLog.main.log("click-text: clicking \(text, privacy: .public) after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                    guard await Self.waitForModifierRelease() else {
                        OSLog.main.log("click-text: modifiers still held, not clicking")
                        NSSound.beep()
                        return
                    }
                    // Windows may have moved while reading and waiting.
                    guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication == app, inApp(rect) else {
                        return
                    }
                    Self.click(at: CGPoint(x: rect.midX, y: rect.midY).convertToCG())
                    return
                }
            }
            OSLog.main.log("click-text: no match for \(texts.joined(separator: ", "), privacy: .public)")
            NSSound.beep()
        }
    }

    /// On-screen windows that show something, front to back, with frames in
    /// Core Graphics coordinates. Leaves out Scoot's own and the Dock's (its
    /// window spans the screen but only draws the Dock).
    private static func onScreenWindows() -> [(pid: pid_t, owner: String, frame: CGRect)] {
        let skipped = Set([getpid()] + NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  !skipped.contains(pid),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else {
                return nil
            }
            return (pid, window[kCGWindowOwnerName as String] as? String ?? "?", frame)
        }
    }

    /// The hotkey's modifiers (Caps Lock acts as Control) may still be held;
    /// a Control-click would open a context menu. Waits up to a second;
    /// false when they are still held.
    private static func waitForModifierRelease() async -> Bool {
        let held: CGEventFlags = [.maskControl, .maskCommand, .maskAlternate, .maskShift]
        for _ in 0..<50 {
            guard !CGEventSource.flagsState(.combinedSessionState).intersection(held).isEmpty else {
                return true
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    /// Left-clicks at `point` (Core Graphics coordinates) with no modifiers,
    /// then puts the pointer back where it was.
    private static func click(at point: CGPoint) {
        let back = NSEvent.mouseLocation.convertToCG()
        func post(_ type: CGEventType, at location: CGPoint) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, at: point)
        usleep(30000)
        post(.leftMouseDown, at: point)
        usleep(10000)
        post(.leftMouseUp, at: point)
        usleep(30000)
        post(.mouseMoved, at: back)
    }

    // MARK: Testing and Previewing

    var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    var isRunningSwiftUIPreviews: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

}
