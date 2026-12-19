import Foundation

// Stable game control IDs let saved shortcuts keep their identity when the caption changes.
enum TouchCatalog {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let binding: String
        let native: FactorioTouchAction?
        let caption: String
        let hold: Bool
        let controller: Bool

        init(_ id: String, _ title: String, _ binding: String, native: FactorioTouchAction? = nil,
             caption: String? = nil, hold: Bool = false, controller: Bool = false) {
            self.id = id
            self.title = title
            self.binding = binding
            self.native = native
            self.caption = caption ?? title
            self.hold = native?.held ?? hold
            self.controller = controller
        }

        func shortcut(icon: String, bindings: [String: String]) -> TouchShortcut {
            let input = bindings[id] ?? binding
            var shortcut = TouchShortcut(name: caption, icon: icon, code: 0, hold: hold, catalogID: id)
            let parts = input.uppercased().components(separatedBy: " + ")
            for modifier in parts.dropLast() {
                switch modifier {
                case "SHIFT": shortcut.modifiers |= 1
                case "CONTROL": shortcut.modifiers |= 64
                case "ALT", "OPTION": shortcut.modifiers |= 256
                case "COMMAND": shortcut.modifiers |= 1024
                default: return shortcut
                }
            }
            guard let last = parts.last, !last.isEmpty else { return shortcut }
            let title = TouchCatalog.keyNames[last] ?? last
            shortcut.code = TouchShortcut.keys.first { $0.title.uppercased() == title }?.code ?? 0
            return shortcut
        }
    }

    struct Group {
        let name: String
        let icon: String
        let entries: [Entry]
    }

    private static let keyNames = [
        "MOUSE-BUTTON-1": "LEFT CLICK", "MOUSE-BUTTON-2": "RIGHT CLICK", "MOUSE-BUTTON-3": "MIDDLE CLICK",
        "MOUSE-WHEEL-UP": "WHEEL UP", "MOUSE-WHEEL-DOWN": "WHEEL DOWN",
        "LCTRL": "CTRL", "LSHIFT": "SHIFT", "LALT": "ALT", "LGUI": "CMD",
        "GRAVE": "`", "ESCAPE": "ESC", "KP_PLUS": "NUM +", "KP_MINUS": "NUM -",
        "KP_MULTIPLY": "NUM *", "KP_0": "NUM 0", "KP_PERIOD": "NUM ."
    ]

    // Read only the controls section. Prefer a player's explicit changes over commented defaults.
    static func bindings(in config: String) -> [String: String] {
        var result: [String: String] = [:]
        var controls = false
        for line in config.split(whereSeparator: \.isNewline) {
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") {
                if controls { break }
                controls = text == "[controls]"
                continue
            }
            guard controls else { continue }
            let commented = text.hasPrefix(";")
            if commented { text.removeFirst() }
            guard let equals = text.firstIndex(of: "=") else { continue }
            let key = text[..<equals].trimmingCharacters(in: .whitespaces)
            if commented && result[key] != nil { continue }
            result[key] = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static func gameBindings() -> [String: String] {
        guard let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let text = try? String(contentsOf: root.appendingPathComponent("config/config.ini"), encoding: .utf8)
        else { return [:] }
        return bindings(in: text)
    }

    static let byID = Dictionary(uniqueKeysWithValues: groups.flatMap(\.entries).map { ($0.id, $0) })

    // Factorio 2.0.77 Mac defaults, used before the game writes config.ini.
    static let groups: [Group] = [
        Group(name: "Building & mining", icon: "hammer.fill", entries: [
            Entry("build", "Build", "mouse-button-1", native: .build),
            Entry("mine", "Mine", "mouse-button-2", native: .mine),
            Entry("rotate", "Rotate", "R", native: .rotate),
            Entry("reverse-rotate", "Reverse rotate", "SHIFT + R", caption: "Reverse"),
            Entry("flip-horizontal", "Flip horizontal", "H", caption: "Flip H"),
            Entry("flip-vertical", "Flip vertical", "V", caption: "Flip V"),
            Entry("build-ghost", "Build ghost", "SHIFT + mouse-button-1", caption: "Ghost", hold: true),
            Entry("super-forced-build", "Super-forced build", "CONTROL + SHIFT + mouse-button-1", caption: "Force", hold: true),
            Entry("build-with-obstacle-avoidance", "Build with obstacle avoidance", "CONTROL + mouse-button-1", caption: "Avoid", hold: true),
            Entry("larger-terrain-building-area", "Larger tile building area", "KP_PLUS", caption: "Area +"),
            Entry("smaller-terrain-building-area", "Smaller tile building area", "KP_MINUS", caption: "Area −"),
            Entry("remove-pole-cables", "Remove pole cables", "SHIFT + mouse-button-1", caption: "Unwire"),
            Entry("copy-entity-settings", "Copy entity settings", "SHIFT + mouse-button-2", caption: "Copy cfg"),
            Entry("paste-entity-settings", "Paste entity settings", "SHIFT + mouse-button-1", caption: "Paste cfg"),
            Entry("toggle-rail-layer", "Toggle rail layer", "G", caption: "Rail"),
            Entry("clear-cursor", "Clear cursor", "Q", caption: "Clear"),
            Entry("pipette", "Pipette tool", "Q", native: .pick),
            Entry("use-item", "Use item", "mouse-button-2", caption: "Use"),
            Entry("alternative-use-item", "Queue command", "SHIFT + mouse-button-2", caption: "Queue"),
            Entry("cycle-quality-up", "Increase quality", "ALT + mouse-wheel-up", caption: "Quality +"),
            Entry("cycle-quality-down", "Decrease quality", "ALT + mouse-wheel-down", caption: "Quality −"),
        ]),
        Group(name: "Movement & combat", icon: "scope", entries: [
            Entry("move-up", "Move up", "W", caption: "Up", hold: true),
            Entry("move-down", "Move down", "S", caption: "Down", hold: true),
            Entry("move-left", "Move left", "A", caption: "Left", hold: true),
            Entry("move-right", "Move right", "D", caption: "Right", hold: true),
            Entry("shoot-enemy", "Shoot enemy", "SPACE", native: .shoot),
            Entry("shoot-selected", "Shoot selected", "SHIFT + SPACE", caption: "Target", hold: true),
            Entry("next-weapon", "Next weapon", "C", caption: "Weapon"),
            Entry("toggle-driving", "Enter/leave vehicle", "RETURN", native: .vehicle),
            Entry("pick-items", "Pick up items on the ground", "F", native: .pickup),
            Entry("drop-cursor", "Drop item", "Z", native: .drop),
        ]),
        Group(name: "Inventory & transfers", icon: "shippingbox.fill", entries: [
            Entry("open-character-gui", "Open character screen", "E", native: .inventory),
            Entry("open-gui", "Open object's GUI", "mouse-button-1", caption: "Open"),
            Entry("confirm-gui", "Confirm window", "E", caption: "Confirm"),
            Entry("pick-item", "Pick up/drop item stack", "mouse-button-1", caption: "Stack"),
            Entry("stack-transfer", "Stack transfer", "SHIFT + mouse-button-1", native: .transferStack),
            Entry("inventory-transfer", "Inventory transfer", "CONTROL + mouse-button-1", native: .transferAll),
            Entry("fast-entity-transfer", "Fast entity transfer", "CONTROL + mouse-button-1", caption: "Send"),
            Entry("cursor-split", "Cursor split", "mouse-button-2", caption: "Split"),
            Entry("stack-split", "Stack split", "SHIFT + mouse-button-2", caption: "Half"),
            Entry("inventory-split", "Inventory split", "CONTROL + mouse-button-2", caption: "Split inv"),
            Entry("fast-entity-split", "Fast entity split", "CONTROL + mouse-button-2", caption: "Half send"),
            Entry("toggle-filter", "Toggle filter", "COMMAND + mouse-button-2", caption: "Filter"),
            Entry("open-item", "Open item's GUI", "mouse-button-2", caption: "Inspect"),
            Entry("copy-inventory-filter", "Copy inventory filter", "SHIFT + mouse-button-2", caption: "Copy filter"),
            Entry("paste-inventory-filter", "Paste inventory filter", "SHIFT + mouse-button-1", caption: "Paste filter"),
        ]),
        Group(name: "Crafting", icon: "wrench.fill", entries: [
            Entry("craft", "Craft 1", "mouse-button-1"),
            Entry("craft-5", "Craft 5", "mouse-button-2"),
            Entry("craft-all", "Craft all", "SHIFT + mouse-button-1"),
            Entry("cancel-craft", "Cancel crafting 1", "mouse-button-1", caption: "Cancel 1"),
            Entry("cancel-craft-5", "Cancel crafting 5", "mouse-button-2", caption: "Cancel 5"),
            Entry("cancel-craft-all", "Cancel crafting all", "SHIFT + mouse-button-1", caption: "Cancel all"),
        ]),
        Group(name: "Blueprints & clipboard", icon: "doc.on.doc", entries: [
            Entry("copy", "Copy", "COMMAND + C"),
            Entry("cut", "Cut", "COMMAND + X"),
            Entry("paste", "Paste", "COMMAND + V"),
            Entry("undo", "Undo", "COMMAND + Z"),
            Entry("redo", "Redo", "SHIFT + COMMAND + Z"),
            Entry("cycle-clipboard-forwards", "Next clipboard", "SHIFT + mouse-wheel-up", caption: "Clip +"),
            Entry("cycle-clipboard-backwards", "Previous clipboard", "SHIFT + mouse-wheel-down", caption: "Clip −"),
            Entry("toggle-blueprint-library", "Toggle blueprint library", "B", native: .blueprints),
            Entry("give-blueprint", "Make new blueprint", "ALT + B", caption: "New plan"),
            Entry("give-blueprint-book", "Make new blueprint book", "", caption: "Book"),
            Entry("give-deconstruction-planner", "Make new deconstruction planner", "ALT + D", native: .deconstruct),
            Entry("give-upgrade-planner", "Make new upgrade planner", "ALT + U", native: .upgrade),
            Entry("select-for-blueprint", "Select for blueprint", "mouse-button-1", caption: "Select", hold: true),
            Entry("select-for-cancel-deconstruct", "Select for deconstruction cancellation", "SHIFT + mouse-button-1", caption: "Cancel", hold: true),
            Entry("select-for-super-forced-deconstruct", "Select for super-forced deconstruction", "CONTROL + SHIFT + mouse-button-1", caption: "Force", hold: true),
            Entry("reverse-select", "Reverse select", "mouse-button-2", caption: "Reverse", hold: true),
            Entry("alt-reverse-select", "Alternative reverse select", "SHIFT + mouse-button-2", caption: "Alt rev", hold: true),
            Entry("deselect", "Deselect", "CONTROL + mouse-button-1", caption: "Deselect", hold: true),
            Entry("cycle-blueprint-forwards", "Blueprint book next", "SHIFT + mouse-wheel-down", caption: "Book +"),
            Entry("cycle-blueprint-backwards", "Blueprint book previous", "SHIFT + mouse-wheel-up", caption: "Book −"),
        ]),
        Group(name: "Blueprint alignment", icon: "square.grid.3x3", entries: [
            Entry("move-blueprint-absolute-grid-up", "Move blueprint absolute grid up", "COMMAND + UP", caption: "Grid ↑"),
            Entry("move-blueprint-absolute-grid-down", "Move blueprint absolute grid down", "COMMAND + DOWN", caption: "Grid ↓"),
            Entry("move-blueprint-absolute-grid-left", "Move blueprint absolute grid left", "COMMAND + LEFT", caption: "Grid ←"),
            Entry("move-blueprint-absolute-grid-right", "Move blueprint absolute grid right", "COMMAND + RIGHT", caption: "Grid →"),
            Entry("move-blueprint-entities-up", "Move blueprint entities up", "SHIFT + UP", caption: "Plan ↑"),
            Entry("move-blueprint-entities-down", "Move blueprint entities down", "SHIFT + DOWN", caption: "Plan ↓"),
            Entry("move-blueprint-entities-left", "Move blueprint entities left", "SHIFT + LEFT", caption: "Plan ←"),
            Entry("move-blueprint-entities-right", "Move blueprint entities right", "SHIFT + RIGHT", caption: "Plan →"),
        ]),
        Group(name: "Map & navigation", icon: "map.fill", entries: [
            Entry("toggle-map", "Toggle world map", "TAB", caption: "Map"),
            Entry("zoom-in", "Zoom in", "mouse-wheel-up", native: .zoomIn),
            Entry("zoom-out", "Zoom out", "mouse-wheel-down", native: .zoomOut),
            Entry("drag-map", "Drag map", "mouse-button-1", caption: "Drag", hold: true),
            Entry("move-tag", "Move tag", "mouse-button-1", caption: "Tag", hold: true),
            Entry("place-ping", "Ping a map location", "CONTROL + ALT + mouse-button-1", caption: "Ping"),
            Entry("pin", "Pin", "ALT + mouse-button-2", caption: "Pin"),
            Entry("place-in-chat", "Place a tag in chat", "SHIFT + mouse-button-1", caption: "In chat"),
            Entry("next-surface", "Select next surface", "DOWN", caption: "Surface +"),
            Entry("previous-surface", "Select previous surface", "UP", caption: "Surface −"),
            Entry("back", "Back", "ALT + LEFT"),
            Entry("forward", "Forward", "ALT + RIGHT"),
        ]),
        Group(name: "Windows & information", icon: "macwindow", entries: [
            Entry("toggle-menu", "Toggle menu", "ESCAPE", native: .back),
            Entry("open-technology-gui", "Toggle technology screen", "T", native: .research),
            Entry("production-statistics", "Toggle production statistics", "P", caption: "Stats"),
            Entry("logistic-networks", "Toggle logistic networks", "L", caption: "Logistics"),
            Entry("open-trains-gui", "Toggle train overview", "O", caption: "Trains"),
            Entry("open-factoriopedia", "Open factoriopedia", "ALT + mouse-button-1", caption: "Pedia"),
            Entry("show-info", "Toggle \"Alt-mode\"", "LALT", native: .alt),
            Entry("focus-search", "Focus search", "COMMAND + F", caption: "Search"),
            Entry("toggle-console", "Toggle chat (and Lua console)", "GRAVE", caption: "Chat"),
            Entry("activate-tooltip", "Activate tooltip", "LSHIFT", caption: "Tooltip", hold: true),
            Entry("scroll-tooltip-up", "Scroll tooltip up", "SHIFT + mouse-wheel-up", caption: "Tip ↑"),
            Entry("scroll-tooltip-down", "Scroll tooltip down", "SHIFT + mouse-wheel-down", caption: "Tip ↓"),
            Entry("pause-game", "Pause game", "PAUSE", caption: "Pause"),
            Entry("confirm-message", "Confirm message", "TAB", caption: "Confirm"),
            Entry("previous-mod", "Select previous mod", "BACKSPACE", caption: "Prev mod"),
        ]),
        Group(name: "Equipment & wiring", icon: "bolt.fill", entries: [
            Entry("toggle-equipment-movement-bonus", "Toggle exoskeleton", "ALT + E", caption: "Exo"),
            Entry("toggle-personal-logistic-requests", "Toggle personal logistic requests", "ALT + L", caption: "Roboport"),
            Entry("toggle-personal-roboport", "Toggle personal roboport", "ALT + F", caption: "Requests"),
            Entry("give-copper-wire", "Copper wire connection mode", "ALT + C", caption: "Copper"),
            Entry("give-green-wire", "Green wire connection mode", "ALT + G", caption: "Green"),
            Entry("give-red-wire", "Red wire connection mode", "ALT + R", caption: "Red"),
            Entry("give-spidertron-remote", "Spidertron remote", "ALT + A", caption: "Spider"),
            Entry("give-artillery-targeting-remote", "Artillery targeting remote", "ALT + T", caption: "Artillery"),
            Entry("give-discharge-defense-remote", "Discharge defense remote", "ALT + Y", caption: "Defense"),
        ]),
        Group(name: "Trains", icon: "tram.fill", entries: [
            Entry("connect-train", "Connect train", "J", caption: "Connect"),
            Entry("disconnect-train", "Disconnect train", "K", caption: "Unlink"),
            Entry("add-station", "Add train stop", "SHIFT + mouse-button-1", caption: "Stop"),
            Entry("add-temporary-station", "Add temporary train stop", "CONTROL + mouse-button-1", caption: "Temp stop"),
            Entry("rename-all", "Rename all", "CONTROL + mouse-button-1", caption: "Rename"),
            Entry("fast-wait-condition", "Fast-add wait condition", "SHIFT + mouse-button-1", caption: "Wait"),
        ]),
        Group(name: "Quickbar slots", icon: "rectangle.grid.1x2", entries: [
            Entry("quick-bar-button-1", "Shortcut 1", "1", caption: "Slot 1"),
            Entry("quick-bar-button-2", "Shortcut 2", "2", caption: "Slot 2"),
            Entry("quick-bar-button-3", "Shortcut 3", "3", caption: "Slot 3"),
            Entry("quick-bar-button-4", "Shortcut 4", "4", caption: "Slot 4"),
            Entry("quick-bar-button-5", "Shortcut 5", "5", caption: "Slot 5"),
            Entry("quick-bar-button-6", "Shortcut 6", "6", caption: "Slot 6"),
            Entry("quick-bar-button-7", "Shortcut 7", "7", caption: "Slot 7"),
            Entry("quick-bar-button-8", "Shortcut 8", "8", caption: "Slot 8"),
            Entry("quick-bar-button-9", "Shortcut 9", "9", caption: "Slot 9"),
            Entry("quick-bar-button-10", "Shortcut 10", "0", caption: "Slot 10"),
            Entry("quick-bar-button-1-secondary", "Secondary shortcut 1", "", caption: "Alt 1"),
            Entry("quick-bar-button-2-secondary", "Secondary shortcut 2", "", caption: "Alt 2"),
            Entry("quick-bar-button-3-secondary", "Secondary shortcut 3", "", caption: "Alt 3"),
            Entry("quick-bar-button-4-secondary", "Secondary shortcut 4", "", caption: "Alt 4"),
            Entry("quick-bar-button-5-secondary", "Secondary shortcut 5", "", caption: "Alt 5"),
            Entry("quick-bar-button-6-secondary", "Secondary shortcut 6", "", caption: "Alt 6"),
            Entry("quick-bar-button-7-secondary", "Secondary shortcut 7", "", caption: "Alt 7"),
            Entry("quick-bar-button-8-secondary", "Secondary shortcut 8", "", caption: "Alt 8"),
            Entry("quick-bar-button-9-secondary", "Secondary shortcut 9", "", caption: "Alt 9"),
            Entry("quick-bar-button-10-secondary", "Secondary shortcut 10", "", caption: "Alt 10"),
        ]),
        Group(name: "Quickbar pages", icon: "square.stack.fill", entries: [
            Entry("rotate-active-quick-bars", "Rotate active quickbars", "X", caption: "Cycle"),
            Entry("next-active-quick-bar", "Next active quickbar", "", caption: "Bar +"),
            Entry("previous-active-quick-bar", "Previous active quickbar", "", caption: "Bar −"),
            Entry("action-bar-select-page-1", "Select quickbar 1", "SHIFT + 1", caption: "Bar 1"),
            Entry("action-bar-select-page-2", "Select quickbar 2", "SHIFT + 2", caption: "Bar 2"),
            Entry("action-bar-select-page-3", "Select quickbar 3", "SHIFT + 3", caption: "Bar 3"),
            Entry("action-bar-select-page-4", "Select quickbar 4", "SHIFT + 4", caption: "Bar 4"),
            Entry("action-bar-select-page-5", "Select quickbar 5", "SHIFT + 5", caption: "Bar 5"),
            Entry("action-bar-select-page-6", "Select quickbar 6", "SHIFT + 6", caption: "Bar 6"),
            Entry("action-bar-select-page-7", "Select quickbar 7", "SHIFT + 7", caption: "Bar 7"),
            Entry("action-bar-select-page-8", "Select quickbar 8", "SHIFT + 8", caption: "Bar 8"),
            Entry("action-bar-select-page-9", "Select quickbar 9", "SHIFT + 9", caption: "Bar 9"),
            Entry("action-bar-select-page-10", "Select quickbar 10", "SHIFT + 0", caption: "Bar 10"),
        ]),
        Group(name: "Interface & music", icon: "music.note", entries: [
            Entry("increase-ui-scale", "Increase UI scale", "COMMAND + KP_PLUS", caption: "UI +"),
            Entry("decrease-ui-scale", "Decrease UI scale", "COMMAND + KP_MINUS", caption: "UI −"),
            Entry("reset-ui-scale", "Reset UI scale to automatic", "COMMAND + KP_0", caption: "Reset UI"),
            Entry("play-next-track", "Play the next music track", "", caption: "Next"),
            Entry("play-previous-track", "Play the previous music track", "", caption: "Prev"),
            Entry("pause-resume-music", "Pause/Resume music", "", caption: "Music"),
        ]),
        Group(name: "Map editor & replay", icon: "pencil", entries: [
            Entry("slash-editor", "/editor", "SHIFT + COMMAND + F11"),
            Entry("toggle-entity", "Toggle entity", "", caption: "Toggle"),
            Entry("next-player-in-replay", "Next player in replay", "F10", caption: "Player"),
            Entry("editor-next-variation", "Next variation", "mouse-button-3", caption: "Var +"),
            Entry("editor-previous-variation", "Previous variation", "SHIFT + mouse-button-3", caption: "Var −"),
            Entry("editor-clone-item", "Clone item", "SHIFT + mouse-button-3", caption: "Clone"),
            Entry("editor-delete-item", "Delete item", "CONTROL + mouse-button-3", caption: "Delete"),
            Entry("editor-toggle-pause", "Toggle entity paused", "KP_0", caption: "Pause"),
            Entry("editor-tick-once", "Tick once", "KP_PERIOD", caption: "Tick"),
            Entry("editor-speed-up", "Increase game speed", "SHIFT + KP_PLUS", caption: "Faster"),
            Entry("editor-speed-down", "Decrease game speed", "SHIFT + KP_MINUS", caption: "Slower"),
            Entry("editor-reset-speed", "Reset game speed to 1", "SHIFT + KP_MULTIPLY", caption: "1×"),
            Entry("editor-set-clone-brush-source", "Set clone brush source", "SHIFT + mouse-button-2", caption: "Source"),
            Entry("editor-set-clone-brush-destination", "Set clone brush destination", "SHIFT + mouse-button-1", caption: "Dest", hold: true),
            Entry("editor-switch-to-surface", "Switch to surface #", "LCTRL", caption: "Surface", hold: true),
            Entry("editor-remove-scripting-object", "Remove scripting object", "SHIFT + mouse-button-2", caption: "Remove"),
        ]),
        Group(name: "Debug tools", icon: "ladybug.fill", entries: [
            Entry("debug-toggle-atlas-gui", "Toggle atlas GUI", "CONTROL + F3", caption: "Atlas"),
            Entry("debug-toggle-gui-visibility", "Toggle GUI visibility", "CONTROL + SHIFT + F4", caption: "GUI"),
            Entry("debug-toggle-debug-settings", "Toggle debug settings GUI", "F4", caption: "Debug"),
            Entry("debug-toggle-basic", "Toggle basic debug", "F5", caption: "Basic"),
            Entry("debug-reset-zoom", "Reset zoom level", "F9", caption: "Reset"),
            Entry("debug-reset-zoom-2x", "Set zoom level to 2x", "CONTROL + F9", caption: "2×"),
            Entry("toggle-gui-debug", "Toggle GUI debug", "CONTROL + F5", caption: "GUI dbg"),
            Entry("toggle-gui-style-view", "Toggle GUI style view", "CONTROL + F6", caption: "Style"),
            Entry("toggle-gui-shadows", "Toggle GUI shadows", "CONTROL + F7", caption: "Shadow"),
            Entry("toggle-gui-glows", "Toggle GUI glows", "CONTROL + F8", caption: "Glow"),
            Entry("open-prototypes-gui", "Open prototypes GUI", "CONTROL + SHIFT + E", caption: "Proto"),
            Entry("open-prototype-explorer-gui", "Open prototype explorer GUI", "CONTROL + SHIFT + F", caption: "Explore"),
        ]),
        Group(name: "Controller", icon: "gamecontroller.fill", entries: [
            Entry("move", "Move", "", controller: true),
            Entry("look", "Look", "", controller: true),
            Entry("alternative-gui-move-up", "Alternative GUI move up", "", controller: true),
            Entry("alternative-gui-move-down", "Alternative GUI move down", "", controller: true),
            Entry("alternative-gui-move-left", "Alternative GUI move left", "", controller: true),
            Entry("alternative-gui-move-right", "Alternative GUI move right", "", controller: true),
            Entry("toggle-free-cursor", "Toggle free cursor", "", controller: true),
            Entry("controller-gui-logistics-tab", "Open character logistics", "F1", caption: "Logistics"),
            Entry("controller-gui-character-tab", "Open character info", "F2", caption: "Info"),
            Entry("controller-gui-crafting-tab", "Open character crafting", "F3", caption: "Craft"),
            Entry("show-quick-panel", "Show quick panel", "", controller: true),
            Entry("next-quick-panel-page", "Next page", "", controller: true),
            Entry("previous-quick-panel-page", "Previous page", "", controller: true),
            Entry("next-quick-panel-tab", "Next tab", "", controller: true),
            Entry("previous-quick-panel-tab", "Previous tab", "", controller: true),
            Entry("close-menu", "Close menu", "", controller: true),
        ]),
    ]
}
