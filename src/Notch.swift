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
    @Published var leaving = false   // detaching: fold into the notch before the card drops out of it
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

struct NotchWindows { let panel: Panel, bar: NSPanel, state: NotchState }

func presentNotch(_ popup: Popup, onDetach: @escaping () -> Void) -> NotchWindows {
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

    func toNotch() {
        guard !inNotch, !busy, !popup.closing, let card else { return }
        busy = true; inNotch = true; save("mode", "notch"); popup.live = false
        let target = notchRect()
        let shot = snapshot(card)
        let m = morph(shot, outline: shot, from: .init(shape: card.frame.insetBy(dx: shadowPad, dy: shadowPad), image: card.frame, ink: 0, radius: 18.s),
                      to: .init(shape: target, image: target, ink: 1, radius: 10))
        card.animationBehavior = .none
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; card.animator().alphaValue = 0 }, completionHandler: { card.orderOut(nil) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [self] in
            notch = presentNotch(popup, onDetach: { [unowned self] in toCard() })   // grows out of the notch the morph ended in
            self.card = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [self] in   // after the ripple
                m.orderOut(nil); busy = false
                if let n = notch, !n.state.minimized { n.panel.makeKeyAndOrderFront(nil) }   // the card took the keyboard with it
            }
        }
    }

    func toCard() {
        guard inNotch, !busy, !popup.closing, let n = notch else { return }
        busy = true; inNotch = false; save("mode", "card"); popup.live = false
        popup.closeDelay = cardCloseDelay
        n.state.leaving = true   // the island folds back into the notch first
        let c = present(popup, appear: false, top: NotchGeometry.find().screen, onDock: { [unowned self] in toNotch() })
        c.alphaValue = 0; c.orderFrontRegardless()   // laid out and drawable, so it can be pictured for the morph
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [self] in
            // No picture of the card: a picture cannot carry the glass. The notch's black grows into the card's
            // outline and dissolves while the real card, glass and all, fades in on top of it, all at once.
            let start = notchRect(), outline = snapshot(c)
            let m = morph(nil, outline: outline, from: .init(shape: start, image: start, ink: 1, radius: 10),
                          to: .init(shape: c.frame.insetBy(dx: shadowPad, dy: shadowPad), image: c.frame, ink: 0, radius: 18.s))
            n.panel.animationBehavior = .none; n.bar.animationBehavior = .none
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { n.panel.orderOut(nil); n.bar.orderOut(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
                c.level = NSWindow.Level(rawValue: m.level.rawValue + 1)   // over the morph while it lands
                c.makeKeyAndOrderFront(nil)
                card = c; notch = nil
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.34; ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    c.animator().alphaValue = 1
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { [self] in
                m.orderOut(nil); c.level = .floating; busy = false
                if !popup.closing && !inNotch { popup.live = true }
            }
        }
    }

    private func notchRect() -> NSRect {
        let g = NotchGeometry.find(), f = g.screen.frame
        return NSRect(x: f.midX - g.size.width / 2, y: f.maxY - g.size.height, width: g.size.width, height: g.size.height)
    }
}

private func snapshot(_ w: NSWindow) -> NSImage? {
    guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
    v.cacheDisplay(in: v.bounds, to: rep)
    let img = NSImage(size: v.bounds.size); img.addRepresentation(rep); return img
}

/// Where the picture is solid (the card's pieces), opaque white; its shadow and the gaps, clear.
private func solidOutline(_ image: NSImage) -> NSImage? {
    guard let src = image.representations.first as? NSBitmapImageRep, let px = src.bitmapData,
          src.bitsPerSample == 8, src.samplesPerPixel == 4, !src.isPlanar,
          let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: src.pixelsWide, pixelsHigh: src.pixelsHigh, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32),
          let out = rep.bitmapData else { return nil }
    let alpha = src.bitmapFormat.contains(.alphaFirst) ? 0 : 3
    for y in 0..<src.pixelsHigh {
        for x in 0..<src.pixelsWide {
            let solid: UInt8 = px[y * src.bytesPerRow + x * 4 + alpha] > 127 ? 255 : 0
            let i = (y * rep.bytesPerRow) + x * 4
            out[i] = solid; out[i + 1] = solid; out[i + 2] = solid; out[i + 3] = solid
        }
    }
    let img = NSImage(size: image.size); img.addRepresentation(rep); return img
}

struct MorphEnd { var shape: NSRect; var image: NSRect; var ink: Double; var radius: CGFloat }

/// A click-through window over both ends that plays the morph once.
private func morph(_ image: NSImage?, outline: NSImage?, from a: MorphEnd, to b: MorphEnd) -> NSPanel {
    let area = a.image.union(b.image).union(a.shape).union(b.shape).insetBy(dx: -40, dy: -40)
    func local(_ r: NSRect) -> CGRect { CGRect(x: r.minX - area.minX, y: area.maxY - r.maxY, width: r.width, height: r.height) }
    func flip(_ e: MorphEnd) -> MorphEnd { MorphEnd(shape: local(e.shape), image: local(e.image), ink: e.ink, radius: e.radius) }
    let w = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.animationBehavior = .none
    w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
    w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    w.contentView = NSHostingView(rootView: MorphView(image: image, outline: outline.flatMap(solidOutline), a: flip(a), b: flip(b)))
    w.setFrame(area, display: true); w.orderFrontRegardless()
    return w
}

/// The morph, drawn frame by frame: the card's outline and the notch's black blend into each other while it moves.
/// Position and size ride two springs, the size one a little looser, so it lands with a slight wobble.
private struct MorphView: View {
    let image: NSImage?, outline: NSImage?, a: MorphEnd, b: MorphEnd
    @State private var start = Date()
    var toNotch: Bool { b.ink > a.ink }

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSince(start)
            Canvas { ctx, _ in draw(&ctx, t) }
        }
    }

    private func ink(_ t: Double) -> Double { toNotch ? smooth(t, 0, 0.28) : 1 - smooth(t, 0.1, 0.45) }
    private func radius(_ t: Double) -> CGFloat {
        a.radius + (b.radius - a.radius) * CGFloat(min(1, max(0, spring(t, response: 0.5, damping: 0.72))))
    }

    private func frame(_ t: Double, _ from: CGRect, _ to: CGRect) -> CGRect {
        let p = spring(t, response: 0.55, damping: 0.8), q = spring(t, response: 0.5, damping: 0.72)
        let v = abs(p - spring(t - 0.012, response: 0.55, damping: 0.8)) / 0.012   // speed, for squash and stretch
        let w = (from.width + (to.width - from.width) * q) * (1 - min(0.08, 0.015 * v))
        let h = (from.height + (to.height - from.height) * q) * (1 + min(0.12, 0.025 * v))
        let x = from.midX + (to.midX - from.midX) * p, y = from.midY + (to.midY - from.midY) * p
        return CGRect(x: x - w / 2, y: y - h / 2, width: max(w, 1), height: max(h, 1))
    }

    private func draw(_ ctx: inout GraphicsContext, _ t: Double) {
        let blob = frame(t, a.shape, b.shape), pic = frame(t, a.image, b.image)
        let ink = ink(t), radius = radius(t)

        // The shape: notch black in the card's own outline (its pieces, never the gaps between them).
        if ink > 0.01 {
            var l = ctx; l.opacity = ink
            if let outline {
                l.addFilter(.colorMultiply(.black)); l.draw(l.resolve(Image(nsImage: outline)), in: pic)
            } else {
                l.fill(Path(roundedRect: blob, cornerRadius: radius, style: .continuous), with: .color(.black))
            }
        }

        // The card itself, dissolving into the liquid or out of it.
        if let image, ink < 0.99 {
            var l = ctx; l.opacity = 1 - ink; l.addFilter(.blur(radius: 10 * ink))
            l.draw(l.resolve(Image(nsImage: image)), in: pic)
        }

    }
}

/// A damped spring from 0 to 1, overshooting when damping is under 1.
private func spring(_ t: Double, response: Double, damping z: Double) -> Double {
    guard t > 0 else { return 0 }
    let w = 2 * .pi / response, wd = w * (1 - z * z).squareRoot()
    return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
}

private func smooth(_ t: Double, _ from: Double, _ to: Double) -> Double {
    let x = min(1, max(0, (t - from) / (to - from))); return x * x * (3 - 2 * x)
}
