import AVFAudio
import GameController
import SwiftUI
import UIKit

final class FactorioHostUIView: UIView, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
    var presentationReady = false
    var inputEnabled = true {
        didSet {
            setInputActive(window != nil && UIApplication.shared.applicationState == .active)
            updatePointerLockPreference()
        }
    }
    weak var hostController: FactorioViewController?
    var hasPhysicalMouse: Bool { !mice.isEmpty }
    private var useRawMouse: Bool {
        hasPhysicalMouse && (UIDevice.current.userInterfaceIdiom == .phone
            || window?.windowScene?.pointerLockState?.isLocked == true)
    }
    private var hasPhysicalKeyboard: Bool { GCKeyboard.coalesced != nil }
    private var hasGamepad: Bool { GCController.controllers().contains { $0.extendedGamepad != nil } }
    private static var factorioStarted = false
    private var pendingStartSize: CGSize?
    private var primaryTouch: UITouch?
    private var pressedKeys = Set<Int>()
    private var mouseButtons: UIEvent.ButtonMask = []
    private var mouseButtonSources = FactorioMouseButtonSources()
    private var pointerPosition: CGPoint?
    private var scrollRemainder = CGPoint.zero
    private var mice: [GCMouse] = []
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var inputActive = true
    private var cursorDisplayLink: CADisplayLink?
    private lazy var nativePointerInteraction = UIPointerInteraction(delegate: self)
    private var gameHidesNativePointer = false
    private let controllerCursor = FactorioControllerCursorView(frame: CGRect(x: 0, y: 0, width: 18, height: 23))
    private let onScreenKeyboard = FactorioOnScreenKeyboardView()
    private let keyboardButton = FactorioTouchOnlyButton(type: .system)
    private let touchControls = FactorioTouchControlsView()
    private let touchControlsButton = FactorioTouchOnlyButton(type: .system)
    private var lastAimPoint: CGPoint?
    private var heldBindings: [UUID: TouchShortcut] = [:]
    private var heldActionCodes = Set<Int32>()
    private var touchKeys = Set<Int32>()
    private var touchMovement = Set<Int32>()
    private var touchActions = Set<FactorioTouchAction>()
    private var directTouchModifiers: UInt16 = 0
    private var directTouchButton: UInt8?
    private var legacyTouchHeld = false
    private var pinchScale: CGFloat = 1
    private var touchViewportSize = CGSize.zero

    override class var layerClass: AnyClass { FactorioMetalLayer.self }
    override var canBecomeFirstResponder: Bool { true }

    override init(frame: CGRect) {
        FactorioLoader.logMessage("Creating the game view")
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        isMultipleTouchEnabled = true
        onScreenKeyboard.isHidden = true
        onScreenKeyboard.onClose = { [weak self] in
            self?.onScreenKeyboard.isHidden = true
            self?.updateKeyboardButton()
            self?.keyboardButton.accessibilityLabel = "Show keyboard"
        }
        addSubview(controllerCursor)
        touchControls.isHidden = true
        touchControls.onAction = { [weak self] in self?.touchAction($0, pressed: $1) }
        touchControls.onMovement = { [weak self] in self?.touchMovementChanged($0) }
        touchControls.onModeChange = { [weak self] in self?.cancelGameTouch() }
        touchControls.onAim = { [weak self] delta in
            guard let self, self.inputActive, !self.touchControls.isHidden, self.touchControls.precision else { return }
            let origin = self.pointerPosition ?? FactorioControllerBridgeGetCursorPosition()
            self.movePointer(to: CGPoint(x: origin.x + delta.x, y: origin.y + delta.y))
        }
        touchControls.onHide = { [weak self] in self?.toggleTouchControls() }
        touchControls.onEdit = { pad in
            NotificationCenter.default.post(name: .editTouchLayout, object: pad)
        }
        touchControls.onShortcut = { [weak self] in self?.touchShortcut($0, $1, pressed: $2) }
        touchControls.onHelp = { [weak self] in self?.requestControls() }
        addSubview(touchControls)
        addSubview(onScreenKeyboard)
        keyboardButton.setImage(UIImage(systemName: "keyboard"), for: .normal)
        keyboardButton.tintColor = .white
        keyboardButton.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        keyboardButton.layer.cornerRadius = 22
        keyboardButton.accessibilityLabel = "Show keyboard"
        keyboardButton.accessibilityHint = "Touch and hold for controls."
        keyboardButton.accessibilityCustomActions = [UIAccessibilityCustomAction(
            name: "Show controls", target: self, selector: #selector(showControlsWithAccessibility))]
        keyboardButton.addTarget(self, action: #selector(toggleKeyboard), for: .touchUpInside)
        let controlsPress = UILongPressGestureRecognizer(target: self, action: #selector(showControls))
        controlsPress.minimumPressDuration = 0.5
        keyboardButton.addGestureRecognizer(controlsPress)
        addSubview(keyboardButton)
        touchControlsButton.setImage(UIImage(systemName: "hand.tap"), for: .normal)
        touchControlsButton.tintColor = .white
        touchControlsButton.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        touchControlsButton.layer.cornerRadius = 12
        touchControlsButton.addTarget(self, action: #selector(toggleTouchControls), for: .touchUpInside)
        addSubview(touchControlsButton)
        updateKeyboardButton()

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(pointerHovered))
        addGestureRecognizer(hover)
        addInteraction(nativePointerInteraction)
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(pointerScrolled))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        scroll.cancelsTouchesInView = false
        addGestureRecognizer(scroll)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(touchPinched))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.setInputActive(false) })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.setInputActive(true)
                if Self.factorioStarted { self?.configureAudioSession() }
            })
        lifecycleObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] notification in
                guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                    type == AVAudioSession.InterruptionType.ended.rawValue,
                    let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                    AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
                    UIApplication.shared.applicationState == .active else { return }
                self?.configureAudioSession()
            })
        lifecycleObservers.append(center.addObserver(forName: NSNotification.Name.GCMouseDidConnect,
            object: nil, queue: .main) { [weak self] notification in
            if let mouse = notification.object as? GCMouse { self?.installMouse(mouse) }
        })
        lifecycleObservers.append(center.addObserver(forName: NSNotification.Name.GCMouseDidDisconnect,
            object: nil, queue: .main) { [weak self] notification in
            guard let self, let mouse = notification.object as? GCMouse,
                self.mice.contains(where: { $0 === mouse }) else { return }
            let buttons = self.mouseButtonSources.remove(ObjectIdentifier(mouse))
            self.mice.removeAll { $0 === mouse }
            if self.mice.isEmpty {
                self.releaseMouseInput()
            } else if self.useRawMouse {
                self.updateMouseButtons(UIEvent.ButtonMask(rawValue: buttons),
                    at: self.pointerPosition ?? FactorioControllerBridgeGetCursorPosition())
            }
            self.updatePointerLockPreference()
            self.updateTouchControls()
            for replacement in GCMouse.mice() { self.installMouse(replacement) }
        })
        lifecycleObservers.append(center.addObserver(forName: UIPointerLockState.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in self?.releaseMouseInput() })
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect,
            .GCControllerDidConnect, .GCControllerDidDisconnect] {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] notification in
                guard let self else { return }
                if notification.name == .GCControllerDidDisconnect && !self.hasGamepad {
                    UserDefaults.standard.removeObject(forKey: "FactorioTouchControls")
                }
                self.updateKeyboardButton()
            })
        }
        for mouse in GCMouse.mice() { installMouse(mouse) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        for observer in lifecycleObservers { NotificationCenter.default.removeObserver(observer) }
    }

    func detach() {
        cursorDisplayLink?.invalidate()
        cursorDisplayLink = nil
        if !Self.factorioStarted { pendingStartSize = nil; presentationReady = false }
        setInputActive(false)
    }

    private func setInputActive(_ applicationActive: Bool) {
        let active = applicationActive && inputEnabled
        if active && !inputActive { touchControls.apply(TouchPresets.load().current) }
        inputActive = active
        nativePointerInteraction.isEnabled = active
        if !active { gameHidesNativePointer = false }
        nativePointerInteraction.invalidate()
        cancelGameTouch()
        cursorDisplayLink?.isPaused = !applicationActive
        FactorioControllerBridgeSetActive(active)
        if !active {
            releaseTouchInput()
            releasePhysicalInput()
            onScreenKeyboard.reset()
        } else if window != nil {
            becomeFirstResponder()
        }
        FactorioInputSetActive(active)
        updateTouchControls()
        // Keep the game rendering under help sheets. Suspend only for app lifecycle events.
        FactorioMetalLayer.setApplicationActive(applicationActive)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { detach(); return }
        FactorioLoader.logMessage("Attaching the game view to the window")
        FactorioMetalHost.setHostView(self)
        if cursorDisplayLink == nil {
            let displayLink = CADisplayLink(target: self, selector: #selector(updateControllerCursor))
            displayLink.add(to: .main, forMode: .common)
            cursorDisplayLink = displayLink
        }
        setInputActive(UIApplication.shared.applicationState == .active)
        updatePointerLockPreference()
        // Startup waits for a nonzero layout instead of assuming an iPad model.
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
        if touchViewportSize != bounds.size {
            cancelGameTouch()
            releaseTouchInput()
            touchViewportSize = bounds.size
        }
        FactorioMetalHost.setHostView(self)
        touchControls.frame = bounds
        let keyboardHeight = min(280, bounds.height)
        onScreenKeyboard.frame = CGRect(x: 0, y: bounds.maxY - keyboardHeight,
            width: bounds.width, height: keyboardHeight)

        if !Self.factorioStarted && presentationReady {
            let candidate = bounds.size
            if pendingStartSize != candidate {
                pendingStartSize = candidate
                FactorioLoader.logMessage(
                    "Game view candidate: \(Int(candidate.width))x\(Int(candidate.height))"
                )
                DispatchQueue.main.async { [weak self] in
                    self?.startFactorioIfLayoutStable(candidate)
                }
            }
        }
        keyboardButton.frame = FactorioTouchLayout.keyboardFrame(in: bounds)
        touchControlsButton.frame = FactorioTouchLayout.touchToggleFrame(in: bounds)
        FactorioControllerBridgeSetViewportSize(bounds.width, bounds.height)
        if !touchControls.isHidden && pointerPosition == nil { movePointer(to: CGPoint(x: bounds.midX, y: bounds.midY)) }
        FactorioTouchUpdateWindowSize()
    }

    private func startFactorioIfLayoutStable(_ expectedSize: CGSize) {
        guard !Self.factorioStarted, presentationReady, window != nil,
            abs(bounds.width - expectedSize.width) < 0.5,
            abs(bounds.height - expectedSize.height) < 0.5 else {
                pendingStartSize = nil
                return
            }

        let scene = window?.windowScene
        let screen = scene?.screen
        let windowSize = window?.bounds.size ?? .zero
        let screenSize = screen?.bounds.size ?? .zero
        let nativeSize = screen?.nativeBounds.size ?? .zero
        let orientation = scene?.interfaceOrientation.rawValue ?? 0
        FactorioLoader.logMessage(
            "Stable game view: \(Int(bounds.width))x\(Int(bounds.height)); " +
            "window: \(Int(windowSize.width))x\(Int(windowSize.height)); " +
            "screen: \(Int(screenSize.width))x\(Int(screenSize.height)); " +
            "native: \(Int(nativeSize.width))x\(Int(nativeSize.height)); " +
            "orientation: \(orientation)"
        )

        pendingStartSize = nil
        Self.factorioStarted = true
        configureAudioSession()
        FactorioLoader.start(withWindowSize: bounds.size)
        updatePointerLockPreference()
        updateTouchControls()
        setNeedsLayout()
    }

    @objc private func updateControllerCursor() {
        // SDL can create or refocus its window while an app screen is open.
        FactorioInputSetActive(inputActive)
        // Follow the game's cursor state only in native mode. Never change SDL input mode.
        let hidesNativePointer = inputActive && FactorioLoader.usesNativeController
            && FactorioMouseCursorVisibility() == 0
        if gameHidesNativePointer != hidesNativePointer {
            gameHidesNativePointer = hidesNativePointer
            nativePointerInteraction.invalidate()
        }
        controllerCursor.isHidden = !inputActive || (!(hasPhysicalMouse && useRawMouse)
            && (FactorioLoader.usesNativeController || !hasGamepad) && (touchControls.isHidden || !touchControls.precision))
        controllerCursor.frame.origin = FactorioControllerBridgeGetCursorPosition()
    }

    func pointerInteraction(_ interaction: UIPointerInteraction,
        regionFor request: UIPointerRegionRequest,
        defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        guard inputActive else { return nil }
        // Visibility changes are confined to this view, never the iPad or other display.
        return UIPointerRegion(rect: bounds, identifier: nil)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion) -> UIPointerStyle? {
        return inputActive && gameHidesNativePointer ? .hidden() : nil
    }

    @objc private func toggleKeyboard() {
        guard !hasPhysicalKeyboard || hasGamepad else { return }
        onScreenKeyboard.isHidden.toggle()
        updateKeyboardButton()
        keyboardButton.accessibilityLabel = onScreenKeyboard.isHidden ? "Show keyboard" : "Hide keyboard"
    }

    private func updateKeyboardButton() {
        if hasPhysicalKeyboard && !hasGamepad {
            onScreenKeyboard.isHidden = true
            onScreenKeyboard.reset()
        }
        updateTouchControls()
    }

    @objc private func toggleTouchControls() {
        guard !FactorioLoader.usesNativeController && !hasGamepad else { return }
        UserDefaults.standard.set(touchControls.isHidden, forKey: "FactorioTouchControls")
        updateTouchControls()
    }

    private func updateTouchControls() {
        let wanted = (UserDefaults.standard.object(forKey: "FactorioTouchControls") as? Bool)
            ?? (!hasGamepad && !hasPhysicalKeyboard && !hasPhysicalMouse)
        let hidden = !wanted || hasGamepad || !inputActive || !onScreenKeyboard.isHidden || FactorioLoader.usesNativeController
        if touchControls.isHidden != hidden {
            cancelGameTouch()
            releaseTouchInput()
            touchControls.isHidden = hidden
            if !hidden && pointerPosition == nil && bounds.width > 0 {
                movePointer(to: CGPoint(x: bounds.midX, y: bounds.midY))
            }
        }
        touchControlsButton.isHidden = !inputActive || !onScreenKeyboard.isHidden || !hidden || hasGamepad || FactorioLoader.usesNativeController
        keyboardButton.isHidden = (hasPhysicalKeyboard && !hasGamepad) || !onScreenKeyboard.isHidden || !hidden
        touchControlsButton.accessibilityLabel = hidden ? "Show touch controls" : "Hide touch controls"
        touchControlsButton.tintColor = hidden ? .white : .systemOrange
    }

    private func setTouchKey(_ code: Int32, pressed: Bool, symbol: Int32 = 0) {
        if pressed {
            if touchKeys.insert(code).inserted { FactorioKeyboardTouchKeyDown(code, symbol) }
        } else if touchKeys.remove(code) != nil { FactorioKeyboardTouchKeyUp(code, symbol) }
    }

    // A movement key, a built-in hold and a custom button can own the same key.
    private func keyHeld(_ code: Int32) -> Bool {
        touchMovement.contains(code) || heldActionCodes.contains(code) || heldBindings.values.contains { $0.code == code }
    }

    private func touchShortcut(_ id: UUID, _ shortcut: TouchShortcut, pressed: Bool) {
        guard inputActive || !pressed else { return }
        FactorioInputPerform {
            guard shortcut.code != 0 else { return }
            if pressed {
                if shortcut.hold { self.heldBindings[id] = shortcut }
                self.setTouchModifiers(self.directTouchModifiers | shortcut.modifiers | shortcut.modifierKey)
                if shortcut.wheel != 0 {
                    FactorioMouseWheel(0, shortcut.wheel)
                } else if let button = shortcut.mouseButton {
                    self.updateTouchMouseButtons(tapping: button)
                } else if shortcut.modifierKey == 0 {
                    self.setTouchKey(shortcut.code, pressed: true, symbol: shortcut.key.symbol)
                }
                if shortcut.hold { return }
            } else {
                self.heldBindings[id] = nil
            }
            if shortcut.mouseButton != nil {
                self.updateTouchMouseButtons()
            } else if shortcut.code > 0 && shortcut.modifierKey == 0 && !self.keyHeld(shortcut.code) {
                self.setTouchKey(shortcut.code, pressed: false, symbol: shortcut.key.symbol)
            }
            self.setTouchModifiers(self.directTouchModifiers)
        }
    }

    private func touchMovementChanged(_ keys: Set<Int32>) {
        guard inputActive || keys.isEmpty else { return }
        FactorioInputPerform {
            let previous = self.touchMovement
            self.touchMovement = keys
            for code in previous.subtracting(keys) where !self.keyHeld(code) { self.setTouchKey(code, pressed: false) }
            for code in keys.subtracting(previous) { self.setTouchKey(code, pressed: true) }
        }
    }

    private func setTouchModifiers(_ base: UInt16) {
        let modifiers = heldBindings.values.reduce(base) { $0 | $1.modifiers | $1.modifierKey }
        FactorioKeyboardSetTouchModifierState(modifiers)
        for (mask, code) in [(UInt16(0x0001), Int32(225)), (0x0040, 224), (0x0100, 226), (0x0400, 227)] {
            setTouchKey(code, pressed: modifiers & mask != 0, symbol: 0x40000000 | code)
        }
        FactorioKeyboardSetTouchModifierState(modifiers)
    }

    private func updateTouchMouseButtons(tapping: UInt8? = nil) {
        // This runs under the input lock, so it must not wait for the controller queue.
        let point = pointerPosition ?? CGPoint(x: bounds.midX, y: bounds.midY)
        for button in UInt8(1)...3 {
            let down = button == tapping || button == directTouchButton ||
                (button == 1 && touchActions.contains(.build)) || (button == 3 && touchActions.contains(.mine)) ||
                heldBindings.values.contains { $0.mouseButton == button }
            FactorioTouchMouseButton(button, down, Int32(point.x.rounded()), Int32(point.y.rounded()))
        }
    }

    private func touchAction(_ action: FactorioTouchAction, pressed: Bool) {
        guard inputActive || !pressed else { return }
        FactorioInputPerform {
            if action == .build || action == .mine {
                if pressed { self.touchActions.insert(action) } else { self.touchActions.remove(action) }
                self.updateTouchMouseButtons()
            } else if let key = action.key {
                if action.held {
                    if pressed { self.heldActionCodes.insert(key.code) } else { self.heldActionCodes.remove(key.code) }
                    self.setTouchKey(key.code, pressed: self.keyHeld(key.code), symbol: key.symbol)
                } else if pressed {
                    self.setTouchModifiers(self.directTouchModifiers | key.modifiers)
                    self.setTouchKey(key.code, pressed: true, symbol: key.symbol)
                    if !self.keyHeld(key.code) { self.setTouchKey(key.code, pressed: false, symbol: key.symbol) }
                    self.setTouchModifiers(self.directTouchModifiers)
                }
            } else if pressed && (action == .zoomIn || action == .zoomOut) {
                FactorioMouseWheel(0, action == .zoomIn ? 1 : -1)
            }
        }
        if action == .keyboard && pressed { toggleKeyboard() }
        if action == .more && pressed { cancelGameTouch() }
    }

    private func releaseTouchInput() {
        touchControls.reset()
        FactorioInputPerform {
            self.directTouchButton = nil
            self.heldBindings.removeAll()
            self.heldActionCodes.removeAll()
            self.touchActions.removeAll()
            self.updateTouchMouseButtons()
            self.directTouchModifiers = 0
            self.setTouchModifiers(0)
            for code in Array(self.touchKeys) { self.setTouchKey(code, pressed: false) }
            self.touchMovement.removeAll()
        }
    }

    private func cancelGameTouch() {
        if legacyTouchHeld { FactorioTouchCancel() }
        legacyTouchHeld = false
        primaryTouch = nil
        lastAimPoint = nil
        FactorioInputPerform {
            self.directTouchButton = nil
            self.updateTouchMouseButtons()
            self.directTouchModifiers = 0
            self.setTouchModifiers(0)
        }
        touchControls.clearTargetAction()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        inputActive && !touchControls.isHidden && touchControls.precision && touch.view === self
            && (touch.type == .direct || touch.type == .pencil)
    }

    @objc private func touchPinched(_ gesture: UIPinchGestureRecognizer) {
        guard inputActive, !touchControls.isHidden, touchControls.precision else { return }
        if gesture.state == .began {
            releaseTouchInput()
            cancelGameTouch()
            pinchScale = gesture.scale
        } else if gesture.state == .changed {
            let steps = Int32((log(gesture.scale / pinchScale) / log(1.15)).rounded(.towardZero))
            if steps != 0 {
                FactorioMouseWheel(0, steps)
                pinchScale *= pow(1.15, CGFloat(steps))
            }
        }
    }

    @objc private func showControls(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            keyboardButton.isHighlighted = false
            requestControls()
        case .ended, .cancelled, .failed:
            keyboardButton.isHighlighted = false
        default:
            break
        }
    }

    @objc private func showControlsWithAccessibility() -> Bool {
        requestControls()
        return true
    }

    private func requestControls() {
        onScreenKeyboard.isHidden = true
        updateKeyboardButton()
        keyboardButton.accessibilityLabel = "Show keyboard"
        NotificationCenter.default.post(name: .factorioControlsRequested, object: nil)
    }

    private func updateTouch(_ touch: UITouch, send: (CGFloat, CGFloat) -> Void) {
        let point = touch.location(in: self)
        FactorioControllerBridgeSetCursorPosition(point.x, point.y)
        send(point.x, point.y)
    }

    private func physicalModifiers() -> UInt16 {
        let keys = pressedKeys
        return (keys.contains(225) ? 0x0001 : 0) | (keys.contains(229) ? 0x0002 : 0)
            | (keys.contains(224) ? 0x0040 : 0) | (keys.contains(228) ? 0x0080 : 0)
            | (keys.contains(226) ? 0x0100 : 0) | (keys.contains(230) ? 0x0200 : 0)
            | (keys.contains(227) ? 0x0400 : 0) | (keys.contains(231) ? 0x0800 : 0)
    }

    private func releasePhysicalInput() {
        FactorioInputPerform {
            for key in self.pressedKeys { FactorioKeyboardPhysicalKeyUp(Int32(key), 0) }
            self.pressedKeys.removeAll()
            FactorioKeyboardSetPhysicalModifierState(0)
        }
        releaseMouseInput()
    }

    private func releaseMouseInput() {
        mouseButtonSources.removeAll()
        if !mouseButtons.isEmpty {
            updateMouseButtons([], at: pointerPosition ?? FactorioControllerBridgeGetCursorPosition())
        }
        pointerPosition = nil
        scrollRemainder = .zero
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard inputActive else { super.pressesBegan(presses, with: event); return }
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, (4...231).contains(Int(key.keyCode.rawValue)) else {
                unhandled.insert(press)
                continue
            }
            // UIKit HID usage values match SDL scancodes for standard keyboard keys.
            let code = Int(key.keyCode.rawValue)
            FactorioInputPerform {
                if self.pressedKeys.insert(code).inserted {
                    FactorioKeyboardSetPhysicalModifierState(self.physicalModifiers())
                    FactorioKeyboardPhysicalKeyDown(Int32(code), 0)
                } else if code == 42 {
                    FactorioKeyboardBackspace()
                }
                if !key.modifierFlags.contains(.command) && !key.modifierFlags.contains(.control)
                    && !key.characters.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    FactorioKeyboardInsertText(key.characters)
                }
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = endPresses(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = endPresses(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func endPresses(_ presses: Set<UIPress>) -> Set<UIPress> {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key else { unhandled.insert(press); continue }
            let code = Int(key.keyCode.rawValue)
            guard pressedKeys.contains(code) else { unhandled.insert(press); continue }
            FactorioInputPerform {
                FactorioKeyboardPhysicalKeyUp(Int32(code), 0)
                self.pressedKeys.remove(code)
                FactorioKeyboardSetPhysicalModifierState(self.physicalModifiers())
            }
        }
        return unhandled
    }

    private func movePointer(to point: CGPoint) {
        let point = CGPoint(x: min(max(point.x, 0), max(bounds.width - 1, 0)),
            y: min(max(point.y, 0), max(bounds.height - 1, 0)))
        let old = pointerPosition ?? point
        pointerPosition = point
        FactorioControllerBridgeSetCursorPosition(point.x, point.y)
        FactorioMouseMove(Int32(point.x.rounded()), Int32(point.y.rounded()),
            Int32(point.x.rounded() - old.x.rounded()), Int32(point.y.rounded() - old.y.rounded()))
    }

    private func updateMouseButtons(_ buttons: UIEvent.ButtonMask, at point: CGPoint) {
        for (mask, button) in [(UIEvent.ButtonMask.primary, UInt8(1)), (.secondary, 3), (.button(3), 2)] {
            if mouseButtons.contains(mask) != buttons.contains(mask) {
                FactorioMouseButton(button, buttons.contains(mask), Int32(point.x.rounded()), Int32(point.y.rounded()))
            }
        }
        mouseButtons = buttons
    }

    private func pointerEvent(_ touch: UITouch, buttons: UIEvent.ButtonMask) {
        let point = touch.location(in: self)
        FactorioInputPerform {
            self.movePointer(to: point)
            self.updateMouseButtons(buttons, at: point)
        }
    }

    private func installMouse(_ mouse: GCMouse) {
        guard !mice.contains(where: { $0 === mouse }), let input = mouse.mouseInput else { return }
        let device = ObjectIdentifier(mouse)
        mice.append(mouse)
        updateTouchControls()
        updatePointerLockPreference()
        mouse.handlerQueue = .main
        input.mouseMovedHandler = { [weak self] _, dx, dy in
            guard let self, self.inputActive, self.useRawMouse else { return }
            let origin = self.pointerPosition ?? FactorioControllerBridgeGetCursorPosition()
            let speed: CGFloat = 1.0
            self.movePointer(to: CGPoint(x: origin.x + CGFloat(dx) * speed,
                y: origin.y - CGFloat(dy) * speed))
        }
        input.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.mouseButton(.primary, pressed: pressed, from: device)
        }
        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.mouseButton(.secondary, pressed: pressed, from: device)
        }
        input.middleButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.mouseButton(.button(3), pressed: pressed, from: device)
        }
        input.scroll.valueChangedHandler = { [weak self] _, x, y in
            guard let self, self.inputActive, self.useRawMouse else { return }
            self.scrollRemainder.x += CGFloat(x)
            self.scrollRemainder.y += CGFloat(y)
            let stepsX = Int32(self.scrollRemainder.x.rounded(.towardZero))
            let stepsY = Int32(self.scrollRemainder.y.rounded(.towardZero))
            self.scrollRemainder.x -= CGFloat(stepsX)
            self.scrollRemainder.y -= CGFloat(stepsY)
            if stepsX != 0 || stepsY != 0 { FactorioMouseWheel(stepsX, stepsY) }
        }
    }

    private func mouseButton(_ button: UIEvent.ButtonMask, pressed: Bool, from device: ObjectIdentifier) {
        guard inputActive, useRawMouse, mice.contains(where: { ObjectIdentifier($0) == device }) else { return }
        let point = pointerPosition ?? FactorioControllerBridgeGetCursorPosition()
        let buttons = mouseButtonSources.set(button.rawValue, pressed: pressed, for: device)
        updateMouseButtons(UIEvent.ButtonMask(rawValue: buttons), at: point)
    }

    private func updatePointerLockPreference() {
        (window?.rootViewController ?? hostController)?.setNeedsUpdateOfPrefersPointerLocked()
    }

    @objc private func pointerHovered(_ gesture: UIHoverGestureRecognizer) {
        guard inputActive, !useRawMouse,
            gesture.state == .began || gesture.state == .changed else { return }
        movePointer(to: gesture.location(in: self))
    }

    @objc private func pointerScrolled(_ gesture: UIPanGestureRecognizer) {
        guard inputActive, !useRawMouse,
            gesture.state == .began || gesture.state == .changed else { return }
        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        scrollRemainder.x += delta.x / 20
        scrollRemainder.y -= delta.y / 20
        let x = Int32(scrollRemainder.x.rounded(.towardZero))
        let y = Int32(scrollRemainder.y.rounded(.towardZero))
        scrollRemainder.x -= CGFloat(x)
        scrollRemainder.y -= CGFloat(y)
        if x != 0 || y != 0 { FactorioMouseWheel(x, y) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if let pointer = touches.first(where: { $0.type == .indirectPointer }) {
            if inputActive && !useRawMouse { pointerEvent(pointer, buttons: event?.buttonMask ?? .primary) }
            return
        }
        guard inputActive, primaryTouch == nil, let touch = touches.first else { return }
        primaryTouch = touch
        if !touchControls.isHidden {
            lastAimPoint = touch.location(in: self)
            if !touchControls.precision {
                movePointer(to: touch.location(in: self))
                FactorioInputPerform {
                    self.directTouchModifiers = self.touchControls.targetShortcut?.modifiers ?? self.touchControls.targetAction?.targetModifiers ?? 0
                    self.setTouchModifiers(self.directTouchModifiers)
                    self.directTouchButton = self.touchControls.targetShortcut?.mouseButton ?? 1
                    self.updateTouchMouseButtons()
                }
            }
        } else {
            legacyTouchHeld = true
            updateTouch(touch, send: FactorioTouchBegin)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        if let pointer = touches.first(where: { $0.type == .indirectPointer }) {
            if inputActive && !useRawMouse { pointerEvent(pointer, buttons: event?.buttonMask ?? mouseButtons) }
            return
        }
        guard inputActive, let primaryTouch, touches.contains(primaryTouch) else { return }
        // A transfer targets one stack even if the finger drifts before release.
        if directTouchModifiers != 0 { return }
        for touch in event?.coalescedTouches(for: primaryTouch) ?? [primaryTouch] {
            if !touchControls.isHidden {
                let point = touch.location(in: self)
                if touchControls.precision, let previous = lastAimPoint {
                    let origin = pointerPosition ?? FactorioControllerBridgeGetCursorPosition()
                    movePointer(to: CGPoint(x: origin.x + point.x - previous.x, y: origin.y + point.y - previous.y))
                } else { movePointer(to: point) }
                lastAimPoint = point
            } else { updateTouch(touch, send: FactorioTouchMove) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if let pointer = touches.first(where: { $0.type == .indirectPointer }) {
            if inputActive && !useRawMouse { pointerEvent(pointer, buttons: []) }
            return
        }
        guard inputActive, let primaryTouch, touches.contains(primaryTouch) else { return }
        if !touchControls.isHidden {
            if !touchControls.precision && directTouchModifiers == 0 { movePointer(to: primaryTouch.location(in: self)) }
            FactorioInputPerform {
                self.directTouchButton = nil
                self.updateTouchMouseButtons()
                self.directTouchModifiers = 0
                self.setTouchModifiers(0)
            }
            touchControls.clearTargetAction()
            lastAimPoint = nil
        } else {
            updateTouch(primaryTouch, send: FactorioTouchEnd)
            legacyTouchHeld = false
        }
        self.primaryTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if touches.contains(where: { $0.type == .indirectPointer }) {
            if !useRawMouse, let point = pointerPosition { updateMouseButtons([], at: point) }
            return
        }
        guard let primaryTouch, touches.contains(primaryTouch) else { return }
        cancelGameTouch()
    }

    private func configureAudioSession() {
        FactorioLoader.logMessage("Configuring audio")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            FactorioLoader.logMessage("Audio is ready")
        } catch { FactorioLoader.logMessage("Audio session failed: \(error.localizedDescription)") }
    }
}

final class FactorioViewController: UIViewController {
    let gameView = FactorioHostUIView(frame: .zero)
    private var hasAppeared = false
    private var lastStartupGeometry: String?
    private var lastPointerLockScreen: UIScreen?
    private var lockObservers: [NSObjectProtocol] = []

    override var prefersPointerLocked: Bool {
        guard gameView.inputEnabled && gameView.hasPhysicalMouse else { return false }
        // Preserve the original capture behavior for iPhone and emulated input.
        guard UIDevice.current.userInterfaceIdiom == .pad && FactorioLoader.usesNativeController
        else { return true }
        // One rule for native iPad gameplay, regardless of which display runs Factorio:
        // standalone iPad = captured; external display attached = system cursor.
        return !UIScreen.screens.contains(where: { $0 !== UIScreen.main })
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        for name in [UIScreen.didConnectNotification, UIScreen.didDisconnectNotification] {
            lockObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.setNeedsUpdateOfPrefersPointerLocked()
                self.view.window?.rootViewController?.setNeedsUpdateOfPrefersPointerLocked()
            })
        }
    }

    deinit {
        for observer in lockObservers { NotificationCenter.default.removeObserver(observer) }
    }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.bottom, .right] }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .black
        gameView.hostController = self
        view.addSubview(gameView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let root = view.window?.rootViewController as? FactorioRootController {
            root.gameController = self
            root.setNeedsUpdateOfPrefersPointerLocked()
        }
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setNeedsUpdateOfPrefersPointerLocked()
        hasAppeared = true
        view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { error in
            FactorioLoader.logMessage("Landscape geometry request failed: \(error.localizedDescription)")
        }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Keep the game landscape-shaped, with black bars outside the game viewport.
        let height = min(view.bounds.height, view.bounds.width * 0.75)
        gameView.frame = CGRect(x: 0, y: (view.bounds.height - height) / 2,
            width: view.bounds.width, height: height)

        guard let scene = view.window?.windowScene else { return }
        if lastPointerLockScreen !== scene.screen {
            lastPointerLockScreen = scene.screen
            (view.window?.rootViewController ?? self).setNeedsUpdateOfPrefersPointerLocked()
        }
        let viewSize = view.bounds.size
        let screenSize = scene.screen.bounds.size
        // A tall window on a landscape display still has a valid game viewport.
        let ready = hasAppeared

        let geometry = "controller=\(Int(viewSize.width))x\(Int(viewSize.height)); " +
            "screen=\(Int(screenSize.width))x\(Int(screenSize.height)); " +
            "orientation=\(scene.interfaceOrientation.rawValue); ready=\(ready)"
        if geometry != lastStartupGeometry {
            lastStartupGeometry = geometry
            FactorioLoader.logMessage("Startup geometry: \(geometry)")
        }

        if gameView.presentationReady != ready {
            gameView.presentationReady = ready
            if ready { gameView.setNeedsLayout() }
        }
    }
}

struct FactorioMetalView: UIViewControllerRepresentable {
    var inputEnabled = true
    func makeUIViewController(context: Context) -> FactorioViewController { FactorioViewController() }
    func updateUIViewController(_ controller: FactorioViewController, context: Context) {
        if controller.gameView.inputEnabled != inputEnabled {
            controller.gameView.inputEnabled = inputEnabled
        }
    }
    static func dismantleUIViewController(_ controller: FactorioViewController, coordinator: ()) {
        controller.gameView.detach()
    }
}
