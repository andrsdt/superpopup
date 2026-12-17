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
            let start = card.card.offsetBy(dx: card.frame.minX, dy: card.frame.minY)
            let shrink = 0.4 + min(0.2, hypot(start.midX - n.island.midX, start.maxY - n.island.maxY) / 4000)   // longer from afar
            let wait = 0.2, grow = 0.34, total = lead + wait + shrink + grow
            let pane = flight(card: start, island: n.island, toIsland: true, wait: wait, shrink: shrink, grow: grow); flight = pane
            // Under the card, so the card's content dissolves into its glass rather than being covered.
            card.level = overMenuBar; card.orderFrontRegardless()
            fade(pane.contentView?.layer, from: 0, to: 1, duration: 0.12, delay: lead)
            fade(card.contentView?.layer, to: 0, duration: 0.16, delay: lead + 0.08)   // once the glass is under it
            DispatchQueue.main.asyncAfter(deadline: .now() + total - grow * 0.15) {   // the shape is nearly the island
                NSAnimationContext.runAnimationGroup { $0.duration = 0.18; n.panel.animator().alphaValue = 1 }
            }
            // Late: hiding a window while the island springs open freezes that spring for a few frames.
            DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.3) { [self] in
                card.orderOut(nil); flight?.orderOut(nil); flight = nil
                if !n.state.minimized, !n.panel.isKeyWindow { n.panel.makeKeyAndOrderFront(nil) }
                busy = false; popup.holdLayout = false
            }
        }
    }

    private var flight: NSWindow?
    private let lead = 0.05   // a new window's first frame takes this long to reach the screen

    private func fade(_ layer: CALayer?, from: Float? = nil, to v: Float, duration: Double, delay: Double = 0) {
        guard let layer else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from ?? layer.presentation()?.opacity ?? layer.opacity; a.toValue = v; a.duration = duration
        if delay > 0 { a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay; a.fillMode = .backwards }
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.opacity = v; layer.add(a, forKey: "fade")
    }

    /// What is seen moving between the card and the island: a pane in one shape that shrinks until it is hidden
    /// under the notch, changes there from the card's glass to the island's black (or back) at once, unseen, and
    /// grows out of the notch into the other. Glass is never seen turning black. Neither window is cut or scaled
    /// (a scaled window loses its blur); card and pane fade as layers, never as windows, which would lose theirs.
    private func flight(card start: NSRect, island end: NSRect, toIsland: Bool, wait: Double, shrink: Double, grow: Double) -> NSWindow {
        let notch = notchRect()
        let hidden = NSRect(x: notch.midX - (notch.width - 16) / 2, y: notch.maxY - (notch.height - 6), width: notch.width - 16, height: notch.height - 6)
        let frame = start.union(end).union(notch).insetBy(dx: -2, dy: -2)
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
        let tint = paint.shape, mask = CAShapeLayer(); root.layer?.mask = mask
        w.contentView = root
        let local = { (r: NSRect) in r.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        let card = blob(local(start), top: 12, convex: true, bottom: 14), island = blob(local(end), top: 12, convex: false, bottom: 24)
        // Under the notch the corners change from the card's to the island's: nothing there is seen.
        let small = blob(local(hidden), top: 6, convex: true, bottom: 8), flared = blob(local(hidden), top: 6, convex: false, bottom: 8)
        let cardTint = NSColor(red: 0x1f / 255, green: 0x1e / 255, blue: 0x1e / 255, alpha: 1).cgColor, black = NSColor.black.cgColor
        let total = shrink + grow, f = shrink / total
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let last = toIsland ? island : card
        mask.path = last; tint.path = last
        tint.fillColor = toIsland ? black : cardTint; tint.opacity = toIsland ? 1 : 0.72
        let path = CAKeyframeAnimation(keyPath: "path")
        path.values = toIsland ? [card, small, flared, island] : [island, flared, small, card]
        path.keyTimes = [0, NSNumber(value: f), NSNumber(value: f + 0.001), 1]
        path.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.45, 0, 0.3, 1),   // in, slowly away
                                CAMediaTimingFunction(name: .linear),
                                CAMediaTimingFunction(controlPoints: 0.25, 0.7, 0.25, 1)]  // out of the notch, settling
        // The swap, at once, while it is all under the notch.
        let color = CAKeyframeAnimation(keyPath: "fillColor"), dark = CAKeyframeAnimation(keyPath: "opacity")
        color.values = toIsland ? [cardTint, black] : [black, cardTint]; dark.values = toIsland ? [0.72, 1] : [1, 0.72]
        for a in [color, dark] { a.calculationMode = .discrete; a.keyTimes = [0, NSNumber(value: f + 0.0005), 1] }
        // Its clock starts once the new window is on screen: started now, its first frames would pass unseen.
        let begin = mask.convertTime(CACurrentMediaTime(), from: nil) + lead + wait
        for a in [path, color, dark] { a.duration = total; a.beginTime = begin; a.fillMode = .backwards }
        mask.add(path, forKey: "fly"); tint.add(path, forKey: "fly")
        tint.add(color, forKey: "color"); tint.add(dark, forKey: "dark")
        CATransaction.commit()
        w.orderFrontRegardless()
        return w
    }


    func toCard() {
        guard inNotch, !busy, !popup.closing, let n = notch else { return }
        busy = true; inNotch = false; save("mode", "card"); popup.live = false
        popup.closeDelay = cardCloseDelay
        popup.holdLayout = true; popup.shadows = false
        let c = present(popup, appear: false, top: NotchGeometry.find().screen, onDock: { [unowned self] in toNotch() })
        DispatchQueue.main.async { [self] in   // after SwiftUI's second layout pass, so the card has its final size
            c.fit()
            let end = c.card.offsetBy(dx: c.frame.minX, dy: c.frame.minY)
            let wait = 0.14, shrink = 0.2, grow = 0.46, total = lead + wait + shrink + grow
            // The pane takes the island's place, in its black and under it; the island's content fades away over
            // it, then it goes under the notch and comes out of it as the card's glass. The card's content comes in
            // over it once it is nearly the card, and the pane goes from under it.
            let pane = flight(card: end, island: n.island, toIsland: false, wait: wait, shrink: shrink, grow: grow); flight = pane
            pane.order(.below, relativeTo: n.panel.windowNumber)   // the island fades away over its own shape
            CATransaction.begin(); CATransaction.setDisableActions(true); c.contentView?.layer?.opacity = 0; CATransaction.commit()
            c.level = overMenuBar; c.order(.below, relativeTo: n.panel.windowNumber)
            fade(c.contentView?.layer, from: 0, to: 1, duration: 0.2, delay: total - grow * 0.4)
            fade(pane.contentView?.layer, from: 1, to: 0, duration: 0.18, delay: total)
            DispatchQueue.main.asyncAfter(deadline: .now() + lead) {   // once the pane is under it
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    n.panel.animator().alphaValue = 0 }, completionHandler: { n.panel.orderOut(nil); n.bar.orderOut(nil) })
            }
            c.makeKeyAndOrderFront(nil)
            self.card = c; notch = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.25) { [self] in
                pane.orderOut(nil); if flight === pane { flight = nil }
                c.level = .floating
                popup.shadows = true
                busy = false; popup.holdLayout = false
                if !popup.closing && !inNotch { popup.live = true }
            }
        }
    }

    /// Over the menu bar, under the island: while the card's shape reaches up into the notch.
    private let overMenuBar = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)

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

    private func notchRect() -> NSRect {
        let g = NotchGeometry.find(), f = g.screen.frame
        return NSRect(x: f.midX - g.size.width / 2, y: f.maxY - g.size.height, width: g.size.width, height: g.size.height)
    }
}

/// A shape layer in a view: the tint of the pane that flies between card and island.
private final class InkView: NSView {
    let shape = CAShapeLayer()
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        shape.fillColor = .black; layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError() }
}
