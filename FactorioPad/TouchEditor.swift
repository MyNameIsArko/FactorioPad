import SwiftUI
import UniformTypeIdentifiers

extension TouchItem {
    func title(in profile: TouchProfile) -> String {
        if let shortcut { return shortcut.title }
        if let opens, let tab = profile.tabs.first(where: { $0.id == opens }) { return tab.name }
        return action.caption
    }

    var symbol: String { shortcut?.icon ?? action.symbol }
}

private struct TouchDraft {
    var presets = TouchPresets.load()
    var history: [TouchPresets] = []
    var profile: TouchProfile { presets.current }

    mutating func change(_ update: (inout TouchProfile) -> Void) {
        history.append(presets)
        update(&presets.current)
    }

    mutating func undo() {
        if let last = history.popLast() { presets = last }
    }
}

private enum EditorSheet: Identifiable {
    case edit(TouchItem), menus, presets, stick
    var id: String {
        switch self {
        case .edit(let item): return item.id.uuidString
        case .menus: return "menus"
        case .presets: return "presets"
        case .stick: return "stick"
        }
    }
}

private struct StickPreview: View {
    let opacity: Double

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.5))
            Circle().strokeBorder(.white.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [5]))
            Text("MOVE").font(.caption.bold()).padding(10).background(.white.opacity(0.2), in: Circle())
        }.opacity(opacity)
    }
}

private struct ButtonPreview: View {
    let item: TouchItem
    let profile: TouchProfile
    let size: CGFloat

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: item.symbol).font(.system(size: size * 0.32))
            Text(item.title(in: profile)).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(3).frame(width: size, height: size)
        .background(.black.opacity(0.8), in: Circle())
        .overlay(Circle().strokeBorder(.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4])))
        .opacity(item.placement.opacity)
        .accessibilityElement(children: .ignore).accessibilityLabel(item.title(in: profile))
        .foregroundStyle(.white)
    }
}

struct TouchEditor: View {
    @State private var draft = TouchDraft()
    @State private var pad: Bool
    @State private var sheet: EditorSheet?
    @State private var preview: TouchPlacement?
    @State private var reset = false
    @State private var failed = false
    @State private var hint = "Tap to edit. Drag to move, swap or drop onto Tools."
    private let close: () -> Void
    private var location: TouchLocation { pad ? .pad : .direct }
    // Keep slider changes out of undo history until Apply.
    private var profile: TouchProfile {
        var result = draft.profile
        guard let preview else { return result }
        switch sheet {
        case .stick: result.stick = preview
        case .edit(let item):
            if let index = result.items.firstIndex(where: { $0.id == item.id }) {
                result.items[index].placement = preview
            }
        default: break
        }
        return result
    }

    init(pad: Bool, close: @escaping () -> Void) {
        _pad = State(initialValue: pad)
        self.close = close
    }

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size)
            let layout = FactorioTouchLayout(safeBounds: bounds)
            let profile = self.profile
            ZStack(alignment: .top) {
                Color.black.opacity(0.58).ignoresSafeArea()
                if pad {
                    let frame = profile.stick.frame(default: layout.stick, in: bounds)
                    MovableControl(frame: frame, tapped: { sheet = .stick }, dropped: { point in
                        draft.change { $0.stick.move(to: point, in: bounds) }
                    }) {
                        StickPreview(opacity: profile.stick.opacity)
                    }
                }
                ForEach(profile.items(in: location)) { item in
                    let frame = profile.frame(item, in: bounds)
                    MovableControl(frame: frame, tapped: { sheet = .edit(item) }, dropped: { point in
                        drop(item, at: point, bounds: bounds)
                    }) {
                        ButtonPreview(item: item, profile: profile, size: frame.width)
                    }
                }
                MovableControl(frame: profile.toggleFrame(in: bounds), tapped: { pad.toggle() }, dropped: { point in
                    draft.change { $0.toggle.move(to: point, in: bounds) }
                }) {
                    Label("Pad", systemImage: pad ? "dpad.fill" : "dpad")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(pad ? Color.orange : .white)
                }
                toolbar(compact: geo.size.width < 690, bounds: bounds)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .sheet(item: $sheet, onDismiss: { preview = nil }) { route in
                switch route {
                case .edit(let item): ItemSettings(draft: $draft, initial: item, bounds: bounds) { preview = $0 }
                case .menus: MenuEditor(draft: $draft, bounds: bounds)
                case .presets: PresetEditor(draft: $draft)
                case .stick: StickEditor(draft: $draft, diameter: layout.stick.width) { preview = $0 }
                }
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .tint(.orange)
        .alert("Reset this layout?", isPresented: $reset) {
            Button("Reset", role: .destructive) { draft.change { $0 = TouchProfile() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Both pad modes and all menus will return to their defaults. Saved presets stay available.") }
        .alert("Couldn’t save layout", isPresented: $failed) { Button("OK") {} }
    }

    private func toolbar(compact: Bool, bounds: CGRect) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: compact ? 4 : 12) {
                Button("Cancel", action: close)
                Spacer(minLength: 0)
                Button { draft.undo(); hint = "Change undone" } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(draft.history.isEmpty).labelStyle(.iconOnly)
                Button { pad.toggle() } label: { Text(pad ? "Pad on" : "Pad off") }
                Group {
                    Button { sheet = .edit(TouchItem(action: .rotate, location: location)) } label: {
                        Label("Add button", systemImage: "plus.circle.fill")
                    }
                    Button { sheet = .menus } label: { Label("Menus", systemImage: "square.grid.2x2") }
                }.labelStyle(EditorLabelStyle(compact: compact))
                Menu {
                    Button("Presets", systemImage: "square.stack") { sheet = .presets }
                    Button("Mirror layout", systemImage: "arrow.left.and.right") { mirror(bounds) }
                    Button("Reset layout", systemImage: "arrow.counterclockwise", role: .destructive) { reset = true }
                } label: { Label("Layout options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                Spacer(minLength: 0)
                Button("Done") {
                    do { try draft.presets.save(); close() } catch { failed = true }
                }.buttonStyle(.borderedProminent).foregroundStyle(.black)
            }
            .font(.subheadline.bold()).buttonStyle(.bordered).controlSize(compact ? .small : .regular)
            .padding(.horizontal, 16).frame(minHeight: 60)
            .background {
                UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
                    .fill(.black.opacity(0.82))
                    .ignoresSafeArea(edges: [.top, .horizontal])
            }
            if !compact { Text(hint).font(.callout).padding(8).background(.black.opacity(0.65), in: Capsule()).allowsHitTesting(false) }
        }
    }

    private func mirror(_ bounds: CGRect) {
        draft.change { profile in
            func opposite(_ rect: CGRect) -> CGPoint {
                CGPoint(x: bounds.width - rect.midX, y: rect.midY)
            }
            let stick = profile.stick.frame(default: FactorioTouchLayout(safeBounds: bounds).stick, in: bounds)
            let toggle = profile.toggleFrame(in: bounds)
            profile.stick.move(to: opposite(stick), in: bounds)
            profile.toggle.move(to: opposite(toggle), in: bounds)
            for i in profile.items.indices {
                let item = profile.items[i]
                guard item.location == .direct || item.location == .pad else { continue }
                let rect = profile.frame(item, in: bounds)
                profile.items[i].placement.move(to: opposite(rect), in: bounds)
                profile.items[i].placement.diameter = rect.width
            }
        }
        hint = "Both pad modes mirrored"
    }

    private func drop(_ item: TouchItem, at point: CGPoint, bounds: CGRect) {
        let target = profile.items(in: location).first { $0.id != item.id && profile.frame($0, in: bounds).contains(point) }
        guard let index = profile.items.firstIndex(where: { $0.id == item.id }) else { return }
        if let target, target.action == .more, target.shortcut == nil, item.action != .more {
            var moved = item
            moved.location = .tab(target.opens ?? profile.tabs[0].id)
            sheet = .edit(moved)
        } else if let target, let other = profile.items.firstIndex(where: { $0.id == target.id }) {
            draft.change {
                let old = $0.items[index].placement
                $0.items[index].placement = $0.items[other].placement
                $0.items[other].placement = old
            }
            hint = "Buttons swapped"
        } else {
            let size = profile.frame(item, in: bounds).width
            draft.change {
                $0.items[index].placement.move(to: point, in: bounds)
                $0.items[index].placement.diameter = size
            }
            hint = "Tap a button to resize or reassign it"
        }
    }
}

private struct EditorLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack { configuration.icon; if !compact { configuration.title } }
    }
}

private struct MovableControl<Content: View>: View {
    let frame: CGRect
    let tapped: () -> Void
    let dropped: (CGPoint) -> Void
    @ViewBuilder var content: () -> Content
    @GestureState private var offset = CGSize.zero

    var body: some View {
        content()
            .frame(width: frame.width, height: frame.height).contentShape(Rectangle())
            .onTapGesture(perform: tapped)
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).updating($offset) { value, state, _ in
                state = value.translation
            }.onEnded { value in
                dropped(CGPoint(x: frame.midX + value.translation.width, y: max(66 + frame.height / 2, frame.midY + value.translation.height)))
            })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton).accessibilityAction { tapped() }
            .position(x: frame.midX + offset.width, y: frame.midY + offset.height)
            .zIndex(offset == .zero ? 0 : 1)
    }
}

private struct ItemSettings: View {
    @Binding var draft: TouchDraft
    @Environment(\.dismiss) private var dismiss
    @State private var item: TouchItem
    @State private var shortcut: TouchShortcut
    @State private var picking: Bool
    @State private var search = ""
    let bounds: CGRect
    let isNew: Bool
    let preview: (TouchPlacement) -> Void

    init(draft: Binding<TouchDraft>, initial: TouchItem, bounds: CGRect, preview: @escaping (TouchPlacement) -> Void = { _ in }) {
        self.preview = preview
        _draft = draft
        _item = State(initialValue: initial)
        _shortcut = State(initialValue: initial.shortcut ?? TouchShortcut())
        self.bounds = bounds
        isNew = !draft.wrappedValue.profile.items.contains { $0.id == initial.id }
        _picking = State(initialValue: isNew)
    }

    @State private var bindings: [String: String] = [:]
    private var needsKey: Bool { item.shortcut != nil && shortcut.code == 0 }
    private var assignment: String {
        if let id = shortcut.catalogID, item.shortcut != nil, let entry = TouchCatalog.byID[id] { return entry.title }
        return item.shortcut == nil ? item.title(in: draft.profile) : "Custom shortcut"
    }

    private var onScreen: Bool { item.location == .pad || item.location == .direct }

    var body: some View {
        NavigationStack {
            Form {
                Section("Assignment") {
                    Button { picking = true } label: {
                        HStack {
                            Label(assignment,
                                  systemImage: item.symbol)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                    }
                    if item.shortcut != nil { shortcutControls }
                }
                Section("Show in") {
                    Picker("Location", selection: $item.location) {
                        Text("Screen · Pad on").tag(TouchLocation.pad)
                        Text("Screen · Pad off").tag(TouchLocation.direct)
                        if item.action != .more {
                            ForEach(draft.profile.tabs) { tab in Text(tab.name).tag(TouchLocation.tab(tab.id)) }
                        }
                    }
                }
                if onScreen {
                    Section("Appearance") {
                        let size = draft.profile.frame(item, in: bounds).width
                        HStack(spacing: 16) {
                            ButtonPreview(item: previewItem, profile: draft.profile, size: size)
                                .frame(width: 112, height: 112)
                                .accessibilityHidden(true)
                            VStack {
                                LabeledContent("Size", value: "\(Int(size)) pt")
                                Slider(value: Binding(get: { size }, set: { item.placement.diameter = $0 }),
                                       in: 44...112, step: 2).accessibilityLabel("Button size")
                                LabeledContent("Opacity", value: item.placement.opacity.formatted(.percent))
                                Slider(value: $item.placement.opacity, in: 0.25...1, step: 0.05)
                                    .accessibilityLabel("Button opacity")
                            }.font(.subheadline)
                        }
                        .onChange(of: item.placement) { _, value in preview(value) }
                    }
                }
                if !isNew {
                    Section {
                        Button("Duplicate", systemImage: "plus.square.on.square") { save(duplicate: true) }.disabled(needsKey)
                        Button("Remove button", role: .destructive) {
                            draft.change { $0.items.removeAll { $0.id == item.id } }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Add button" : "Edit button").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isNew ? "Add" : "Apply") { save() }.disabled(needsKey) }
            }
            .navigationDestination(isPresented: $picking) { actions }
            .onChange(of: shortcut.code) { _, _ in
                if shortcut.wheel != 0 { shortcut.hold = false }
            }
            .task { bindings = TouchCatalog.gameBindings() }
        }
        .preferredColorScheme(.dark).tint(.orange)
    }

    private var previewItem: TouchItem {
        var result = item
        if result.shortcut != nil { result.shortcut = shortcut }
        return result
    }

    private var shortcutControls: some View {
        Group {
            TextField("Button name (optional)", text: $shortcut.name)
            Picker("Icon", selection: $shortcut.icon) {
                let icons = ["keyboard", "star.fill", "gearshape.fill", "hand.tap.fill", "flag.fill"]
                    + TouchCatalog.groups.map(\.icon)
                ForEach(icons, id: \.self) { icon in
                    Image(systemName: icon).tag(icon)
                }
            }
            Picker("Input", selection: $shortcut.code) {
                if needsKey { Text("Choose key").tag(Int32(0)) }
                ForEach(TouchShortcut.keys, id: \.code) { key in Text(key.title).tag(key.code) }
            }
            HStack {
                modifierButton("Ctrl", 64)
                modifierButton("Shift", 1)
                modifierButton("Alt", 256)
                modifierButton("Cmd", 1024)
            }.buttonStyle(.borderless)
            if shortcut.wheel == 0 {
                Picker("Behavior", selection: $shortcut.hold) {
                    Text("Tap").tag(false)
                    Text("Hold").tag(true)
                }.pickerStyle(.segmented)
            }
            Text(needsKey ? "Choose an input and bind it to this action in Factorio." : "Sends \(shortcut.chord). Match this to your Factorio binding.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func modifierButton(_ text: String, _ mask: UInt16) -> some View {
        let active = shortcut.modifiers & mask != 0
        return Button { shortcut.modifiers ^= mask } label: {
            Text(text).frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(active ? Color.black : .white)
                .background(active ? Color.orange : .white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        }.accessibilityValue(active ? "On" : "Off")
    }

    private var actions: some View {
        List {
            if search.isEmpty || "Custom shortcut".localizedCaseInsensitiveContains(search) {
                Button("Custom shortcut", systemImage: "keyboard") {
                    if shortcut.catalogID != nil { shortcut = TouchShortcut() }
                    item.action = .rotate
                    item.shortcut = shortcut
                    item.opens = nil
                    picking = false
                }
            }
            if onScreen {
                Section("Open menu") {
                    if search.isEmpty { Button("Tools · Last tab", systemImage: "square.grid.2x2") { assign(.more) } }
                    ForEach(draft.profile.tabs.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { tab in
                        Button(tab.name, systemImage: "folder") { assign(.more, tab: tab.id) }
                    }
                }
            }
            ForEach(TouchCatalog.groups, id: \.name) { group in
                ActionCategory(group: group, bindings: bindings, search: search) { entry, input in
                    if let native = entry.native, (bindings[entry.id] ?? entry.binding) == entry.binding {
                        assign(native)
                    } else {
                        shortcut = input
                        item.action = .rotate
                        item.shortcut = input
                        item.opens = nil
                        picking = false
                        search = ""
                    }
                }
            }
            Section("FactorioPad") {
                ForEach([FactorioTouchAction.keyboard, .guide, .hideControls].filter {
                    search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                }, id: \.self) { action in
                    Button(action.title, systemImage: action.symbol) { assign(action) }
                }
            }
        }
        .navigationTitle("Choose action")
        .searchable(text: $search, prompt: "Search actions")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cancel") { dismiss() } } }
    }

    private func assign(_ action: FactorioTouchAction, tab: UUID? = nil) {
        item.action = action
        item.shortcut = nil
        item.opens = tab
        picking = false
        search = ""
    }

    private func save(duplicate: Bool = false) {
        var result = previewItem
        if duplicate { result.id = UUID() }
        draft.change { $0.put(result, in: result.location, bounds: bounds) }
        dismiss()
    }
}

private struct ActionCategory: View {
    let group: TouchCatalog.Group
    let bindings: [String: String]
    let search: String
    let select: (TouchCatalog.Entry, TouchShortcut) -> Void
    @State private var expanded = false

    private var matches: [TouchCatalog.Entry] {
        if search.isEmpty || group.name.localizedCaseInsensitiveContains(search) { return group.entries }
        return group.entries.filter { entry in
            [entry.title, entry.caption, entry.id, entry.native?.title ?? "",
             entry.shortcut(icon: group.icon, bindings: bindings).chord].contains {
                $0.localizedCaseInsensitiveContains(search)
            }
        }
    }

    var body: some View {
        let entries = matches
        if search.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                rows(entries)
            } label: {
                Label(group.name, systemImage: group.icon)
            }
        } else if !entries.isEmpty {
            Section(group.name) { rows(entries) }
        }
    }

    private func rows(_ entries: [TouchCatalog.Entry]) -> some View {
        ForEach(entries) { entry in
            let input = entry.shortcut(icon: group.icon, bindings: bindings)
            let controllerOnly = entry.controller && input.code == 0
            Button { select(entry, input) } label: {
                HStack {
                    Text(entry.title).multilineTextAlignment(.leading)
                    Spacer()
                    Text(controllerOnly ? "Controller" : input.chord)
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            .disabled(controllerOnly)
        }
    }
}

private struct TabDrop: DropDelegate {
    let target: UUID
    @Binding var hovered: UUID?
    let move: (UUID) -> Void

    func dropEntered(info: DropInfo) { hovered = target }
    func dropExited(info: DropInfo) {
        if hovered == target { hovered = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        hovered = nil
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let text = value as? String, let id = UUID(uuidString: text) else { return }
            DispatchQueue.main.async { move(id) }
        }
        return true
    }
}

private struct MenuEditor: View {
    @Binding var draft: TouchDraft
    let bounds: CGRect
    @Environment(\.dismiss) private var dismiss
    @State private var item: TouchItem?
    @State private var naming = false
    @State private var name = ""
    @State private var rename: UUID?
    @State private var remove: TouchTab?
    @State private var confirming = false
    @State private var selected: UUID?
    @State private var options = false
    @GestureState private var preview: TabDrag?
    @State private var pendingDrop: TabDrag?

    // The parent binding can deliver the new order a frame after the gesture ends.
    // Keep the landing positions until the new order takes their place.
    private var drag: TabDrag? {
        guard let state = pendingDrop ?? preview,
              draft.profile.tabs.indices.contains(state.source),
              draft.profile.tabs[state.source].id == state.id else { return nil }
        return state
    }
    private let tabWidth: CGFloat = 102
    private var stride: CGFloat { tabWidth + 8 }
    @State private var hovered: UUID?

    private var tab: TouchTab {
        draft.profile.tabs.first { $0.id == selected } ?? draft.profile.tabs[0]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                List {
                    itemRows
                    Button("Add button", systemImage: "plus.circle") {
                        item = TouchItem(action: .rotate, location: .tab(tab.id))
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Menus").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Undo") { draft.undo() }.disabled(draft.history.isEmpty) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $item) { ItemSettings(draft: $draft, initial: $0, bounds: bounds) }
            .alert(rename == nil ? "New tab" : "Rename tab", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { saveName() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("Remove \(remove?.name ?? "") and its buttons?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let remove { draft.change { $0.removeTab(remove.id) } }
                }
            } message: { Text("Screen buttons that opened this tab will open Tools instead.") }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    // Preview and committed positions share one origin, so dropping a tab
                    // never animates its translation back to the old slot.
                    ZStack(alignment: .leading) {
                        if let drag {
                            Capsule().fill(.orange.opacity(0.13))
                                .overlay(Capsule().strokeBorder(.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                                .frame(width: tabWidth, height: 44)
                                .offset(x: CGFloat(drag.destination) * stride)
                                .animation(.easeOut(duration: 0.13), value: drag.destination)
                                .allowsHitTesting(false)
                        }
                        ForEach(draft.profile.tabs) { option in
                            tabButton(option).id(option.id)
                                .zIndex(drag?.id == option.id ? 1 : 0)
                        }
                    }
                    .frame(width: CGFloat(draft.profile.tabs.count - 1) * stride + tabWidth, alignment: .leading)
                }
                .scrollDisabled(drag != nil)
                .onChange(of: draft.profile.tabs) { _, _ in pendingDrop = nil }
                .onChange(of: draft.profile.tabs.count) { old, new in
                    if new > old { withAnimation { reader.scrollTo(tab.id) } }
                }
            }
            Button { rename = nil; name = ""; naming = true } label: {
                Label("New tab", systemImage: "plus.circle.fill")
                    .labelStyle(.iconOnly).font(.title2).frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }

    private struct TabDrag {
        let id: UUID
        let offset: CGFloat
        let source: Int
        let destination: Int

        func shift(_ index: Int) -> CGFloat {
            if index > source && index <= destination { return -1 }
            if index < source && index >= destination { return 1 }
            return 0
        }
    }

    private func dragState(_ id: UUID, _ translation: CGFloat) -> TabDrag? {
        let tabs = draft.profile.tabs
        guard let source = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let offset = min(CGFloat(tabs.count - source - 1) * stride, max(-CGFloat(source) * stride, translation))
        return TabDrag(id: id, offset: offset, source: source,
                       destination: source + Int((offset / stride).rounded()))
    }

    private func reorderGesture(_ id: UUID) -> some Gesture {
        LongPressGesture(minimumDuration: 0.24, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($preview) { value, state, _ in
                if case .second(true, let movement) = value {
                    state = dragState(id, movement?.translation.width ?? 0)
                }
            }
            .onEnded { value in
                guard case .second(true, let movement) = value, let movement,
                      let final = dragState(id, movement.translation.width),
                      final.source != final.destination else { return }
                pendingDrop = final
                draft.change { profile in
                    let moved = profile.tabs.remove(at: final.source)
                    profile.tabs.insert(moved, at: final.destination)
                }
                selected = id
            }
    }

    private func tabButton(_ option: TouchTab) -> some View {
        let active = option.id == tab.id
        let index = draft.profile.tabs.firstIndex(of: option) ?? 0
        let moving = drag?.id == option.id
        let select = {
            if active { options = true } else { selected = option.id }
        }
        let x = CGFloat(index) * stride + (moving ? drag?.offset ?? 0 : (drag?.shift(index) ?? 0) * stride)
        return HStack(spacing: 4) {
            Text(option.name).lineLimit(1).minimumScaleFactor(0.72)
            if active { Image(systemName: "chevron.down").font(.caption.bold()) }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 8).frame(width: tabWidth, height: 44)
        .foregroundStyle(active ? Color.black : Color.primary)
        .background(active ? Color.orange : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        .overlay(Capsule().strokeBorder(.orange, lineWidth: moving || hovered == option.id ? 2 : 0))
        .opacity(moving ? 0.85 : 1)
        .contentShape(Rectangle())
        .onTapGesture { select() }
        .simultaneousGesture(reorderGesture(option.id))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { select() }
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(active ? .isSelected : [])
        .confirmationDialog(option.name, isPresented: Binding(
            get: { active && options }, set: { options = $0 }
        )) {
            Button("Rename") {
                rename = option.id
                name = option.name
                naming = true
            }
            Button("Delete", role: .destructive) {
                remove = option
                confirming = true
            }.disabled(draft.profile.tabs.count == 1)
            Button("Cancel", role: .cancel) {}
        }
        .onDrop(of: [.text], delegate: TabDrop(target: option.id, hovered: $hovered) { id in
            guard let moved = draft.profile.items.first(where: { $0.id == id }),
                  moved.location != .tab(option.id) else { return }
            draft.change { $0.put(moved, in: .tab(option.id), bounds: bounds) }
            selected = option.id
        })
        .offset(x: x)
        .animation(moving || drag == nil ? nil : .easeOut(duration: 0.13), value: x)
    }

    private var itemRows: some View {
        let items = draft.profile.items(in: .tab(tab.id))
        return ForEach(items) { entry in
            Button { item = entry } label: {
                HStack {
                    Label(entry.title(in: draft.profile), systemImage: entry.symbol)
                    Spacer()
                    Text(entry.shortcut?.chord ?? "").foregroundStyle(.secondary)
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                }
            }
            .onDrag {
                return NSItemProvider(object: entry.id.uuidString as NSString)
            }
        }
        .onMove { from, to in
            let id = tab.id
            var moved = items
            moved.move(fromOffsets: from, toOffset: to)
            draft.change {
                $0.items.removeAll { $0.location == .tab(id) }
                $0.items += moved
            }
        }
    }

    private func saveName() {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(16))
        if let index = draft.profile.tabs.firstIndex(where: { $0.id == rename }) {
            draft.change { $0.tabs[index].name = clean }
        } else {
            let newTab = TouchTab(name: clean)
            draft.change { $0.tabs.append(newTab) }
            selected = newTab.id
        }
    }
}

private struct StickEditor: View {
    @Binding var draft: TouchDraft
    let diameter: CGFloat
    let preview: (TouchPlacement) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var placement = TouchPlacement()

    private func stick(_ size: CGFloat) -> some View {
        StickPreview(opacity: placement.opacity).frame(width: size, height: size)
            .frame(width: 220, height: 220).accessibilityHidden(true)
    }

    private func sliders(_ size: CGFloat) -> some View {
        VStack {
            LabeledContent("Size", value: "\(Int(size)) pt")
            Slider(value: Binding(get: { size }, set: { placement.diameter = $0 }),
                   in: 96...220, step: 4).accessibilityLabel("Pad size")
            LabeledContent("Opacity", value: placement.opacity.formatted(.percent))
            Slider(value: $placement.opacity, in: 0.25...1, step: 0.05).accessibilityLabel("Pad opacity")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                let size = placement.diameter ?? diameter
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        stick(size)
                        sliders(size).frame(minWidth: 180)
                    }
                    VStack { stick(size); sliders(size) }
                }
            }
            .onChange(of: placement) { _, value in preview(value) }
            .onAppear { placement = draft.profile.stick }
            .navigationTitle("Movement pad")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { draft.change { $0.stick = placement }; dismiss() }
                }
            }
        }
    }
}

private struct PresetEditor: View {
    @Binding var draft: TouchDraft
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        NavigationStack {
            List {
                HStack {
                    TextField("Preset name", text: $name)
                    Button("Save") {
                        draft.history.append(draft.presets)
                        draft.presets.saved[clean] = draft.profile
                        name = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(clean.isEmpty || draft.presets.saved[clean] != nil)
                }
                ForEach(draft.presets.saved.keys.sorted(), id: \.self) { key in
                    Button {
                        if let value = draft.presets.saved[key] { draft.change { $0 = value } }
                        dismiss()
                    } label: {
                        HStack {
                            Text(key).foregroundStyle(.primary)
                            Spacer()
                            if draft.presets.saved[key] == draft.profile {
                                Image(systemName: "checkmark").foregroundStyle(.orange)
                            }
                        }.contentShape(Rectangle())
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            draft.history.append(draft.presets)
                            draft.presets.saved[key] = nil
                        }
                    }
                }
            }
            .navigationTitle("Presets").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
