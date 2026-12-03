import AppKit
import KeyboardShortcuts

@MainActor
extension KeyboardShortcuts.Name {

    static let useElementBasedNavigation = Self(
        "useElementBasedNavigation",
        default: .init(.j, modifiers: [.command, .shift])
    )

    static let useGridBasedNavigation = Self(
        "useGridBasedNavigation",
        default: .init(.k, modifiers: [.command, .shift])
    )

    static let useFreestyleNavigation = Self(
        "useFreestyleNavigation",
        default: .init(.l, modifiers: [.command, .shift])
    )

    /// Control-/, like Vim's `/`.
    static let useSearchNavigation = Self(
        "useSearchNavigation",
        default: .init(.slash, modifiers: [.control])
    )

}


@MainActor
struct GlobalKeybindings {

    static var appDelegate: AppDelegate? {
        NSApp.delegate as? AppDelegate
    }

    static func registerGlobalKeyboardShortcuts() {

        KeyboardShortcuts.onKeyUp(for: .useElementBasedNavigation) {
            appDelegate?.bringToForeground(using: .element)
        }

        KeyboardShortcuts.onKeyUp(for: .useGridBasedNavigation) {
            appDelegate?.bringToForeground(using: .grid)
        }

        KeyboardShortcuts.onKeyUp(for: .useFreestyleNavigation) {
            appDelegate?.bringToForeground(using: .freestyle)
        }

        // On key down, not up: search invites typing straight away, and the
        // first letter must not reach the app behind.
        KeyboardShortcuts.onKeyDown(for: .useSearchNavigation) {
            appDelegate?.bringToForeground(using: .search)
        }

    }

    static func synchronizeMenuBarItemsWithGlobalKeyboardShortcuts() {
        guard let appDelegate = appDelegate else {
            return
        }

        appDelegate.useElementBasedNavigationMenuItem.setShortcut(for: .useElementBasedNavigation)
        appDelegate.useGridBasedNavigationMenuItem.setShortcut(for: .useGridBasedNavigation)
        appDelegate.useFreestyleNavigationMenuItem.setShortcut(for: .useFreestyleNavigation)
    }


}
