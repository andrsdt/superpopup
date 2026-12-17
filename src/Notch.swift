import SwiftUI
import AppKit

// Proof of concept: the popup grows out of the MacBook notch, the way the Dynamic Island grows on iPhone.
// SUPERPOPUP_STYLE=card brings back the floating card.

/// Which look a new popup opens in: the last one used, unless SUPERPOPUP_STYLE says card or notch.
var prefersNotch: Bool { (env["SUPERPOPUP_STYLE"] ?? store.string(forKey: "mode") ?? "notch") == "notch" }
private let accent = Color(0xf0875e)            // the logo's orange
private let islandWidth: CGFloat = 440
private let windowSize = NSSize(width: 540, height: 560)   // room for the open island and its shadow
private let earWidth: CGFloat = 46                          // minimized: what shows either side of the notch

/// Minimized or open, shared by the view and the window. Minimized sticks across popups until one is opened again.
final class NotchState: ObservableObject {
    @Published var minimized = store.bool(forKey: "notch.minimized")
    @Published var pending = max(1, pendingCount())
    @Published var leaving = false
    var island = CGSize.zero         // the open island's size, for the morph to and from the card
    var onChange: (Bool) -> Void = { _ in }
    init() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.pending = max(1, pendingCount()) }
    }
    func set(minimized m: Bool) {
        guard m != minimized else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { minimized = m }
        save("notch.minimized", m ? true : nil)
        onChange(m)
    }
}

/// Where the notch is. Screens without one get a small pill that drops from the menu bar instead.
struct NotchGeometry {
    let screen: NSScreen, size: CGSize, real: Bool
    static func find() -> NotchGeometry {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            return .init(screen: s, size: CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top), real: true)
        }
        return .init(screen: s, size: CGSize(width: 190, height: max(NSStatusBar.system.thickness, 24)), real: false)
    }
}

/// The notch outline: flush with the top edge, concave ears at the top corners, round at the bottom.
struct NotchShape: Shape {
    var top: CGFloat, bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + top, y: r.minY + top), control: CGPoint(x: r.minX + top, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + top, y: r.maxY - bottom))
        p.addQuadCurve(to: CGPoint(x: r.minX + top + bottom, y: r.maxY), control: CGPoint(x: r.minX + top, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - top - bottom, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - top, y: r.maxY - bottom), control: CGPoint(x: r.maxX - top, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - top, y: r.minY + top))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - top, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Liquid Glass where the system has it (macOS 26 and later), a quiet fill before that.
struct Pane<S: Shape>: ViewModifier {
    let shape: S, lit: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(.white.opacity(lit ? 0.16 : 0.06)).interactive(), in: shape)
        } else {
            content.background(.white.opacity(lit ? 0.16 : 0.08), in: shape)
        }
    }
}

struct NotchOption: View {
    @ObservedObject var popup: Popup
    let i: Int
    var stretch = false   // in a two-column row: as tall as its neighbour
    @State private var hover = false
    var body: some View {
        let on = popup.toggled.contains(i), shape = Capsule()
        Button { popup.click(i) } label: {
            HStack(spacing: 9) {
                Text("\(i + 1)").font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75)).frame(width: 17, height: 17).background(.white.opacity(0.12), in: Circle())
                Text(popup.ask.options[i]).font(.system(size: 12)).foregroundStyle(.white.opacity(0.94))
                    .multilineTextAlignment(.leading).lineLimit(2)
                Spacer(minLength: 0)
                if popup.ask.multi {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 13))
                        .foregroundStyle(on ? accent : .white.opacity(0.3))
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4.5).frame(maxHeight: stretch ? .infinity : nil).contentShape(shape)
            .modifier(Pane(shape: shape, lit: hover || on))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(i < popup.ask.tips.count ? popup.ask.tips[i] : "")
        .accessibilityLabel("\(i + 1), \(popup.ask.options[i])").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Minimized: the logo left of the notch, a pulsing orange dot and how many are waiting on the right.
struct Ears: View {
    @ObservedObject var state: NotchState
    let notch: NotchGeometry
    var body: some View {
        HStack(spacing: 0) {
            Logo()
            Spacer(minLength: notch.size.width)
            HStack(spacing: 5) {
                Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(accent).symbolEffect(.pulse)
                Text("\(state.pending)").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white).contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 14).frame(width: notch.size.width + 2 * earWidth, height: notch.size.height)
        .animation(.smooth, value: state.pending)
        .accessibilityElement(children: .combine).accessibilityLabel("\(state.pending) waiting on you")
    }
}

/// The minimized island on its own small window, drawn exactly like the open window's folded state,
/// so swapping one window for the other shows nothing.
struct NotchBar: View {
    @ObservedObject var state: NotchState
    let notch: NotchGeometry
    var body: some View {
        Ears(state: state, notch: notch)
            .background(.black).clipShape(NotchShape(top: 6, bottom: 12))
            .contentShape(Rectangle()).onTapGesture { state.set(minimized: false) }
            .help("Claude Code is waiting on you. Click to open.")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
    }
}

struct NotchView: View {
    @ObservedObject var popup: Popup
    @ObservedObject var state: NotchState
    let notch: NotchGeometry
    let maxContent: CGFloat
    var onDetach: () -> Void = {}
    @State private var open = false
    @State private var contentHeight: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shown = open && !popup.closing && !state.leaving
        let expanded = shown && !state.minimized, compact = shown && state.minimized
        content
            .frame(width: islandWidth, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { state.island = $0 }
            .opacity(expanded ? 1 : 0).blur(radius: expanded ? 0 : 10).scaleEffect(expanded ? 1 : 0.86, anchor: .top)
            .allowsHitTesting(expanded)
            .overlay(alignment: .top) { Ears(state: state, notch: notch).opacity(compact ? 1 : 0).blur(radius: compact ? 0 : 6) }
            .frame(width: expanded ? islandWidth : compact ? notch.size.width + 2 * earWidth : notch.size.width,
                   height: expanded ? nil : notch.size.height, alignment: .top)
            .background(.black)
            .contentShape(Rectangle())
            .onTapGesture { if compact { state.set(minimized: false) } }
            .clipShape(NotchShape(top: expanded ? 12 : 6, bottom: expanded ? 24 : 12))
            .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 26, y: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .onAppear {
                focused = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { open = true } }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.9), value: popup.closing)
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: state.leaving)
            .animation(.smooth(duration: 0.3), value: popup.index)
            .onChange(of: popup.index) { focused = true }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
                if ($0.object as? Panel)?.fixed == true { focused = true }   // docked: the card had the field until now
            }
            .onChange(of: state.minimized) { if !state.minimized { focused = true } }
            .help(compact ? "Claude Code is waiting on you. Click to open." : "")
    }

    private var content: some View {
        let ask = popup.ask
        let parts = popup.header.components(separatedBy: " • ")
        return VStack(alignment: .leading, spacing: 8) {
            // The bar beside the notch: the project on the left, the branch on the right, like the island's two sides.
            HStack(spacing: 7) {
                Logo()
                Text(parts[0]).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: notch.real ? notch.size.width + 12 : 12)
                if parts.count > 1 {
                    Text(parts[1]).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Button(action: onDetach) {
                    Image(systemName: "macwindow").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20, height: 20).background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain).focusEffectDisabled().help("Detach into a floating window").accessibilityLabel("Detach")
                Button { state.set(minimized: true) } label: {
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20, height: 20).background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain).focusEffectDisabled().help("Minimize to the notch").accessibilityLabel("Minimize")
            }
            .frame(height: notch.size.height)
            .padding(.horizontal, -10)   // the ears are narrow: use them up to the island's edge

            Group {
                VStack(alignment: .leading, spacing: 9) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            // The title leads the sentence instead of taking a line of its own.
                            (Text(ask.title.isEmpty ? "" : ask.title + "  ").font(.system(size: 12.5, weight: .semibold)).foregroundColor(.white)
                             + Text(ask.body).font(.system(size: 12.5)).foregroundColor(.white.opacity(ask.title.isEmpty ? 0.95 : 0.72)))
                                .lineSpacing(1).textSelection(.enabled)
                            if !ask.code.isEmpty {
                                Text(ask.code).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.88))
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .padding(.top, 3)
                            }
                            if !ask.links.isEmpty {
                                HStack(spacing: 5) {
                                    ForEach(ask.links, id: \.url) { l in
                                        Button { popup.open(l) } label: {
                                            Label(l.label, systemImage: "arrow.up.right").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                                .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 23)
                                                .background(.white.opacity(0.12), in: Capsule())
                                        }
                                        .buttonStyle(.plain).focusEffectDisabled().help(l.url.absoluteString)
                                    }
                                }
                                .padding(.top, 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    }
                    .frame(height: min(contentHeight, maxContent)).scrollDisabled(contentHeight <= maxContent)
                    .scrollIndicators(contentHeight <= maxContent ? .never : .automatic)

                    if !ask.options.isEmpty {
                        // Four or more options (permissions, mostly) go in two columns to keep the island short.
                        if ask.options.count >= 4 {
                            Grid(horizontalSpacing: 4, verticalSpacing: 3) {
                                ForEach(Array(stride(from: 0, to: ask.options.count, by: 2)), id: \.self) { k in
                                    GridRow {
                                        NotchOption(popup: popup, i: k, stretch: true)
                                        if k + 1 < ask.options.count { NotchOption(popup: popup, i: k + 1, stretch: true) } else { Color.clear }
                                    }
                                }
                            }
                        } else {
                            VStack(spacing: 3) { ForEach(ask.options.indices, id: \.self) { NotchOption(popup: popup, i: $0) } }
                        }
                    }
                    if ask.canReply { reply }
                }
                .id(popup.index).transition(.blurReplace)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 26).padding(.bottom, 14)
    }

    private var reply: some View {
        let ready = popup.pending != nil
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("", text: $popup.text, prompt: Text(placeholder).foregroundColor(.white.opacity(0.38)), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 12)).lineLimit(1...3).focused($focused)
                .padding(.vertical, 3)
            Button { popup.send() } label: {
                Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ready ? .white : .white.opacity(0.3))
                    .frame(width: 20, height: 20).background(ready ? accent : .white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain).disabled(!ready).animation(.smooth(duration: 0.2), value: ready)
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 4)
        .modifier(Pane(shape: Capsule(), lit: false))
    }

    private var placeholder: String {
        // The keys live in the placeholder now that there is no hint row. Esc hands it to the terminal.
        if popup.ask.multi { return "Numbers like 1,3, or an answer · esc for Terminal" }
        return popup.ask.options.isEmpty ? "Reply to Claude · esc for Terminal" : "A number or an answer · esc for Terminal"
    }
}

struct NotchWindows {
    let panel: Panel, bar: NSPanel, state: NotchState
    /// The open island, in screen points: centred at the top of its window.
    var island: NSRect {
        let s = state.island, p = panel.frame
        return NSRect(x: p.midX - s.width / 2, y: p.maxY - s.height, width: s.width, height: s.height)
    }
}

/// hidden: laid out and open, but see-through, until the card has morphed into its shape.
func presentNotch(_ popup: Popup, hidden: Bool = false, onDetach: @escaping () -> Void) -> NotchWindows {
    let notch = NotchGeometry.find(), screen = notch.screen
    popup.closeDelay = 0.4   // long enough for the island to fold back into the notch
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.popup = popup; panel.fixed = true
    let state = NotchState()
    #if TESTING
    testNotch = state
    #endif
    let host = NSHostingView(rootView: NotchView(popup: popup, state: state, notch: notch, maxContent: screen.frame.height * 0.18, onDetach: onDetach))
    panel.contentView = host
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)   // over the menu bar
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    panel.title = "Superpopup"
    func frame(_ size: NSSize) -> NSRect {
        NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }
    panel.setFrame(frame(windowSize), display: false)   // never resized, so the island always grows from the notch

    // Minimized, a second small window holds only the ears: the top of the screen stays clickable,
    // and the keyboard goes back to the app in front once the big one is ordered out.
    let bar = NSPanel(contentRect: frame(NSSize(width: notch.size.width + 2 * earWidth + 24, height: notch.size.height + 4)),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    bar.contentView = NSHostingView(rootView: NotchBar(state: state, notch: notch))
    bar.isOpaque = false; bar.backgroundColor = .clear; bar.hasShadow = false
    bar.level = panel.level; bar.hidesOnDeactivate = false; bar.collectionBehavior = panel.collectionBehavior

    func goLive() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !popup.closing && !state.minimized { popup.live = true } } }
    state.onChange = { minimized in
        if minimized {
            popup.live = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {   // once the island has folded down to the ears
                guard state.minimized else { return }
                bar.orderFrontRegardless(); panel.orderOut(nil)        // the bar first, so there is no gap
            }
        } else {
            panel.makeKeyAndOrderFront(nil); goLive()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if !state.minimized { bar.orderOut(nil) } }
        }
    }
    if hidden { state.minimized = false; save("notch.minimized", nil); panel.alphaValue = 0 }   // docking opens it
    if state.minimized { bar.orderFrontRegardless() } else { panel.makeKeyAndOrderFront(nil); goLive() }
    return NotchWindows(panel: panel, bar: bar, state: state)
}

// MARK: - Switching between the floating card and the notch

var presenter: Presenter?

/// Owns whichever look the popup has, and morphs one into the other: the card darkens and is pulled up into
/// the notch, where the island springs out; or the island folds in and the card drops out of the notch.
final class Presenter {
    let popup: Popup
    private(set) var inNotch = prefersNotch
    private var card: Panel?
    private var notch: NotchWindows?
    private let cardCloseDelay: TimeInterval
    private var busy = false

    init(_ popup: Popup) { self.popup = popup; cardCloseDelay = popup.closeDelay }

    var current: Panel { notch?.panel ?? card! }

    func start() {
        if inNotch { notch = presentNotch(popup, onDetach: { [unowned self] in toCard() }) }
        else { card = present(popup, onDock: { [unowned self] in toNotch() }) }
        #if TESTING
        Script.run({ [unowned self] in current }, popup)
        #endif
    }

    // One object, never two: the real card (its glass included) folds up under the notch, or unfolds from it.

    func toNotch() {
        guard !inNotch, !busy, !popup.closing, let card else { return }
        busy = true; inNotch = true; save("mode", "notch"); popup.live = false
        popup.holdLayout = true
        card.ignoresMouseEvents = true
        let n = presentNotch(popup, hidden: true, onDetach: { [unowned self] in toCard() })   // laid out, not yet seen
        notch = n; self.card = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in   // once the island has its size
            let response = fly(from: card, to: n)
            DispatchQueue.main.asyncAfter(deadline: .now() + response * 1.0) {   // the shape is nearly the island
                NSAnimationContext.runAnimationGroup { $0.duration = 0.18; n.panel.animator().alphaValue = 1 }
            }
            // Late: hiding a window while the island springs open freezes that spring for a few frames.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                card.orderOut(nil); flight?.orderOut(nil); flight = nil
                if !n.state.minimized, !n.panel.isKeyWindow { n.panel.makeKeyAndOrderFront(nil) }
                busy = false; popup.holdLayout = false
            }
        }
    }

    private var flight: NSWindow?

    private func fade(_ layer: CALayer?, to v: Float, duration: Double) {
        guard let layer else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = layer.presentation()?.opacity ?? layer.opacity; a.toValue = v; a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.opacity = v; layer.add(a, forKey: "fade")
    }

    /// Docking, from wherever the card is: a pane of the card's own glass and tint takes the card's outline, and
    /// flies and bends into the island's silhouette, darkening to the island's black only as it arrives. The card
    /// fades out under it (its glass blurs the card away). Returns the spring's response.
    private func fly(from card: Panel, to n: NotchWindows) -> Double {
        let start = card.card.offsetBy(dx: card.frame.minX, dy: card.frame.minY), end = n.island
        let frame = start.union(end).insetBy(dx: -2, dy: -2)
        let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true
        w.level = overMenuBar; w.animationBehavior = .none
        w.appearance = NSAppearance(named: .darkAqua)   // the card's glass is the dark one
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size)); root.wantsLayer = true
        let glass = NSVisualEffectView(frame: root.bounds)
        glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        root.addSubview(glass)
        let paint = InkView(frame: root.bounds); root.addSubview(paint)
        let tint = paint.shape, cardTint = NSColor(red: 0x1f / 255, green: 0x1e / 255, blue: 0x1e / 255, alpha: 1).cgColor
        let mask = CAShapeLayer(); root.layer?.mask = mask
        w.contentView = root
        let local = { (r: NSRect) in r.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        let a = blob(local(start), top: 12, convex: true, bottom: 14), b = blob(local(end), top: 12, convex: false, bottom: 24)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mask.path = a; tint.path = a; tint.fillColor = cardTint; tint.opacity = 0.72
        CATransaction.commit()
        // In at nothing, so its glass has drawn once before it shows; then it comes in as the card goes.
        // Under the card, so the card's content dissolves into it rather than being covered.
        // Faded as layers, never as windows: a window below full alpha loses its glass blur.
        root.layer?.opacity = 0; w.orderFrontRegardless(); w.displayIfNeeded(); flight = w
        card.level = overMenuBar; card.orderFrontRegardless()

        let distance = hypot(start.midX - end.midX, start.maxY - end.maxY)
        let response = 0.42 + min(0.16, distance / 5000)   // a little longer from across the screen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {   // after the pane has drawn once in the card's shape
            self.fade(root.layer, to: 1, duration: 0.12)
            self.fade(card.contentView?.layer, to: 0, duration: 0.16)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            mask.path = b; tint.path = b; tint.fillColor = NSColor.black.cgColor; tint.opacity = 1
            // It travels with the card's rounded corners and takes the notch's flare only as it arrives: corners
            // that flare in mid-screen would be horns. A settling curve, no overshoot, like a damped spring.
            let spring = CAKeyframeAnimation(keyPath: "path")
            spring.values = [a, self.blob(local(end), top: 12, convex: true, bottom: 24), b]; spring.keyTimes = [0, 0.82, 1]
            // Leaves slowly, so it is seen to start from the card, then settles in.
            spring.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.45, 0, 0.15, 1), CAMediaTimingFunction(name: .easeOut)]
            spring.duration = response * 1.35
            mask.add(spring, forKey: "fly"); tint.add(spring, forKey: "fly")
            // Glass while it travels; the island's black only as it arrives.
            let dark = CAKeyframeAnimation(keyPath: "opacity")
            dark.values = [0.72, 0.72, 1]; dark.keyTimes = [0, 0.45, 0.8]; dark.duration = spring.duration
            let color = CAKeyframeAnimation(keyPath: "fillColor")
            color.values = [cardTint, cardTint, NSColor.black.cgColor]; color.keyTimes = [0, 0.45, 0.8]; color.duration = spring.duration
            tint.add(dark, forKey: "dark"); tint.add(color, forKey: "color")
            CATransaction.commit()
        }
        return response
    }

    func toCard() {
        guard inNotch, !busy, !popup.closing, let n = notch else { return }
        busy = true; inNotch = false; save("mode", "card"); popup.live = false
        popup.closeDelay = cardCloseDelay
        popup.holdLayout = true; popup.shadows = false
        let c = present(popup, appear: false, top: NotchGeometry.find().screen, onDock: { [unowned self] in toNotch() })
        DispatchQueue.main.async { [self] in   // after SwiftUI's second layout pass, so the card has its final size
            c.fit()
            let island = islandShape(n, in: c), card = outline(c)
            morph(c, from: island, to: island, ink: (1, 1), response: 0, damping: 1)   // the island's silhouette, black,
            c.level = overMenuBar
            c.orderFrontRegardless()                                                    // right under the island
            DispatchQueue.main.async { [self] in
                morph(c, from: island, to: card, ink: (1, 0), response: 0.46, damping: 0.86) { [self] in
                    unmask(c)
                    c.level = .floating
                    popup.shadows = true
                    busy = false; popup.holdLayout = false
                    if !popup.closing && !inNotch { popup.live = true }
                }
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    n.panel.animator().alphaValue = 0 }, completionHandler: { n.panel.orderOut(nil); n.bar.orderOut(nil) })
                c.makeKeyAndOrderFront(nil)
                self.card = c; notch = nil
            }
        }
    }

    // One shape, never two: the island's black silhouette bends into the card's outline (or back) as a spring on a
    // mask, in Core Animation, while black ink over the card fades out (or in). The card never scales or moves, so
    // its glass keeps blurring the whole way: macOS drops the blur of a transformed window.

    /// Over the menu bar, under the island: while the card's shape reaches up into the notch.
    private let overMenuBar = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)

    /// The card's blocks, as a rounded outline in its window.
    private func outline(_ w: Panel) -> CGPath { blob(w.card, top: 12, convex: true, bottom: 14) }

    /// The open island's silhouette (NotchShape), in the card window's points.
    private func islandShape(_ n: NotchWindows, in w: NSWindow) -> CGPath {
        blob(n.island.offsetBy(dx: -w.frame.minX, dy: -w.frame.minY), top: 12, convex: false, bottom: 24)
    }

    /// Both shapes with the same points, in y-up window points, so one interpolates into the other. convex: rounded
    /// top corners (the card); otherwise the notch's flare, the top corners curving out (the island).
    private func blob(_ r: CGRect, top t: CGFloat, convex: Bool, bottom b: CGFloat) -> CGPath {
        let p = CGMutablePath(), i: CGFloat = convex ? 0 : t   // the sides' inset from the top corners
        p.move(to: CGPoint(x: r.minX + (convex ? t : 0), y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX + i, y: r.maxY - t), control: CGPoint(x: r.minX + i, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + i, y: r.minY + b))
        p.addQuadCurve(to: CGPoint(x: r.minX + i + b, y: r.minY), control: CGPoint(x: r.minX + i, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - i - b, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - i, y: r.minY + b), control: CGPoint(x: r.maxX - i, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - i, y: r.maxY - t))
        p.addQuadCurve(to: CGPoint(x: r.maxX - (convex ? t : 0), y: r.maxY), control: CGPoint(x: r.maxX - i, y: r.maxY))
        p.closeSubpath()
        return p
    }

    /// response 0 sets the shape and ink at once.
    /// delay: the ink starts at once, the shape after it.
    private func morph(_ w: NSWindow, from a: CGPath, to b: CGPath, ink: (Float, Float), response: Double, damping: Double,
                       delay: Double = 0, done: (() -> Void)? = nil) {
        guard let v = w.contentView, let layer = v.layer else { return }
        let mask = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        layer.mask = mask
        let paint: CAShapeLayer
        if let view = v.subviews.last as? InkView { paint = view.shape } else {
            let view = InkView(frame: v.bounds); view.autoresizingMask = [.width, .height]
            v.addSubview(view); paint = view.shape
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(done)
        mask.path = b; paint.path = b; paint.opacity = ink.1
        if response > 0 {
            let k = pow(2 * .pi / response, 2)
            let spring = CASpringAnimation(keyPath: "path")
            spring.mass = 1; spring.stiffness = k; spring.damping = 2 * damping * k.squareRoot()
            spring.duration = min(spring.settlingDuration, response * 1.25)   // the tail after this is under a pixel
            spring.fromValue = a; spring.toValue = b
            // No delay: no begin time, so it starts when the frame is committed, not when this ran (a busy main
            // thread in between would skip its first frames).
            if delay > 0 { spring.beginTime = mask.convertTime(CACurrentMediaTime(), from: nil) + delay; spring.fillMode = .backwards }
            mask.add(spring, forKey: "morph"); paint.add(spring, forKey: "morph")
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            // To the card the content shows through while the shape still moves; to the island it darkens at once,
            // so what moves reads as one shape and not as the card being cut.
            fade.values = ink.1 < ink.0 ? [ink.0, ink.0, ink.1] : [ink.0, 0.9, ink.1]
            fade.keyTimes = ink.1 < ink.0 ? [0, 0.18, 0.72] : [0, 0.24, 0.5]
            fade.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeOut)]
            fade.duration = spring.duration + delay
            paint.add(fade, forKey: "ink")
        }
        CATransaction.commit()
    }

    private func unmask(_ w: NSWindow) {
        w.contentView?.layer?.mask = nil
        (w.contentView?.subviews.last as? InkView)?.removeFromSuperview()
    }

    private func notchRect() -> NSRect {
        let g = NotchGeometry.find(), f = g.screen.frame
        return NSRect(x: f.midX - g.size.width / 2, y: f.maxY - g.size.height, width: g.size.width, height: g.size.height)
    }
}

/// The black the island is made of, over the card while the two morph.
private final class InkView: NSView {
    let shape = CAShapeLayer()
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        shape.fillColor = .black; layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError() }
}
