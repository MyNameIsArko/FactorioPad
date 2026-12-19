import Foundation
import CoreGraphics

@main struct TouchControlTests {
    static func main() {
        let sizes = [
            CGRect(x: 0, y: 0, width: 568, height: 320),
            CGRect(x: 47, y: 0, width: 750, height: 369),
            CGRect(x: 59, y: 0, width: 814, height: 381),
            CGRect(x: 0, y: 0, width: 1133, height: 744),
            CGRect(x: 0, y: 24, width: 1194, height: 790),
            CGRect(x: 0, y: 24, width: 1366, height: 980),
            CGRect(x: 0, y: 0, width: 375, height: 281)
        ]
        for safe in sizes {
            let layout = FactorioTouchLayout(safeBounds: safe)
            let frames = [layout.stick, layout.modeSwitch] + layout.actions
            assert(frames.allSatisfy { safe.contains($0) }, "Controls must stay inside the safe area: \(safe)")
            assert(layout.actions.allSatisfy { $0.width >= 44 && $0.height >= 44 })
            assert(layout.modeSwitch.size == CGSize(width: 80, height: 44),
                "The Pad toggle must fit its icon and label side by side with an accessible height")
            assert(layout.panel.width <= 280 && layout.panel.height <= 184 && safe.contains(layout.panel))
            assert(layout.panel.maxX == safe.maxX - layout.edgeInset)
            assert(layout.stick.minX - safe.minX >= layout.edgeInset)
            assert(safe.maxX - layout.actions.map(\.maxX).max()! >= layout.edgeInset)
            assert(safe.maxY - layout.actions.map(\.maxY).max()! >= 24)
            assert(layout.menuActions.allSatisfy { safe.contains($0) && $0.width >= 44 && $0.height >= 44 })
            for (index, frame) in frames.enumerated() {
                assert(frames.dropFirst(index + 1).allSatisfy { !frame.intersects($0) }, "Controls must not overlap")
            }
        }
        let movement = FactorioTouchLayout.movement
        for viewport in [CGRect(x: 0, y: 0, width: 568, height: 320),
            CGRect(x: 0, y: 0, width: 852, height: 393),
            CGRect(x: 0, y: 0, width: 1133, height: 744)] {
            let keyboard = FactorioTouchLayout.keyboardFrame(in: viewport)
            assert(viewport.contains(keyboard) && keyboard.size == CGSize(width: 44, height: 44))
            assert(keyboard.minX > viewport.midX && keyboard.minY > viewport.midY)
            assert(abs((viewport.maxX - keyboard.maxX) - (viewport.maxY - keyboard.maxY)) < 0.001,
                "The keyboard button must use matching bottom and right edge gaps in every input mode")
            let toggle = FactorioTouchLayout.touchToggleFrame(in: viewport)
            assert(viewport.contains(toggle) && toggle.size == CGSize(width: 44, height: 44))
            assert(toggle.minX == keyboard.minX && toggle.maxY == keyboard.minY - 8,
                "Show touch controls must sit above the keyboard with an eight-point gap")
        }
        assert(movement(.zero, 56).isEmpty)
        assert(movement(CGPoint(x: 8, y: 0), 56).isEmpty)
        assert(movement(CGPoint(x: 56, y: 0), 56) == [7])
        assert(movement(CGPoint(x: -56, y: 0), 56) == [4])
        assert(movement(CGPoint(x: 0, y: -56), 56) == [26])
        assert(movement(CGPoint(x: 0, y: 56), 56) == [22])
        assert(movement(CGPoint(x: 56, y: -56), 56) == [7, 26])
        assert(movement(CGPoint(x: 56, y: 0), 0).isEmpty)
        assert(Set(FactorioTouchAction.primary + FactorioTouchAction.groups.flatMap { $0 }) == Set(FactorioTouchAction.allCases))
        assert(FactorioTouchAction.groups.allSatisfy { (1...6).contains($0.count) && Set($0).count == $0.count })
        let groupedActions = FactorioTouchAction.groups.flatMap { $0 }
        assert(Set(groupedActions).count == groupedActions.count, "Each action must appear in only one Tools tab")
        assert(FactorioTouchAction.copy.key?.modifiers == 0x0040)
        assert(FactorioTouchAction.deconstruct.key?.modifiers == 0x0100)
        assert(FactorioTouchAction.groups[1].contains(.drop))
        assert(FactorioTouchAction.drop.key?.code == 29 && FactorioTouchAction.drop.key?.symbol == 122)
        assert(FactorioTouchAction.drop.key?.modifiers == 0 && FactorioTouchAction.drop.held,
            "Drop one must hold Z without modifiers until the finger is released")
        assert(FactorioTouchAction.transferStack.targetModifiers == 0x0001)
        assert(FactorioTouchAction.transferAll.targetModifiers == 0x0040)
        assert(FactorioTouchAction.allCases.filter { $0.targetModifiers != nil } == [.transferStack, .transferAll])
        let entries = TouchCatalog.groups.flatMap(\.entries)
        assert(entries.count == 205 && Set(entries.map(\.id)).count == entries.count)
        for entry in entries {
            let input = entry.shortcut(icon: "keyboard", bindings: [:])
            assert((input.code == 0) == entry.binding.isEmpty, "Unrecognized binding for \(entry.id)")
        }
        let overrides = TouchCatalog.bindings(in: "[controls]\n; cut=COMMAND + X\ncut=CONTROL + SHIFT + X\n[other]\ncut=F1")
        assert(TouchCatalog.byID["cut"]!.shortcut(icon: "", bindings: overrides).chord == "Ctrl+Shift+X")
        assert(TouchCatalog.byID["build-ghost"]!.shortcut(icon: "", bindings: [:]).mouseButton == 1)
        assert(TouchCatalog.byID["craft-5"]!.shortcut(icon: "", bindings: [:]).mouseButton == 3)
        assert(TouchCatalog.byID["cycle-quality-up"]!.shortcut(icon: "", bindings: [:]).wheel == 1)

        var profile = TouchProfile()
        let screen = sizes[3]
        assert(profile.items(in: .pad).map(\.action) == FactorioTouchAction.primary)
        assert(profile.items(in: .direct).map(\.action) == [.inventory, .more, .back])
        assert(profile.items(in: .pad).map { profile.frame($0, in: screen) } == FactorioTouchLayout(safeBounds: screen).actions)
        let tab = TouchTab(name: "My tools")
        profile.tabs.append(tab)
        let shortcut = TouchShortcut(name: "Debug", code: 61, modifiers: 65, hold: true)
        assert(shortcut.chord == "Ctrl+Shift+F4" && shortcut.key.symbol == 0x4000003d)
        assert(Set(TouchShortcut.keys.map(\.code)).count == TouchShortcut.keys.count)
        let custom = TouchItem(action: .rotate, location: .pad, shortcut: shortcut)
        profile.put(custom, in: .pad, bounds: screen)
        let added = profile.items.last!
        assert(profile.items(in: .pad).dropLast().allSatisfy {
            !profile.frame($0, in: screen).intersects(profile.frame(added, in: screen))
        })
        for safe in sizes { assert(safe.contains(profile.frame(added, in: safe))) }
        profile.put(added, in: .tab(tab.id), bounds: screen)
        profile.put(TouchItem(action: .more, location: .direct, opens: tab.id), in: .direct, bounds: screen)
        assert(profile.items(in: .tab(tab.id)).first?.shortcut == shortcut)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defer { defaults.removeObject(forKey: TouchPresets.storageKey) }
        let presets = TouchPresets(current: profile, saved: ["Custom": profile])
        try! presets.save(to: defaults)
        assert(TouchPresets.load(from: defaults).saved["Custom"] == profile)
        profile.removeTab(tab.id)
        assert(!profile.items.contains { $0.opens == tab.id || $0.location == .tab(tab.id) })
        for tab in profile.tabs { profile.removeTab(tab.id) }
        assert(profile.tabs.count == 1)
        defaults.set(Data([0]), forKey: TouchPresets.storageKey)
        assert(TouchPresets.load(from: defaults).current.tabs.count == 4)
        print("Factorio touch layout, movement, and shortcut tests passed.")
    }
}
