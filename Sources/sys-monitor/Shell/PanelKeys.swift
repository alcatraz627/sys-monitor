import AppKit

/// The keys the open panel answers. One table: the panel acts on it and
/// Settings lists it, so a key cannot exist without being findable.
enum PanelKeys: String, CaseIterable, Identifiable {
    case open, up, down, toggle, copy, find, nextMatch, previousMatch, clear, close
    case cpu, mem, disk, net, power, previousView, nextView, day
    case bigger, smaller, normalSize, settings, showKeys

    var id: String { rawValue }

    /// How the key is written, and what it does.
    var shown: (key: String, does: String) {
        switch self {
        case .open:     return ("⌥⌘M", "Open or close the panel, from any app")
        case .up:       return ("↑", "Row above")
        case .down:     return ("↓", "Row below")
        case .toggle:   return ("↩", "Open or close the row")
        case .copy:     return ("⌘C", "Copy the row")
        case .find:     return ("⌘F or ⌘K", "Find a process")
        case .nextMatch: return ("⌘G", "Next match")
        case .previousMatch: return ("⇧⌘G", "Previous match")
        case .clear:    return ("esc", "Clear the search, leave it, then close")
        case .close:    return ("⌘W", "Close the panel")
        case .cpu:      return ("⌘1", "Sort by CPU")
        case .mem:      return ("⌘2", "Sort by memory")
        case .disk:     return ("⌘3", "Sort by disk")
        case .net:      return ("⌘4", "Sort by network")
        case .power:    return ("⌘5", "Sort by power")
        case .previousView: return ("⌘[", "Previous list")
        case .nextView: return ("⌘]", "Next list")
        case .day:      return ("⌘D", "Show the day")
        case .bigger:   return ("⌘+", "Larger")
        case .smaller:  return ("⌘−", "Smaller")
        case .normalSize: return ("⌘0", "Medium size")
        case .settings: return ("⌘,", "Settings")
        case .showKeys: return ("⌘/", "These keys")
        }
    }

    /// The Sensors tab has no rows, so these mean something else there.
    static let inSensors: [(key: String, does: String)] = [("↑ ↓", "Part to part"), ("← →", "One sensor to the next"), ("↩", "Go to the part, and back"), ("+ − 0", "Closer, farther, the whole Mac"), (", .", "Back and forward in time"),
                                                              ("⇧ arrows", "Turn the Mac"), ("⌥ arrows", "Slide it"), ("T", "Ten minutes or the day"), ("esc", "Let go, step back, then close")]

    /// What a key press means in the panel. Nil leaves it to the system, which
    /// is how typing reaches the search field and ⌘, and ⌘Q reach the menu.
    static func action(code: UInt16, characters: String?, command: Bool, typing: Bool) -> PanelKeys? {
        if command {
            switch characters {
            case "f", "k": return .find
            case "w": return .close
            // While typing, ⌘C is for the selected text.
            case "c": return typing ? nil : .copy
            case "g": return .nextMatch
            case "G": return .previousMatch
            case "[": return .previousView
            case "]": return .nextView
            case "=", "+": return .bigger
            case "-": return .smaller
            case "0": return .normalSize
            case "/": return .showKeys
            case "d": return .day
            case "1": return .cpu
            case "2": return .mem
            case "3": return .disk
            case "4": return .net
            case "5": return .power
            default:  return nil
            }
        }
        switch code {
        case 126: return .up
        case 125: return .down
        case 36, 76: return .toggle
        case 53: return .clear
        default: return nil
        }
    }
}
