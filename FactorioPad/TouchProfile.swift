import Foundation
import CoreGraphics

struct TouchShortcut: Codable, Equatable {
    var name = ""
    var icon = "keyboard"
    var code: Int32 = 61
    var modifiers: UInt16 = 0
    var hold = false
    var catalogID: String?

    // Negative IDs are pointer inputs. Zero is reserved for an unassigned action.
    var mouseButton: UInt8? {
        switch code {
        case -1: return 1
        case -2: return 3
        case -3: return 2
        default: return nil
        }
    }
    var wheel: Int32 { code == -4 ? 1 : code == -5 ? -1 : 0 }
    var modifierKey: UInt16 {
        switch code {
        case 224: return 64
        case 225: return 1
        case 226: return 256
        case 227: return 1024
        default: return 0
        }
    }

    struct Key {
        let code: Int32
        let title: String
        let symbol: Int32
        init(_ code: Int32, _ title: String, _ symbol: Int32? = nil) {
            self.code = code
            self.title = title
            self.symbol = symbol ?? (0x40000000 | code)
        }
    }

    static let keys: [Key] = {
        var result: [Key] = []
        func characters(_ text: String, from start: Int32) {
            for (index, c) in text.utf8.enumerated() {
                result.append(Key(start + Int32(index), String(UnicodeScalar(c)).uppercased(), Int32(c)))
            }
        }
        characters("abcdefghijklmnopqrstuvwxyz1234567890", from: 4)
        result += [Key(44, "Space", 32), Key(40, "Return", 13), Key(41, "Esc", 27),
                   Key(42, "Backspace", 8), Key(43, "Tab", 9)]
        characters("-=[]\\", from: 45)
        characters(";'\u{60},./", from: 51)
        for i in 1...12 { result.append(Key(57 + Int32(i), "F\(i)")) }
        result += [Key(73, "Insert"), Key(74, "Home"), Key(75, "Page up"), Key(76, "Delete", 127),
                   Key(77, "End"), Key(78, "Page down"), Key(79, "Right"), Key(80, "Left"),
                   Key(81, "Down"), Key(82, "Up")]
        result += [Key(72, "Pause"), Key(85, "Num *"), Key(86, "Num -"), Key(87, "Num +"),
                   Key(98, "Num 0"), Key(99, "Num ."), Key(224, "Ctrl"), Key(225, "Shift"),
                   Key(226, "Alt"), Key(227, "Cmd"), Key(-1, "Left click"), Key(-2, "Right click"),
                   Key(-3, "Middle click"), Key(-4, "Wheel up"), Key(-5, "Wheel down")]
        return result
    }()

    var key: Key { Self.keys.first { $0.code == code } ?? Key(0, "Choose key") }
    var chord: String {
        guard code != 0 else { return "Unbound" }
        return (modifiers & 64 != 0 ? "Ctrl+" : "") + (modifiers & 1 != 0 ? "Shift+" : "")
            + (modifiers & 256 != 0 ? "Alt+" : "") + (modifiers & 1024 != 0 ? "Cmd+" : "") + key.title
    }
    var title: String { name.isEmpty ? chord : name }
}

struct TouchPlacement: Codable, Equatable {
    var slot: Int?
    var center: CGPoint?
    var diameter: CGFloat?
    var opacity = 1.0

    func frame(default original: CGRect, in bounds: CGRect) -> CGRect {
        let size = min(diameter ?? original.width, bounds.width, bounds.height)
        let x = center.map { bounds.minX + $0.x * bounds.width } ?? original.midX
        let y = center.map { bounds.minY + $0.y * bounds.height } ?? original.midY
        return CGRect(x: max(bounds.minX, min(bounds.maxX - size, x - size / 2)),
                      y: max(bounds.minY, min(bounds.maxY - size, y - size / 2)), width: size, height: size)
    }

    mutating func move(to point: CGPoint, in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        slot = nil
        center = CGPoint(x: (point.x - bounds.minX) / bounds.width, y: (point.y - bounds.minY) / bounds.height)
    }
}

struct TouchTab: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
}

enum TouchLocation: Codable, Equatable, Hashable {
    case pad, direct, tab(UUID)
}

struct TouchItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var action: FactorioTouchAction
    var location: TouchLocation
    var placement = TouchPlacement()
    var shortcut: TouchShortcut?
    var opens: UUID?
}

struct TouchProfile: Codable, Equatable {
    var tabs: [TouchTab] = []
    var items: [TouchItem] = []
    var stick = TouchPlacement()
    var toggle = TouchPlacement()

    init() {
        for (name, actions) in zip(["Build", "Items", "World", "App"], FactorioTouchAction.groups) {
            let tab = TouchTab(name: name)
            tabs.append(tab)
            items += actions.map { TouchItem(action: $0, location: .tab(tab.id)) }
        }
        for (location, actions) in [(TouchLocation.pad, FactorioTouchAction.primary), (.direct, [.inventory, .more, .back])] {
            for (index, action) in actions.enumerated() {
                items.append(TouchItem(action: action, location: location, placement: TouchPlacement(slot: index)))
            }
        }
    }

    func items(in location: TouchLocation) -> [TouchItem] { items.filter { $0.location == location } }

    func frame(_ item: TouchItem, in bounds: CGRect) -> CGRect {
        let layout = FactorioTouchLayout(safeBounds: bounds)
        let slots = item.location == .direct ? layout.menuActions : layout.actions
        let fallback = CGRect(x: bounds.midX - 28, y: bounds.midY - 28, width: 56, height: 56)
        let original = item.placement.slot.flatMap { slots.indices.contains($0) ? slots[$0] : nil } ?? fallback
        return item.placement.frame(default: original, in: bounds)
    }

    func toggleFrame(in bounds: CGRect) -> CGRect {
        let original = FactorioTouchLayout(safeBounds: bounds).modeSwitch
        guard let point = toggle.center else { return original }
        return CGRect(x: max(bounds.minX, min(bounds.maxX - 80, bounds.minX + point.x * bounds.width - 40)),
                      y: max(bounds.minY, min(bounds.maxY - 44, bounds.minY + point.y * bounds.height - 22)),
                      width: 80, height: 44)
    }

    mutating func removeTab(_ id: UUID) {
        guard tabs.count > 1 else { return }
        tabs.removeAll { $0.id == id }
        items.removeAll { $0.location == .tab(id) }
        for index in items.indices where items[index].opens == id { items[index].opens = nil }
    }

    mutating func put(_ item: TouchItem, in location: TouchLocation, bounds: CGRect) {
        var copy = item
        let original = items.firstIndex { $0.id == item.id }
        if let original, items[original].location == location {
            items[original] = copy
            return
        }
        items.removeAll { $0.id == item.id }
        copy.location = location
        copy.placement.slot = nil
        copy.placement.center = nil
        if case .tab = location {
            copy.opens = nil
        } else {
            var occupied = items(in: location).map { frame($0, in: bounds) } + [toggleFrame(in: bounds)]
            if location == .pad { occupied.append(stick.frame(default: FactorioTouchLayout(safeBounds: bounds).stick, in: bounds)) }
            let size = copy.placement.diameter ?? 56
            search: for y in stride(from: bounds.maxY - size - 12, through: bounds.minY + 52, by: -size - 6) {
                for x in stride(from: bounds.maxX - size - 12, through: bounds.minX, by: -size - 6) {
                    let rect = CGRect(x: x, y: y, width: size, height: size)
                    if occupied.allSatisfy({ !$0.intersects(rect) }) {
                        copy.placement.move(to: CGPoint(x: rect.midX, y: rect.midY), in: bounds)
                        break search
                    }
                }
            }
        }
        items.append(copy)
    }
}

struct TouchPresets: Codable {
    static let storageKey = "FactorioTouchPresets.v1"
    var current = TouchProfile()
    var saved: [String: TouchProfile] = [:]

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              ([value.current] + Array(value.saved.values)).allSatisfy({ !$0.tabs.isEmpty }) else { return Self() }
        return value
    }

    func save(to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}
