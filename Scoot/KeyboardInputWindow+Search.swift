import Cocoa
import Carbon.HIToolbox
import OSLog

enum SearchAction {
    case click
    case moveOnly
}

/// Search mode, like Vim's `/`: type text that is on screen, every match is
/// highlighted, Tab (or Control-n/j) and Shift-Tab (or Control-p/k) pick
/// another match, Return clicks the current one and Shift-Return only moves
/// the pointer there (then Return, ], \ or = act on it, as after a label).
extension KeyboardInputWindow {

    var isSearching: Bool {
        activeJumpMode == .search && !areLabelsParked
    }

    var currentSearchMatch: CGRect? {
        searchMatches.indices.contains(searchIndex) ? searchMatches[searchIndex] : nil
    }

    var isReadingScreen: Bool {
        searchScreensPending > 0
    }

    /// Return can act once its target can't change: every screen is read, or
    /// the pointer's screen is and has a match (its matches come first).
    var canActOnSearch: Bool {
        !isReadingScreen || (searchFirstScreenRead && !searchMatches.isEmpty)
    }

    /// Drops reads in flight and a queued Return: Escape, leaving Scoot or
    /// switching modes must never lead to a late click.
    func cancelSearchReads() {
        searchGeneration += 1
        searchPendingAction = nil
        searchScreensPending = 0
        searchTask?.cancel()
        searchTask = nil
    }

    /// Starts reading the screens; called each time search mode opens. The
    /// screen with the pointer is read first, then the others one by one (in
    /// parallel they slow each other down), and every screen's matches show as
    /// soon as it is read.
    func startSearch() {
        cancelSearchReads()
        let generation = searchGeneration
        searchQuery = ""
        searchLines = []
        searchMatches = []
        searchIndex = 0
        searchProblem = nil
        searchBarScreenFrame = activeScreen?.frame ?? NSScreen.main?.frame
        searchFirstScreenRead = false

        if !CGPreflightScreenCaptureAccess() {
            // Shows the system prompt the first time only; access granted
            // later takes effect once Scoot is reopened.
            CGRequestScreenCaptureAccess()
            searchProblem = "Allow Scoot in System Settings › Privacy › Screen Recording, then reopen Scoot"
            return
        }

        let barScreen = searchBarScreenFrame
        let all = ScreenText.Display.all
        let displays = all.filter { $0.frame == barScreen } + all.filter { $0.frame != barScreen }
        searchScreensPending = displays.count
        let start = Date()

        searchTask = Task { @MainActor [weak self] in
            for display in displays {
                guard let current = self, current.searchGeneration == generation else {
                    return
                }
                let result: Result<[ScreenText.Line], Error>
                do {
                    result = .success(try await ScreenText.read(display))
                } catch {
                    result = .failure(error)
                }
                guard let self, self.searchGeneration == generation else {
                    return
                }
                self.searchScreensPending -= 1
                if display.frame == barScreen || barScreen == nil {
                    self.searchFirstScreenRead = true
                }
                switch result {
                case .success(let lines):
                    OSLog.main.log("Read \(lines.count) lines of screen text in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                    self.searchLines += lines
                case .failure(let error):
                    OSLog.main.error("Reading the screen failed: \(String(describing: error), privacy: .public)")
                    self.searchProblem = "Couldn't read the screen"
                }
                self.updateSearchMatches()
                if let action = self.searchPendingAction, self.canActOnSearch {
                    self.searchPendingAction = nil
                    self.performSearchAction(action)
                }
            }
        }
    }

    func updateSearchMatches() {
        let current = currentSearchMatch
        // The overlay covers each screen's visible frame: text in the menu bar
        // or Dock would be a match nobody can see.
        searchMatches = ScreenText.matches(of: searchQuery, in: searchLines, firstScreen: searchBarScreenFrame,
                                           within: NSScreen.screens.map(\.visibleFrame))
        // Another screen's text arriving keeps the match Tab moved to.
        searchIndex = current.flatMap { searchMatches.firstIndex(of: $0) } ?? 0
        redrawJumpViews()
    }

    func stepSearchMatch(by delta: Int) {
        guard !searchMatches.isEmpty else {
            flashFeedback(duration: 0.4)
            return
        }
        searchIndex = (searchIndex + delta + searchMatches.count) % searchMatches.count
        redrawJumpViews()
    }

    func performSearchAction(_ action: SearchAction) {
        guard canActOnSearch else {
            // Still reading: act as soon as the text is in.
            searchPendingAction = action
            redrawJumpViews()
            return
        }
        guard let rect = currentSearchMatch else {
            flashFeedback(duration: 0.4)
            return
        }
        let target = CGPoint(x: rect.midX, y: rect.midY)
        mouse.move(to: target)
        switch action {
        case .click where isHoldingDownLeftMouseButton:
            // A drag started with = drops on the match.
            appDelegate?.bringToBackground()
            usleep(10000)
            mouse.notifyDrag(.left, at: target.convertToCG())
            mouse.release(.left, at: target.convertToCG())
            isHoldingDownLeftMouseButton = false
        case .click:
            appDelegate?.bringToBackground()
            usleep(10000)
            mouse.click(button: .left, at: target)
        case .moveOnly:
            // Same as a label typed after Space: the pointer waits on the
            // match for Return, ], \ or =.
            parkLabels()
            flashFeedback(at: rect.insetBy(dx: -4, dy: -4), duration: 1.4)
        }
    }

    /// Handles a key while the search bar is open; every key is either used
    /// or swallowed (Escape, Control-g and Control-[ are handled before).
    func handleSearchKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let keyCode = Int(event.keyCode)
        let plain = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            performSearchAction(modifiers.contains(.shift) ? .moveOnly : .click)
            return true
        case kVK_Tab:
            stepSearchMatch(by: modifiers.contains(.shift) ? -1 : 1)
            return true
        case kVK_DownArrow:
            stepSearchMatch(by: 1)
            return true
        case kVK_UpArrow:
            stepSearchMatch(by: -1)
            return true
        case kVK_Delete:
            if modifiers.contains(.command) {
                searchQuery = ""
            } else if modifiers.contains(.option) || modifiers.contains(.control) {
                deleteSearchWord()
            } else if !searchQuery.isEmpty {
                searchQuery.removeLast()
            }
            updateSearchMatches()
            return true
        default:
            break
        }

        if modifiers == .control {
            switch plain {
            case "n", "j":
                stepSearchMatch(by: 1)
            case "p", "k":
                stepSearchMatch(by: -1)
            case "w":
                deleteSearchWord()
                updateSearchMatches()
            case "u":
                searchQuery = ""
                updateSearchMatches()
            default:
                break
            }
            // Other Control keys would scroll or click behind the search.
            return true
        }

        // Arrow, Home, End and other function keys send private-use characters.
        guard modifiers.isSubset(of: [.shift, .option]),
              let typed = event.characters, !typed.isEmpty,
              typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) else {
            return true
        }
        searchQuery += typed
        updateSearchMatches()
        return true
    }

    private func deleteSearchWord() {
        while searchQuery.last?.isWhitespace == true {
            searchQuery.removeLast()
        }
        while let last = searchQuery.last, !last.isWhitespace {
            searchQuery.removeLast()
        }
    }

}
