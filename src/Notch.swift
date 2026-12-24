import SwiftUI
import AppKit

// Proof of concept: the popup grows out of the MacBook notch, the way the Dynamic Island grows on iPhone.
// SUPERPOPUP_STYLE=card brings back the floating card.

/// Which look a new popup opens in: the last one used, unless SUPERPOPUP_STYLE says card or notch.
var prefersNotch: Bool { (env["SUPERPOPUP_STYLE"] ?? store.string(forKey: "mode") ?? "notch") == "notch" }
let accent = Color(0xf0875e)            // the logo's orange
private let islandWidth: CGFloat = 440
private let windowSize = NSSize(width: 540, height: 560)   // room for the open island and its shadow
private let earWidth: CGFloat = 46                          // minimized: what shows either side of the notch

/// Minimized or open, shared by the view and the window. Minimized sticks across popups until one is opened again.
final class NotchState: ObservableObject {
    @Published var minimized = store.bool(forKey: "notch.minimized")
    @Published var leaving = false
    @Published var tucked = false   // minimized and just come in: the ears are still inside the notch, about to widen out
    var onChange: (Bool) -> Void = { _ in }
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
    let label: String   // its own copy: a row on its way out outlives its question, and the next may have fewer options
    var stretch = false   // in a two-column row: as tall as its neighbour
    @State private var hover = false
    var body: some View {
        let on = popup.toggled.contains(i), shape = Capsule()
        Button { popup.click(i) } label: {
            HStack(spacing: 9) {
                Text("\(i + 1)").font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75)).frame(width: 17, height: 17).background(.white.opacity(0.12), in: Circle())
                Text(label).font(.system(size: 12)).foregroundStyle(.white.opacity(0.94))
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
        .accessibilityLabel("\(i + 1), \(label)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Minimized: the logo left of the notch, a pulsing orange dot and how many are waiting on the right.
struct Ears: View {
    let notch: NotchGeometry
    var body: some View {
        HStack(spacing: 0) {
            Logo()
            Spacer(minLength: notch.size.width)
            Count(pulse: true)
        }
        .padding(.horizontal, 14).frame(width: notch.size.width + 2 * earWidth, height: notch.size.height)
    }
}

/// A new ask came in while this one is on screen: the island swells a little and settles.
struct Bump: ViewModifier {
    @ObservedObject private var waiting = Waiting.shared
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: waiting.arrivals) { c, s in c.scaleEffect(s, anchor: .top) } keyframes: { _ in
            KeyframeTrack { SpringKeyframe(1.05, duration: 0.14, spring: .snappy); SpringKeyframe(1, duration: 0.4, spring: .bouncy) }
        }
    }
}

/// The minimized island on its own small window, drawn exactly like the open window's folded state,
/// so swapping one window for the other shows nothing.
struct NotchBar: View {
    @ObservedObject var state: NotchState
    let notch: NotchGeometry
    var body: some View {
        Ears(notch: notch)
            .opacity(state.tucked ? 0 : 1).blur(radius: state.tucked ? 6 : 0)
            .frame(width: state.tucked ? notch.size.width : notch.size.width + 2 * earWidth)
            .background(.black).clipShape(NotchShape(top: 6, bottom: 12))
            .modifier(Bump())
            .contentShape(Rectangle()).onTapGesture { state.set(minimized: false) }
            .help("Claude Code is waiting on you. Click to open.")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
    }
}

struct NotchView: View {
    @ObservedObject var popup: Popup
    @ObservedObject var state: NotchState
    @ObservedObject private var waiting = Waiting.shared
    let notch: NotchGeometry
    let maxContent: CGFloat
    var onDetach: () -> Void = {}
    @State private var open = false
    @State private var wide = false   // opening: out of the notch sideways first, then down, like the Dynamic Island
    @State private var contentHeight: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shown = open && !popup.closing && !state.leaving
        let expanded = shown && !state.minimized, compact = shown && state.minimized
        let widened = expanded || (wide && !popup.closing && !state.leaving && !state.minimized)
        content
            .frame(width: islandWidth, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(expanded ? 1 : 0).blur(radius: expanded ? 0 : 10).scaleEffect(expanded ? 1 : 0.86, anchor: .top)
            .allowsHitTesting(expanded)
            .overlay(alignment: .top) { Ears(notch: notch).opacity(compact ? 1 : 0).blur(radius: compact ? 0 : 6) }
            .frame(width: widened ? islandWidth : compact ? notch.size.width + 2 * earWidth : notch.size.width,
                   height: expanded ? nil : notch.size.height, alignment: .top)
            .background(.black)
            .contentShape(Rectangle())
            .onTapGesture { if compact { state.set(minimized: false) } }
            .clipShape(NotchShape(top: expanded ? 12 : 6, bottom: expanded ? 24 : 12))
            .modifier(Bump())
            .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 26, y: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .onAppear {
                focused = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { wide = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { open = true } }
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.9), value: popup.closing)
            .animation(.spring(response: state.leaving ? 0.26 : 0.17, dampingFraction: 0.9), value: state.leaving)   // opens from a dock a little faster than it folds
            .animation(.smooth(duration: 0.3), value: popup.index)
            .onChange(of: popup.index) { focused = true }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
                if ($0.object as? Panel)?.fixed == true { focused = true }   // docked: the card had the field until now
            }
            .onChange(of: state.minimized) { if !state.minimized { focused = true } }
            .onChange(of: state.leaving) { if !state.leaving { focused = true } }   // docked: it opens with the keyboard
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
                                        NotchOption(popup: popup, i: k, label: ask.options[k], stretch: true)
                                        if k + 1 < ask.options.count { NotchOption(popup: popup, i: k + 1, label: ask.options[k + 1], stretch: true) } else { Color.clear }
                                    }
                                }
                            }
                        } else {
                            VStack(spacing: 3) { ForEach(ask.options.indices, id: \.self) { NotchOption(popup: popup, i: $0, label: ask.options[$0]) } }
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
                .disabled(state.leaving)   // folded in the notch it is out of play: made ahead, it would take the keyboard from the card
                .padding(.vertical, 3)
            // Not in the bar above: beside the notch there is no room, and the branch would slide under it.
            if waiting.count > 1 { Count().frame(height: 20).padding(.trailing, 3) }
            // Here for the same reason, and because it is the other way to answer. A popup with a conversation always has this row.
            if popup.conversation != nil {
                Button { popup.openConversation() } label: {
                    Image(systemName: "bubble.left").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20, height: 20).background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain).focusEffectDisabled().help("Answer in the conversation").accessibilityLabel("Open the conversation")
            }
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
    let show: () -> Void   // on screen, with the keyboard
}

private let notchCloseDelay: TimeInterval = 0.4   // long enough for the island to fold back into the notch

/// folded: made inside the notch and left off screen, for a card that may dock: `show` brings it on, and it opens
/// once `leaving` is cleared.
func presentNotch(_ popup: Popup, folded: Bool = false, onDetach: @escaping () -> Void) -> NotchWindows {
    let notch = NotchGeometry.find(), screen = notch.screen
    if !folded { popup.closeDelay = notchCloseDelay }
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.popup = popup; panel.fixed = true
    let state = NotchState()
    state.tucked = state.minimized && !folded   // before the bar is drawn, so its first frame is inside the notch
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
    func show() { panel.makeKeyAndOrderFront(nil); goLive() }
    state.onChange = { minimized in
        if minimized {
            popup.live = false   // parked: no clicks and no keys reach it, esc included, until a click on the ears opens it again
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {   // once the island has folded down to the ears
                guard state.minimized else { return }
                bar.orderFrontRegardless(); panel.orderOut(nil)        // the bar first, so there is no gap
            }
        } else {
            show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if !state.minimized { bar.orderOut(nil) } }
        }
    }
    if folded { state.minimized = false; state.leaving = true; host.layoutSubtreeIfNeeded() }   // docking opens it
    else if state.minimized {   // the ears widen out of the notch
        bar.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { state.tucked = false } }
    } else { show() }
    return NotchWindows(panel: panel, bar: bar, state: state, show: show)
}

// MARK: - Switching between the floating card and the notch

var presenter: Presenter?

/// Owns both looks of the popup, and turns one into the other: the card shrinks into the notch, where the island
/// springs out; or the island folds into the notch and the card grows out of it.
final class Presenter {
    let popup: Popup
    private(set) var inNotch = prefersNotch
    // Both looks are kept once made, and the one not in use is made ahead, off screen: making a window takes a
    // tenth of a second, and a click must be answered at once.
    private var card: Panel?
    private var notch: NotchWindows?
    private let cardCloseDelay: TimeInterval
    private var busy = false

    init(_ popup: Popup) { self.popup = popup; cardCloseDelay = popup.closeDelay }

    var current: Panel { inNotch ? notch!.panel : card! }

    func start() {
        if inNotch { notch = makeNotch() } else { card = makeCard() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in   // once the first look is in and still
            guard !busy, !popup.closing else { return }
            if notch == nil { notch = makeNotch(folded: true) }
            if card == nil { card = makeCard(shown: false) }
        }
        #if TESTING
        Script.run({ [unowned self] in current }, popup)
        #endif
    }

    private func makeNotch(folded: Bool = false) -> NotchWindows {
        presentNotch(popup, folded: folded, onDetach: { [unowned self] in toCard() })
    }
    /// Not shown: for the island to detach into, under the notch.
    private func makeCard(shown: Bool = true) -> Panel {
        present(popup, appear: shown, top: shown ? nil : NotchGeometry.find().screen, onDock: { [unowned self] in toNotch() })
    }

    // The card is one object the whole way: it shrinks into the notch until the notch hides it, and the island
    // then springs out of the notch; or the island folds into the notch and the card grows out of it. Nothing is
    // ever drawn behind or between the card's blocks, and glass is never seen turning into the island's black.

    func toNotch() {
        guard !inNotch, !busy, !popup.closing, let card else { return }
        busy = true; inNotch = true; save("mode", "notch"); popup.live = false
        popup.closeDelay = notchCloseDelay
        popup.holdLayout = true
        card.ignoresMouseEvents = true
        let n = notch ?? makeNotch(folded: true)   // made ahead, unless the click came at once
        notch = n
        if n.state.minimized { n.state.minimized = false }   // docking opens it, whatever it was left as
        save("notch.minimized", nil)
        n.panel.alphaValue = 1; n.show()   // in the notch, not open yet
        card.level = overMenuBar; card.orderFrontRegardless()   // over the menu bar on its way up; the island is above it
        let far = hypot(card.frame.midX - n.panel.frame.midX, card.frame.maxY - n.panel.frame.maxY)
        let time = (0.15 + min(0.11, far / 7500)) * slow   // a little longer from across the screen
        let flew = fly(card, hiding: true, duration: time)
        if !flew { card.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (flew ? time * 0.9 : 0)) { n.state.leaving = false }   // the island springs out
        // Late: hiding a window while the island springs open freezes that spring for a few frames.
        DispatchQueue.main.asyncAfter(deadline: .now() + time + 0.8) { [self] in
            card.orderOut(nil)
            if !n.state.minimized, !n.panel.isKeyWindow { n.panel.makeKeyAndOrderFront(nil) }
            busy = false; popup.holdLayout = false
        }
    }

    func toCard() {
        guard inNotch, !busy, !popup.closing, let n = notch else { return }
        busy = true; inNotch = false; save("mode", "card"); popup.live = false
        popup.closeDelay = cardCloseDelay
        popup.holdLayout = true
        n.state.leaving = true   // the island folds into the notch
        let ready = card != nil   // made ahead, unless the click came at once
        let c = card ?? makeCard(shown: false)
        card = c
        func grow() {
            c.pin(NotchGeometry.find().screen); c.host?.layoutSubtreeIfNeeded()
            land(c)   // docked before: whole again, and hanging from the top centre
            c.ignoresMouseEvents = true
            c.level = overMenuBar   // over the menu bar on its way down, from under the island
            let wait = 0.22 * slow, time = 0.38 * slow   // once the island is in the notch: its fold takes a fifth of a second
            let flew = fly(c, hiding: false, duration: time, delay: wait)
            c.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + (flew ? wait + time + 0.1 : 0.45)) { [self] in
                c.level = .floating; c.ignoresMouseEvents = false
                popup.holdLayout = false
                if !popup.closing { popup.live = true }
                // The island goes (the pill, where there is no notch). It is kept for the next dock, so no dock until it is gone.
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; n.panel.animator().alphaValue = 0 },
                                                     completionHandler: { [self] in n.panel.orderOut(nil); n.bar.orderOut(nil); busy = false })
            }
        }
        // A card just made has its final size only after SwiftUI's second layout pass.
        if ready { grow() } else { DispatchQueue.main.async(execute: grow) }
    }

    /// After a flight, or before the next: the blocks have their own glass, and the window the card's size.
    private func land(_ w: Panel) {
        guard let container = w.contentView, let host = w.host else { return }
        container.subviews.filter { $0 is FlightGlass }.forEach { $0.removeFromSuperview() }
        glassViews(in: host).forEach { $0.isHidden = false }
        host.layer?.removeAnimation(forKey: "fly")
        w.fit()
    }

    /// The card shrinks into the notch until the notch hides it (hiding), or grows out of it. Its text and tint are
    /// scaled as a layer. Its glass cannot be: macOS drops the blur of anything scaled. So for the flight one pane of
    /// the same glass, cut to the blocks' shapes, takes the place of the blocks' own and follows the same course as a
    /// path. Nothing else is drawn: between and around the blocks the desktop stays clear.
    /// False if it cannot fly: the card is on another screen than the notch.
    private func fly(_ w: Panel, hiding: Bool, duration: Double, delay: Double = 0) -> Bool {
        let notch = notchRect()
        guard let container = w.contentView, let host = w.host, let text = host.layer,
              NotchGeometry.find().screen.frame.contains(NSPoint(x: w.frame.midX, y: w.frame.midY)) else { return false }
        let glasses = glassViews(in: host)
        guard !glasses.isEmpty else { return false }
        w.stretch(w.frame.union(notch.insetBy(dx: -4, dy: -4)))   // room to reach the notch
        container.layoutSubtreeIfNeeded()
        // Under the notch: where the card ends up, squeezed to fit, or starts from.
        let slot = NSRect(x: notch.minX + 8, y: notch.minY + 6, width: notch.width - 16, height: notch.height - 6)
            .offsetBy(dx: -w.frame.minX, dy: -w.frame.minY)
        let card = host.frame.insetBy(dx: shadowPad, dy: shadowPad)   // the blocks
        let sx = slot.width / card.width, sy = slot.height / card.height
        var squeeze = CGAffineTransform(translationX: slot.midX, y: slot.midY).scaledBy(x: sx, y: sy).translatedBy(x: -card.midX, y: -card.midY)
        let blocks = CGMutablePath()
        for g in glasses {
            blocks.addPath(RoundedRectangle(cornerRadius: g.radius, style: .continuous).path(in: g.convert(g.bounds, to: container)).cgPath)
        }
        guard let small = blocks.copy(using: &squeeze) else { return false }
        // The same squeeze for the layer, which scales about its position.
        let at = text.position
        var m = CATransform3DMakeScale(sx, sy, 1)
        m.m41 = (slot.midX - at.x) - sx * (card.midX - at.x); m.m42 = (slot.midY - at.y) - sy * (card.midY - at.y)

        let pane = FlightGlass(frame: container.bounds, like: glasses[0])
        let curve = hiding ? CAMediaTimingFunction(controlPoints: 0.3, 0.25, 0.75, 0.6)   // off at once, faster into the notch
                           : CAMediaTimingFunction(controlPoints: 0.15, 0.85, 0.25, 1)   // out fast, settling
        func run(_ layer: CALayer, _ key: String, _ whole: Any, _ squeezed: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = hiding ? whole : squeezed; a.toValue = hiding ? squeezed : whole
            a.duration = duration; a.timingFunction = curve
            // No delay: no begin time, so it starts with the frame that shows it (a busy main thread in between
            // would skip its first frames).
            if delay > 0 { a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay }
            a.fillMode = .both; a.isRemovedOnCompletion = !hiding   // hidden, it stays so until its window goes
            layer.add(a, forKey: "fly")
        }
        // In one transaction, so one frame: the blocks' glass goes and the pane's is there, in the same shapes.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        container.addSubview(pane, positioned: .below, relativeTo: host)
        glasses.forEach { $0.isHidden = true }
        pane.cut.path = hiding ? small : blocks
        run(pane.cut, "path", blocks, small)
        run(text, "transform", NSValue(caTransform3D: CATransform3DIdentity), NSValue(caTransform3D: m))
        CATransaction.commit()
        // Landed and still: the blocks take their own glass back, in one frame, and the window its size.
        if !hiding { DispatchQueue.main.asyncAfter(deadline: .now() + delay + duration + 0.05) { [self] in land(w) } }
        return true
    }

    private func glassViews(in v: NSView) -> [GlassView] {
        v.subviews.flatMap { ($0 as? GlassView).map { [$0] } ?? glassViews(in: $0) }
    }

    /// Over the menu bar, under the island: the card's level on its way to or from the notch.
    private let overMenuBar = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)

    private func notchRect() -> NSRect {
        let g = NotchGeometry.find(), f = g.screen.frame
        return NSRect(x: f.midX - g.size.width / 2, y: f.maxY - g.size.height, width: g.size.width, height: g.size.height)
    }
}

#if TESTING
private let slow = Double(env["SUPERPOPUP_SLOW"] ?? "") ?? 1   // the flight in slow motion, to look at it frame by frame
#else
private let slow = 1.0
#endif

/// A pane of the card's glass, cut to a path: the blocks' glass while the card flies to or from the notch.
private final class FlightGlass: NSView {
    let cut = CAShapeLayer()
    init(frame: NSRect, like g: NSVisualEffectView) {
        super.init(frame: frame); wantsLayer = true; autoresizingMask = [.width, .height]
        let v = NSVisualEffectView(frame: bounds); v.autoresizingMask = [.width, .height]
        v.material = g.material; v.blendingMode = g.blendingMode; v.state = g.state; v.appearance = g.effectiveAppearance
        addSubview(v); layer?.mask = cut
    }
    required init?(coder: NSCoder) { fatalError() }
}
