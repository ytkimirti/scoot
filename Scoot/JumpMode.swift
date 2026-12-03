import Foundation

enum JumpMode {
    case grid // Grid-based navigation mode.
    case element // Element-based navigation mode.
    case freestyle // A freeform usage mode, offering no navigation assistance.
    case search // Type text seen on screen; Return clicks it.
}
