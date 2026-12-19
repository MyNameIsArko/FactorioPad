import UIKit
import SwiftUI

// The keyboard bridge is outside this native interface test.
private var typedKeys: [String] = []
func FactorioKeyboardTypeKey(_ text: String) { typedKeys.append(text) }
func FactorioKeyboardBackspace() {}
func FactorioKeyboardReturn() {}
func FactorioKeyboardTab() {}
private var functionKeys: [Int32] = []
func FactorioKeyboardFunctionKey(_ number: Int32) { functionKeys.append(number) }

private final class TestTouch: UITouch {
    var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
}

private func descendants(_ view: UIView) -> [UIView] {
    view.subviews.flatMap { [$0] + descendants($0) }
}

private func visible(_ view: UIView) -> Bool {
    !view.isHidden && (view.superview.map(visible) ?? true)
}

private func testKeyboard() {
    let keyboard = FactorioOnScreenKeyboardView(frame: CGRect(x: 0, y: 0, width: 844, height: 280))
    func tap(_ label: String) {
        descendants(keyboard).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == label }!
            .sendActions(for: .touchUpInside)
    }
    tap("k")
    tap("Shift")
    tap("K")
    tap("123")
    tap("#+=")
    tap("`")
    tap("Function keys")
    for number in 1...12 { tap("F\(number)") }
    assert(functionKeys == Array(Int32(1)...12))
    tap("Function keys")
    tap("~")
    tap("space")
    assert(typedKeys == ["k", "K", "`", "~", " "], "Keyboard buttons must send key taps, including console keys")
}

private func testControls(_ controls: FactorioTouchControlsView) {
    let all = descendants(controls)
    for button in all where button.accessibilityIdentifier?.hasPrefix("touch-") == true {
        assert(button.subviews.compactMap { $0 as? UIImageView }.contains { $0.image != nil },
            "Missing action symbol: \(button.accessibilityIdentifier!)")
    }
    let groups = all.compactMap { $0 as? UISegmentedControl }.first { $0.accessibilityLabel == "Tool group" }!
    let padToggle = all.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "pad-toggle" }!
    let cancelTransfer = all.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "transfer-cancel" }!
    assert(padToggle.configuration?.title == "Pad" && padToggle.configuration?.image != nil)
    assert(!padToggle.isSelected && padToggle.accessibilityValue == "Off" && visible(padToggle) && !visible(cancelTransfer))
    assert(padToggle.bounds.size == CGSize(width: 80, height: 44))
    assert(!all.contains { $0.accessibilityLabel == "Expand control bar" },
        "The top bar and its expand control must be removed")
    func button(_ action: FactorioTouchAction) -> UIButton {
        all.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "touch-" + action.rawValue && visible($0) }!
    }
    var actions: [(FactorioTouchAction, Bool)] = []
    var aim: [CGPoint] = []
    var movement: [Set<Int32>] = []
    controls.onAction = { action, pressed in
        actions.append((action, pressed))
    }
    controls.onAim = { aim.append($0) }
    controls.onMovement = { movement.append($0) }
    assert(!controls.precision && !visible(all.first { $0.accessibilityIdentifier == "touch-build" }!))
    assert(controls.hitTest(CGPoint(x: controls.bounds.midX, y: 24), with: nil) == nil,
        "The top of the game must receive touches without an overlay bar")
    padToggle.sendActions(for: .touchUpInside)
    assert(controls.precision && padToggle.isSelected && padToggle.accessibilityValue == "On",
        "Pad must toggle on and report its state in one tap")
    let activePadImage = padToggle.configuration!.image!
    padToggle.sendActions(for: .touchUpInside)
    assert(!controls.precision && !padToggle.isSelected && padToggle.accessibilityValue == "Off")
    assert(padToggle.configuration?.title == "Pad" && padToggle.configuration?.image != activePadImage,
        "Pad must keep its label and change its icon between on and off")
    padToggle.sendActions(for: .touchUpInside)
    controls.layoutIfNeeded()
    let pad = all.first { $0.accessibilityLabel == "Movement pad" }!
    let padTouch = TestTouch()
    pad.touchesBegan([padTouch], with: nil)
    assert(pad.subviews.allSatisfy { pad.bounds.contains($0.frame) }, "The floating pad must stay away from the screen edge")
    padTouch.point = CGPoint(x: 60, y: 0)
    pad.touchesMoved([padTouch], with: nil)
    assert(movement.last == [7])
    pad.touchesCancelled([padTouch], with: nil)
    assert(movement.last!.isEmpty)
    let build = button(.build)
    let touch = TestTouch()
    _ = build.beginTracking(touch, with: nil)
    build.sendActions(for: .touchDown)
    touch.point = CGPoint(x: 300, y: 25)
    assert(build.continueTracking(touch, with: nil), "Building must keep tracking outside its button")
    assert(aim == [touch.point] && actions.last!.0 == .build && actions.last!.1)
    build.sendActions(for: .touchCancel)
    let count = aim.count
    touch.point.x += 20
    _ = build.continueTracking(touch, with: nil)
    assert(aim.count == count && !actions.last!.1, "Cancellation must stop both aiming and the held action")
    let releasedCount = actions.count
    build.sendActions(for: .touchUpInside)
    assert(actions.count == releasedCount, "A stale release must not start a new action")
    assert(build.accessibilityActivate())
    assert(actions.suffix(2).map(\.1) == [true, false])
    build.sendActions(for: .touchDown)
    button(.more).sendActions(for: .touchUpInside)
    let openingTools = actions.suffix(2)
    assert(openingTools.first!.0 == .build && !openingTools.first!.1 && openingTools.last!.0 == .more && !visible(build))
    assert(visible(groups) && all.filter { $0.accessibilityIdentifier?.hasPrefix("touch-") == true && visible($0) }.count == 6)
    if !pad.frame.intersects(groups.superview!.superview!.superview!.frame) { assert(visible(pad)) }
    groups.selectedSegmentIndex = 1
    groups.sendActions(for: .valueChanged)
    controls.layoutIfNeeded()
    assert(!all.contains { $0.accessibilityIdentifier == "touch-keyboard" && visible($0) },
        "Keyboard belongs only in the App tab")
    let drop = button(.drop)
    assert(drop.bounds.width >= 44 && drop.bounds.height >= 44)
    let beforeDrop = actions.count
    drop.sendActions(for: .touchDown)
    assert(actions.count == beforeDrop + 1 && actions.last!.0 == .drop && actions.last!.1)
    assert(controls.precision && controls.targetAction == nil && visible(groups),
        "Tools must stay open so Drop one can stay held")
    drop.sendActions(for: .touchDown)
    assert(actions.count == beforeDrop + 1, "Holding Drop one must keep a single key press active")
    drop.sendActions(for: .touchUpInside)
    assert(actions.count == beforeDrop + 2 && actions.last!.0 == .drop && !actions.last!.1)
    for release in [UIControl.Event.touchUpOutside, .touchCancel] {
        drop.sendActions(for: .touchDown)
        drop.sendActions(for: release)
        assert(actions.last!.0 == .drop && !actions.last!.1, "Lifting outside or cancelling must stop dropping")
    }
    drop.sendActions(for: .touchDown)
    groups.selectedSegmentIndex = 0
    groups.sendActions(for: .valueChanged)
    assert(actions.last!.0 == .drop && !actions.last!.1, "Changing tool groups must stop dropping")
    groups.selectedSegmentIndex = 1
    groups.sendActions(for: .valueChanged)
    drop.sendActions(for: .touchDown)
    controls.reset()
    assert(actions.last!.0 == .drop && !actions.last!.1, "Suspension must stop dropping")
    button(.more).sendActions(for: .touchUpInside)
    button(.transferStack).sendActions(for: .touchUpInside)
    assert(!controls.precision && !visible(groups) && controls.targetAction == .transferStack)
    assert(cancelTransfer.currentTitle == "Move stack\nTap item or cancel" && cancelTransfer.accessibilityLabel == "Cancel Move stack")
    assert(visible(padToggle) && !padToggle.isSelected && visible(cancelTransfer))
    assert(!padToggle.frame.intersects(cancelTransfer.frame), "The Pad toggle and transfer prompt must stay separate")
    controls.clearTargetAction()
    assert(controls.targetAction == nil && !padToggle.isSelected && !visible(cancelTransfer))
    button(.more).sendActions(for: .touchUpInside)
    button(.transferAll).sendActions(for: .touchUpInside)
    assert(controls.targetAction == .transferAll)
    cancelTransfer.sendActions(for: .touchUpInside)
    assert(controls.targetAction == nil && !controls.precision, "Cancel must clear the target without switching modes")
    button(.inventory).sendActions(for: .touchUpInside)
    assert(!controls.precision && !visible(build), "Items must keep Pad off")
    button(.more).sendActions(for: .touchUpInside)
    button(.transferAll).sendActions(for: .touchUpInside)
    padToggle.sendActions(for: .touchUpInside)
    assert(controls.targetAction == nil && !visible(cancelTransfer), "Changing modes must cancel the pending transfer")
    for _ in 0..<2 {
        button(.inventory).sendActions(for: .touchUpInside)
        assert(controls.precision && visible(build), "Opening or closing Items must keep Pad on")
        assert(actions.last!.0 == .inventory && actions.last!.1)
    }
    build.sendActions(for: .touchDown)
    controls.reset()
    assert(actions.last!.0 == .build && !actions.last!.1)
    button(.more).sendActions(for: .touchUpInside)
    button(.transferAll).sendActions(for: .touchUpInside)
    controls.reset()
    assert(controls.targetAction == nil, "Suspension must clear pending actions")
    var guideOpened = false
    var controlsHidden = false
    controls.onHelp = { guideOpened = true }
    controls.onHide = { controlsHidden = true }
    for action in [FactorioTouchAction.keyboard, .guide, .hideControls] {
        button(.more).sendActions(for: .touchUpInside)
        groups.selectedSegmentIndex = 3
        groups.sendActions(for: .valueChanged)
        controls.layoutIfNeeded()
        let utilities = all.filter { $0.accessibilityIdentifier?.hasPrefix("touch-") == true && visible($0) }
        assert(utilities.count == 3 && utilities.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })
        assert(groups.bounds.width / CGFloat(groups.numberOfSegments) >= 44)
        assert(groups.superview!.superview!.superview!.bounds.height == 128, "App controls must fit in a single row")
        button(action).sendActions(for: .touchUpInside)
        assert(!visible(groups), "App actions must dismiss Tools")
        if action == .keyboard { assert(actions.last!.0 == .keyboard && actions.last!.1) }
    }
    assert(guideOpened && controlsHidden, "Guide and Hide must remain accessible in Tools")
    controls.onHelp = nil
    controls.onHide = nil
    controls.onAction = nil
    controls.onAim = nil
    controls.onMovement = nil
}

private func testCustomControls() {
    let controls = FactorioTouchControlsView(frame: CGRect(x: 0, y: 0, width: 1133, height: 744))
    var profile = TouchProfile()
    let tab = TouchTab(name: "Combat")
    profile.tabs.append(tab)
    let shortcut = TouchShortcut(name: "Radar", code: 61, modifiers: 65, hold: true)
    let item = TouchItem(action: .rotate, location: .tab(tab.id), shortcut: shortcut)
    profile.items.append(item)
    profile.put(TouchItem(action: .more, location: .direct, opens: tab.id), in: .direct, bounds: controls.bounds)
    for _ in 0..<8 { profile.items.append(TouchItem(action: .mine, location: .tab(tab.id))) }
    controls.apply(profile)
    controls.layoutIfNeeded()
    func button(_ name: String) -> UIButton {
        descendants(controls).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == name && visible($0) }!
    }
    var received: [Bool] = []
    controls.onShortcut = { id, binding, down in
        assert(id == item.id && binding == shortcut)
        received.append(down)
    }
    button("Combat").sendActions(for: .touchUpInside)
    controls.layoutIfNeeded()
    let radar = button("Radar")
    assert((radar.superview as! UIScrollView).contentSize.height > radar.superview!.bounds.height)
    radar.sendActions(for: .touchDown)
    var editing: Bool?
    controls.onEdit = { editing = $0 }
    button("Customize touch controls").sendActions(for: .touchUpInside)
    assert(editing == false && received == [true, false])
    radar.sendActions(for: .touchCancel)
    assert(received.count == 2)

    let craft = TouchCatalog.byID["craft-5"]!.shortcut(icon: "wrench.fill", bindings: [:])
    profile.put(TouchItem(action: .rotate, location: .direct, shortcut: craft), in: .direct, bounds: controls.bounds)
    controls.apply(profile)
    controls.layoutIfNeeded()
    button("Craft 5").sendActions(for: .touchUpInside)
    assert(controls.targetShortcut == craft && controls.targetShortcut?.mouseButton == 3)
    controls.reset()
    assert(controls.targetShortcut == nil)
    for group in TouchCatalog.groups {
        assert(UIImage(systemName: group.icon) != nil, "Missing symbol for \(group.name)")
    }
}

private final class PreviewController: UIViewController {
    let controls = FactorioTouchControlsView()
    let canvas = UIView()
    private var tested = false
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        canvas.backgroundColor = UIColor(red: 0.16, green: 0.20, blue: 0.18, alpha: 1)
        view.addSubview(canvas)
        canvas.addSubview(controls)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = min(view.bounds.height, view.bounds.width * 0.75)
        canvas.frame = CGRect(x: 0, y: (view.bounds.height - height) / 2, width: view.bounds.width, height: height)
        controls.frame = canvas.bounds
        controls.layoutIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !tested else { return }
        tested = true
        UIView.setAnimationsEnabled(false)
        testKeyboard()
        testControls(controls)
        testCustomControls()
        let all = descendants(controls)
        let mode = all.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "pad-toggle" }!
        if controls.precision != !CommandLine.arguments.contains("--menus") { mode.sendActions(for: .touchUpInside) }
        let groups = all.compactMap { $0 as? UISegmentedControl }.first { $0.accessibilityLabel == "Tool group" }!
        groups.selectedSegmentIndex = CommandLine.arguments.contains("--app") ? 3 : (CommandLine.arguments.contains("--items") ? 1 : 0)
        groups.sendActions(for: .valueChanged)
        if CommandLine.arguments.contains("--tools") {
            all.compactMap { $0 as? UIButton }.first {
                $0.accessibilityIdentifier == "touch-more" && visible($0)
            }!.sendActions(for: .touchUpInside)
        }
        controls.layoutIfNeeded()
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let image = UIGraphicsImageRenderer(bounds: canvas.bounds).image { _ in
            canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
        }
        try! image.pngData()!.write(to: folder.appendingPathComponent("touch-ui-preview.png"))
        if CommandLine.arguments.contains("--editor") {
            let editor = UIHostingController(rootView: TouchEditor(pad: true) { [weak self] in
                self?.dismiss(animated: false)
            })
            editor.modalPresentationStyle = .fullScreen
            present(editor, animated: false)
        }
        let result = folder.appendingPathComponent("touch-ui-passed.txt")
        try! "Native touch interface tests passed.\n".write(to: result, atomically: true, encoding: .utf8)
    }
}

private final class TestSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = PreviewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

@main private final class TestAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ app: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = TestSceneDelegate.self
        return configuration
    }
}
