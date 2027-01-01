import SwiftUI
import AppKit

let closeNote = Notification.Name("dev.superpopup.close")
/// What the process exits with once the popup has closed. 2 wakes the session (Stop hook).
var exitCode: Int32 = 0

extension Color {
    init(_ hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

// MARK: State of one popup

final class Popup: ObservableObject {
    let asks: [Ask], cwd: String, session: String, orphan: Bool
    let transcript: String?
    var watch: TranscriptWatch?
    let onAnswer: ([Reply]) -> Void
    @Published var index = 0
    @Published var text = ""
    @Published var toggled: Set<Int> = []
    @Published var live = false          // clicks and keys count only after a short grace period
    @Published var closing = false       // answered or dismissed: the window plays its way out
    var holdLayout = false               // on its way to or from the notch: the window is not fitted to the card then
    var closeDelay: TimeInterval = 0
    private var replies: [Reply] = []

    init(asks: [Ask], cwd: String, session: String, transcript: String? = nil, watch: TranscriptWatch? = nil,
         orphan: Bool = false, onAnswer: @escaping ([Reply]) -> Void) {
        self.asks = asks; self.cwd = cwd; self.session = session; self.transcript = transcript
        self.watch = watch; self.orphan = orphan; self.onAnswer = onAnswer
    }

    var ask: Ask { asks[index] }
    var pending: Reply? { ask.canReply ? parseReply(text, toggled: toggled, ask: ask) : nil }

    func click(_ i: Int) {
        guard live else { return }
        if ask.multi { toggled.formSymmetricDifference([i]) } else { finish(.picked([i])) }
    }
    func send() { if live, let r = pending { finish(r) } }
    func dismiss() { if live { close() } }
    /// Opens a link in the browser and leaves the popup as it is. Looking at the link is not an answer: he may still want to give one.
    func open(_ link: Link) { launch(link.url, reuseTab: true) }

    /// The conversation that is asking, or nil: no session behind the popup, or no app to go to.
    lazy var conversation: URL? = orphan || session.isEmpty ? nil : conversationURL(env, host: hostApp())
    /// Goes there to answer, so the popup goes too: Claude Code asks there only once the hook has ended without an answer.
    func openConversation() {
        guard live, let url = conversation else { return }
        launch(url)   // returns once the system has the request, so the exit that follows does not lose it
        close()
    }

    private func launch(_ url: URL, reuseTab: Bool = false) {
        #if TESTING
        if env["SUPERPOPUP_KEYS"] != nil { return FileHandle.standardError.write(Data("opened=\(url)\n".utf8)) }   // a scripted run opens nothing
        #endif
        if !reuseTab { NSWorkspace.shared.open(url); return }
        DispatchQueue.global().async { if !showTab(url) { NSWorkspace.shared.open(url) } }   // not on the main thread: macOS may ask first
    }

    /// The queue lock is held until the process exits, on purpose: the next popup comes once this one has left the screen.
    func close() {
        guard !closing else { return }
        closing = true; live = false
        DispatchQueue.main.asyncAfter(deadline: .now() + closeDelay) { exit(exitCode) }
    }

    private func finish(_ r: Reply) {
        replies.append(r)
        if replies.count == asks.count { onAnswer(replies); return close() }
        text = ""; toggled = []; index += 1
        if let f = waitingFile { try? "\(asks.count - index)".write(toFile: f, atomically: false, encoding: .utf8) }
        Waiting.shared.refresh()
    }

    lazy var header: String = {
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", cwd, "branch", "--show-current"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return name }
        let branch = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? name : "\(name) • \(branch)"
    }()
}

/// Browsers with Chrome's scripting: Safari and Firefox get a new tab, as any link does.
private let chromes = ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"]

/// Brings forward the tab that already has this page, often one Claude opened in its own tab group. The system always makes a new one.
/// False when there is none, or when the user has not let the app behind the session control the browser (macOS asks once).
/// Only the #fragment and a last slash may differ: a page that moved on to another address is another page.
private func showTab(_ url: URL) -> Bool {
    let script = """
    function run([id, link]) {
      const app = Application(id), page = u => (u || '').replace(/#.*$/, '').replace(/\\/$/, '')
      for (const w of app.windows()) {
        const i = w.tabs.url().findIndex(u => page(u) === page(link))
        if (i < 0) continue
        w.activeTabIndex = i + 1
        if (w.minimized()) w.minimized = false
        app.activate()   // before the window: from the background, activating brings back the browser's last one over it
        w.index = 1
        return 'shown'
      }
    }
    """
    return chromes.contains { id in
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return false }   // asking would launch it
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", script, id, url.absoluteString]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).hasPrefix("shown")
    }
}

// MARK: Look. Sizes and colors are measured from captures of the original, then scaled by `popupScale`.

/// The original's measurements times this. 1.2 reads better on today's screens.
let popupScale: CGFloat = 1.2
extension Double { var s: CGFloat { CGFloat(self) * popupScale } }
extension Int { var s: CGFloat { CGFloat(self) * popupScale } }
/// The desktop behind the window, blurred. It knows its block's corners, for the flight to the notch (Presenter.fly).
final class GlassView: NSVisualEffectView { var radius: CGFloat = 0 }
struct Glass: NSViewRepresentable {
    var radius: CGFloat
    func makeNSView(context: Context) -> GlassView {
        let v = GlassView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; v.radius = radius
        return v
    }
    func updateNSView(_ v: GlassView, context: Context) { v.radius = radius }
}

/// Everything around a rounded rectangle, for drawing a shadow outside it only.
struct Outside: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path(rect.insetBy(dx: -60, dy: -60))
        p.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return p
    }
}

/// Clear margin around the blocks so their shadow is not cut off by the window edge.
let shadowPad: CGFloat = 26

/// Dark rounded slab with a dark rim and a faint inner line. `tint` of `fill` over the blurred desktop:
/// fitted to the original's colors over a white and a dark background (68 and 34 for the card).
struct Block: ViewModifier {
    var fill: Color, radius: CGFloat, rim = true, tint = 0.72
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(fill.opacity(tint), in: shape)
            .background(Glass(radius: radius).clipShape(shape))
            .overlay(shape.inset(by: 1).stroke(.white.opacity(rim ? 0.13 : 0), lineWidth: 0.5))
            .overlay(shape.strokeBorder(Color(0x161615).opacity(rim ? 1 : 0), lineWidth: 0.75))
            .clipShape(shape)
            .background(shape.fill(.black).shadow(color: .black.opacity(0.32), radius: 10.s)   // soft, centered,
                .mask(Outside(radius: radius).fill(style: FillStyle(eoFill: true))))           // and only outside, so the glass stays clear
    }
}

struct Keycap: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 9.s, weight: .semibold)).foregroundStyle(Color(0xdededd))
            .padding(.horizontal, 3.s).frame(minWidth: 15.s, minHeight: 15.s)
            .background(Color(0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5.s, style: .continuous))
    }
}

/// Answers still owed across every session, this one included.
final class Waiting: ObservableObject {
    static let shared = Waiting()
    @Published var count = max(1, pendingCount())
    @Published private(set) var arrivals = 0   // one more each time a new ask comes in: what the bump and the ping play on
    private(set) var arrived = Date.distantPast
    init() { Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() } }
    func refresh() {
        let n = max(1, pendingCount())
        if n > count { arrivals += 1; arrived = Date() }
        count = n
    }
}

/// A ring that leaves the orange dot once when a new ask comes in. At rest it is not there.
private struct Ping: View {
    let trigger: Int
    var body: some View {
        Circle().stroke(accent, lineWidth: 1.5)
            .keyframeAnimator(initialValue: Ring(), trigger: trigger) { c, r in c.scaleEffect(r.scale).opacity(r.opacity) } keyframes: { _ in
                KeyframeTrack(\.scale) { MoveKeyframe(1); CubicKeyframe(3.2, duration: 0.7) }
                KeyframeTrack(\.opacity) { MoveKeyframe(0.9); LinearKeyframe(0, duration: 0.7) }
            }
            .allowsHitTesting(false)
    }
    struct Ring { var scale: CGFloat = 1, opacity = 0.0 }
}

/// The orange dot and that number: on the minimized notch, and on an open popup while more than one is owed.
struct Count: View {
    @ObservedObject private var waiting = Waiting.shared
    var pulse = false, k: CGFloat = 1
    @State private var ping = 0
    var body: some View {
        HStack(spacing: 5 * k) {
            Image(systemName: "circle.fill").font(.system(size: 7 * k)).foregroundStyle(accent).symbolEffect(.pulse, isActive: pulse)
                .overlay { Ping(trigger: ping) }
            Text("\(waiting.count)").font(.system(size: 12 * k, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white).contentTransition(.numericText())
        }
        .animation(.smooth, value: waiting.count)
        .onChange(of: waiting.arrivals) { ping += 1 }
        // Shown because of that ask (an open popup shows the count from two up): it pings as it comes in.
        .onAppear { if Date().timeIntervalSince(waiting.arrived) < 1 { ping += 1 } }
        .accessibilityElement(children: .combine).accessibilityLabel("\(waiting.count) waiting on you")
        .help("Answers waiting on you, this one included")
    }
}

struct Logo: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3.5.s, style: .continuous).fill(Color(0xd07a5b)).frame(width: 14.s, height: 14.s)
            .overlay { ForEach(0..<6) { i in Capsule().fill(.white).frame(width: 0.9.s, height: 10.s).rotationEffect(.degrees(Double(i) * 30)) } }
    }
}

struct OptionRow: View {
    @ObservedObject var popup: Popup
    let i: Int
    let label: String   // its own copy: a row on its way out outlives its question, and the next may have fewer options
    let last: Bool
    @State private var hover = false
    var body: some View {
        let on = popup.toggled.contains(i)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 6.s, bottomLeadingRadius: last ? 13.s : 6.s, bottomTrailingRadius: last ? 13.s : 6.s, topTrailingRadius: 6.s, style: .continuous)
        Button { popup.click(i) } label: {
            HStack(spacing: 8.s) {
                Text(label).font(.system(size: 10.s)).tracking((-0.03).s).foregroundStyle(Color(on ? 0xffffff : 0xcacac9))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 9.s, weight: .bold)).foregroundStyle(Color(0xf9ae66)) }
                Keycap(label: "\(i + 1)")
            }
            .padding(.leading, 7.s).padding(.trailing, 6.5.s).padding(.vertical, 5.s).frame(minHeight: 25.s)
            .background(Color(hover || on ? 0x3f3f3e : 0x2f2f2e), in: shape).contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(i < popup.ask.tips.count ? popup.ask.tips[i] : "")
        .accessibilityLabel("\(i + 1), \(label)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct CodeBlock: View {
    let code: String
    let isShell: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 8.s) {
            Text(colored).font(.system(size: 11.25.s, design: .monospaced)).padding(.top, 1.5.s).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string) }
                .buttonStyle(.plain).font(.system(size: 9.5.s, weight: .medium)).foregroundStyle(Color(0xbbbbbb))
                .padding(.horizontal, 5.s).frame(height: 17.s).background(Color(0x494948), in: RoundedRectangle(cornerRadius: 4.s))
        }
        .padding(.leading, 10.5.s).padding(.trailing, 5.s).padding(.vertical, 5.5.s).frame(minHeight: 28.s)
        .background(Color(0x4e4d4c), in: RoundedRectangle(cornerRadius: 7.s, style: .continuous))
    }
    // ponytail: colors the first word of each shell segment, no real highlighter
    private var colored: AttributedString {
        var out = AttributedString(code); out.foregroundColor = Color(0xcfd6dd)
        guard isShell, let re = try? Regex(#"(?:^|\n|&&|\|\|?|;)\s*([\w./-]+)"#) else { return out }
        for m in code.matches(of: re) {
            guard let r = m.output[1].range, let a = AttributedString.Index(r.lowerBound, within: out), let b = AttributedString.Index(r.upperBound, within: out) else { continue }
            out[a..<b].foregroundColor = Color(0xf9ae66)
        }
        return out
    }
}

struct PopupView: View {
    @ObservedObject var popup: Popup
    var onDock: (() -> Void)? = nil
    @FocusState private var focused: Bool
    @State private var contentHeight: CGFloat = 0
    @ObservedObject private var waiting = Waiting.shared
    let maxContent: CGFloat

    var body: some View {
        let ask = popup.ask
        VStack(alignment: .leading, spacing: 7.s) {
            HStack(spacing: 6.s) {
                HStack(spacing: 8.s) {
                    Logo()
                    Text(popup.header).font(.system(size: 9.5.s, weight: .semibold)).foregroundStyle(Color(0xeeeeee)).lineLimit(1)
                }
                .padding(.leading, 10.s).padding(.trailing, 9.5.s).frame(height: 28.5.s).modifier(Block(fill: Color(0x1f1e1e), radius: 13.s))
                Spacer(minLength: 0)
                if waiting.count > 1 {
                    Count(k: 0.8.s).padding(.horizontal, 10.s).frame(height: 28.5.s).modifier(Block(fill: Color(0x1f1e1e), radius: 14.25.s))
                }
                if popup.conversation != nil {
                    Button { popup.openConversation() } label: {
                        Image(systemName: "bubble.left").font(.system(size: 10.s, weight: .medium)).foregroundStyle(Color(0xdededd))
                            .frame(width: 28.5.s, height: 28.5.s).modifier(Block(fill: Color(0x1f1e1e), radius: 14.25.s))
                    }
                    .buttonStyle(.plain).focusEffectDisabled().help("Answer in the conversation").accessibilityLabel("Open the conversation")
                }
                if let onDock {
                    Button(action: onDock) {
                        Image(systemName: "menubar.rectangle").font(.system(size: 10.s, weight: .medium)).foregroundStyle(Color(0xdededd))
                            .frame(width: 28.5.s, height: 28.5.s).modifier(Block(fill: Color(0x1f1e1e), radius: 14.25.s))
                    }
                    .buttonStyle(.plain).focusEffectDisabled().help("Move to the notch").accessibilityLabel("Move to the notch")
                }
            }

            VStack(spacing: 0.s) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7.s) {
                        if !ask.title.isEmpty { Text(ask.title).font(.system(size: 11.5.s, weight: .semibold)) }
                        if !ask.body.isEmpty { Text(ask.body).font(.system(size: 11.5.s)).tracking((-0.05).s).lineSpacing((0.5).s).textSelection(.enabled) }
                        if !ask.code.isEmpty { CodeBlock(code: ask.code, isShell: ask.title == "Bash command").padding(.trailing, 14.s) }
                        if !ask.links.isEmpty {
                            HStack(spacing: 5.s) {
                                ForEach(ask.links, id: \.url) { l in
                                    Button { popup.open(l) } label: {
                                        Label(l.label, systemImage: "arrow.up.right").font(.system(size: 10.s, weight: .medium)).lineLimit(1)
                                            .padding(.horizontal, 9.s).frame(height: 21.s).background(.white.opacity(0.1), in: Capsule())
                                    }
                                    .buttonStyle(.plain).focusEffectDisabled().help(l.url.absoluteString)
                                }
                            }
                            .padding(.top, 2.s)
                        }
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13.5.s).padding(.top, 14.s).padding(.bottom, (ask.options.isEmpty ? 28.5 : ask.code.isEmpty ? 14 : 12).s)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: min(contentHeight, maxContent)).scrollDisabled(contentHeight <= maxContent)
                .scrollIndicators(contentHeight <= maxContent ? .never : .automatic)
                if !ask.options.isEmpty {
                    VStack(spacing: 2.s) {
                        ForEach(ask.options.indices, id: \.self) { OptionRow(popup: popup, i: $0, label: ask.options[$0], last: $0 == ask.options.count - 1) }
                    }
                    .padding(.horizontal, 5.s).padding(.bottom, 4.5.s)
                }
            }
            .modifier(Block(fill: Color(0x1f1e1e), radius: 18.s))

            VStack(spacing: 0.s) {
                // Nothing to answer (a popup no session waits on): no field, the block is just the bar.
                if ask.canReply {
                    TextField("", text: $popup.text, prompt: Text(placeholder).foregroundColor(Color(0x9b9a9a)), axis: .vertical)
                        .textFieldStyle(.plain).font(.system(size: 10.5.s)).foregroundStyle(.white).lineLimit(1...3)
                        .focused($focused)
                        .padding(.horizontal, 18.5.s).padding(.top, 15.s).frame(maxHeight: .infinity, alignment: .top)
                }
                HStack(spacing: 5.s) {
                    Text("Claude Code").foregroundStyle(Color(0x8b8b8a)).lineLimit(1)
                    Spacer()
                    Button { popup.dismiss() } label: { HStack(spacing: 5.s) { Text("Dismiss").foregroundStyle(Color(0x8b8b8a)).fixedSize(); Text("esc").font(.system(size: 8.s, weight: .semibold)).foregroundStyle(Color(0xdededd))
                        .padding(.leading, 2.5.s).frame(width: 25.s, height: 15.s, alignment: .leading)
                        .background(Color(0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5.s, style: .continuous)) } }
                    if ask.canReply { Button { popup.send() } label: { HStack(spacing: 5.s) { Text("Send").fixedSize().foregroundStyle(Color(popup.pending == nil ? 0x5a5a59 : 0xdededd)); Image(systemName: "return").font(.system(size: 7.5.s, weight: .semibold))
                        .foregroundStyle(Color(popup.pending == nil ? 0x7a7a79 : 0xdededd)).frame(width: 15.s, height: 15.s)
                        .background(Color(popup.pending == nil ? 0x383837 : 0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5.s, style: .continuous)) } }
                        .padding(.leading, 5.s) }
                }
                .buttonStyle(.plain).font(.system(size: 10.5.s)).padding(.leading, 12.s).padding(.trailing, 10.s).frame(height: 30.s)
                .background(.black.opacity(0.2), in: UnevenRoundedRectangle(topLeadingRadius: 5.s, bottomLeadingRadius: 13.s, bottomTrailingRadius: 13.s, topTrailingRadius: 5.s, style: .continuous))
                .padding(.horizontal, 6.s).padding(.bottom, 5.s)
            }
            .padding(.top, ask.canReply ? 0 : 6.s)
            .frame(height: ask.canReply ? 104.s : nil).modifier(Block(fill: Color(0x191818), radius: 18.s, rim: false, tint: 0.74))
        }
        .frame(width: 359.5.s)
        .padding(shadowPad).fixedSize().environment(\.colorScheme, .dark)
        .onAppear { focused = true }.onChange(of: popup.index) { focused = true }
        // On appear the window is not key yet, and the focus does not always stick: ask again once it is.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
            if ($0.object as? Panel)?.fixed == false { focused = true }   // the card's window, not the island's
        }
    }

    private var placeholder: String {
        if popup.ask.multi { return "Reply with numbers (e.g. 1,3) or type your answer." }
        return popup.ask.options.isEmpty ? "Type what you want changed." : "Reply with a number (e.g. 1) or type your answer."
    }
}

// MARK: Window

final class Panel: NSPanel {
    var popup: Popup!
    var fixed = false   // the notch window: never dragged, and allowed over the menu bar
    var overMenuBar = false   // the card: its shadow's margin may reach over the menu bar, and it may stretch up to the notch
    weak var host: NSView?    // the card's view: a window stretched for the flight to the notch is larger than it
    var fit: () -> Void = {}
    var stretch: (NSRect) -> Void = { _ in }   // take this frame, the card staying where it is on screen; fit() undoes it
    var pin: (NSScreen) -> Void = { _ in }     // hang from the top centre of this screen again, until dragged
    #if TESTING
    override var canBecomeKey: Bool { env["SUPERPOPUP_NOKEY"] == nil }   // a recording never takes the keyboard from whoever is typing
    #else
    override var canBecomeKey: Bool { true }
    #endif
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { fixed || overMenuBar ? r : super.constrainFrameRect(r, to: s) }
    private var press: NSPoint?, pressOrigin = NSPoint.zero, moving = false

    override func sendEvent(_ e: NSEvent) {
        // Drag from anywhere but the reply field to move the popup. Once it moves, the press never
        // becomes a click: dragging off an option must not pick it.
        let at = convertPoint(toScreen: e.locationInWindow)
        switch fixed ? .appKitDefined : e.type {
        case .leftMouseDown:
            let hit = contentView?.hitTest(contentView?.convert(e.locationInWindow, from: nil) ?? .zero)
            press = hit is NSText || hit is NSTextField ? nil : at
            pressOrigin = frame.origin; moving = false
        case .leftMouseDragged:
            if let p = press {
                if !moving && hypot(at.x - p.x, at.y - p.y) > 3 { moving = true }
                if moving { return setFrameOrigin(NSPoint(x: pressOrigin.x + at.x - p.x, y: pressOrigin.y + at.y - p.y)) }
            }
        case .leftMouseUp:
            press = nil
            if moving {
                moving = false
                // Let the button see its press end far outside itself, which cancels it.
                return super.sendEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [], timestamp: e.timestamp, windowNumber: windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: 1, pressure: 0)!)
            }
        default: break
        }
        if e.type == .keyDown {
            let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
            if !popup.live { return }
            if e.keyCode == 53 { return popup.dismiss() }
            if (e.keyCode == 36 || e.keyCode == 76) && !composing && !e.modifierFlags.contains(.shift) { return popup.send() }
        }
        super.sendEvent(e)
    }
}

let tempDir: String = {
    var dir = [CChar](repeating: 0, count: Int(PATH_MAX))
    confstr(_CS_DARWIN_USER_TEMP_DIR, &dir, dir.count)
    return String(cString: dir)
}()
var waitingFile: String?

/// When that process started, or nil if it is gone.
private func started(_ pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
    return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
}

/// The app this session runs in: the first one up the parent processes. Under tmux they end at its server, so there the app
/// that started it, from the environment. Not that one first: VS Code opened with `code .` can carry the terminal's.
private func hostApp() -> URL? {
    var pid = getppid()
    while pid > 1 {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app.bundleURL }
        var info = proc_bsdshortinfo()   // the short one: it also reads `login`, which is root's
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 else { break }
        pid = pid_t(info.pbsi_ppid)
    }
    return env["__CFBundleIdentifier"].flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.bundleURL }
}

/// The live popups, on screen or queued, each with the moment it asked: its file's birth. A file is swept when its
/// process is gone, or when it is older than the process now wearing its number (a popup that died hard, long ago).
private func waiters() -> [(file: String, asked: Date)] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: tempDir)) ?? []
    return names.compactMap { name in
        guard name.hasPrefix("superpopup.waiting."), let pid = pid_t(name.dropFirst(19)) else { return nil }   // 19: the prefix's length
        let file = tempDir + name
        guard let asked = (try? FileManager.default.attributesOfItem(atPath: file))?[.creationDate] as? Date,
              let start = started(pid), start <= asked else { unlink(file); return nil }
        return (file, asked)
    }
}

/// Answers owed across all sessions: each popup on screen or queued counts the questions it still holds,
/// which is what its file says.
func pendingCount() -> Int {
    waiters().reduce(0) { $0 + max(1, Int((try? String(contentsOfFile: $1.file, encoding: .utf8)) ?? "") ?? 1) }
}

/// The queue is served in the order asked: a popup takes its turn only when none alive has waited longer.
func firstInLine() -> Bool {
    let all = waiters()
    // Without a file of its own (the temp folder refused it) it has no place to wait for: it goes when the screen is free,
    // as every popup did before the queue had an order. Waiting for a place it cannot prove would be waiting for ever.
    guard let me = all.first(where: { $0.file == waitingFile }) else { return true }
    return !all.contains { $0.asked < me.asked }
}

#if TESTING
private var marker: NSWindow?   // a recorder finds a process by its windows: this one is there before the popup's turn comes
#endif

func show(_ popup: Popup) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    #if TESTING
    if env["SUPERPOPUP_NOKEY"] != nil {
        marker = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        marker!.isOpaque = false; marker!.backgroundColor = .clear; marker!.ignoresMouseEvents = true; marker!.orderFrontRegardless()
    }
    #endif
    // Without an Edit menu, paste and friends do nothing in the reply field.
    let menu = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
    for (t, a, k) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
        edit.addItem(withTitle: t, action: Selector((a)), keyEquivalent: k)
    }
    item.submenu = edit; menu.addItem(item); app.mainMenu = menu

    // A new prompt in that session, or the session ending, makes this popup moot. Works while queued too.
    if !popup.session.isEmpty {
        // exitCode, not 0: a reply already given must still wake the session if this lands while the popup is closing.
        DistributedNotificationCenter.default().addObserver(forName: closeNote, object: popup.session, queue: .main) { _ in exit(exitCode) }
    }
    var offset: UInt64 = 0
    if let t = popup.transcript, let h = FileHandle(forReadingAtPath: t) {
        offset = (try? h.seekToEnd()) ?? 0
        offset = offset > 1_000_000 ? offset - 1_000_000 : 0
    }
    var carry = Data()
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        if !popup.orphan && getppid() == 1 { exit(0) }   // Claude Code is gone
        guard let t = popup.transcript, let h = FileHandle(forReadingAtPath: t) else { return }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: offset)) != nil, let new = try? h.readToEnd(), !new.isEmpty else { return }
        offset += UInt64(new.count); carry += new
        guard let cut = carry.lastIndex(of: 10) else { return }
        let lines = String(decoding: carry[..<cut], as: UTF8.self).components(separatedBy: "\n")
        carry = Data(carry[carry.index(after: cut)...])
        if popup.watch?.answered(after: lines) == true { exit(0) }
    }

    // Queue: one popup on screen at a time, in the order asked. The system drops the lock if a process dies.
    let lock = open(tempDir + "superpopup.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    waitingFile = tempDir + "superpopup.waiting.\(getpid())"
    // A new file each time: a leftover of a dead popup with this same number must not lend this one its birth.
    unlink(waitingFile!)
    FileManager.default.createFile(atPath: waitingFile!, contents: Data("\(popup.asks.count)".utf8))
    atexit { if let f = waitingFile { unlink(f) } }
    Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { timer in
        // Never open under someone's fingers: wait for a pause in typing.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        guard idle > 0.8, firstInLine(), lock < 0 || flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }
        timer.invalidate()
        presenter = Presenter(popup); presenter!.start()
    }
    app.run()
}

func present(_ popup: Popup, appear: Bool = true, top: NSScreen? = nil, onDock: (() -> Void)? = nil) -> Panel {
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.popup = popup
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let host = NSHostingView(rootView: PopupView(popup: popup, onDock: onDock, maxContent: screen.visibleFrame.height * 0.45))
    host.sizingOptions = [.intrinsicContentSize]
    // The card's view in a plain one: on the way to the notch a pane of glass goes under it (see Presenter.fly).
    let container = NSView(); container.wantsLayer = true
    container.addSubview(host)
    panel.contentView = container; panel.overMenuBar = true; panel.host = host
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false   // the blocks draw their own
    panel.level = .floating; panel.hidesOnDeactivate = false; panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.title = "Superpopup"

    // Anchored at the bottom left: the card grows upward.
    var origin = NSPoint(x: screen.visibleFrame.midX - 180 * popupScale - shadowPad, y: screen.visibleFrame.minY + 80 - shadowPad)
    if let s = store.array(forKey: "origin") as? [Double], s.count == 2,
       NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(NSRect(x: s[0], y: s[1], width: 360 * popupScale, height: 250)) }) {
        origin = NSPoint(x: s[0], y: s[1])
    }
    var resizing = false, stretched = false
    var pinned = top   // detached from the notch: hangs from the top centre and grows down, until dragged
    func target() -> NSRect {
        let size = host.fittingSize
        if let vf = pinned?.visibleFrame { origin = NSPoint(x: vf.midX - size.width / 2, y: vf.maxY + shadowPad - 12 - size.height) }
        return NSRect(origin: origin, size: size)
    }
    func fit() {
        let f = target()
        guard f.height > 0, f != panel.frame else { return }
        resizing = true; stretched = false
        host.frame = NSRect(origin: .zero, size: f.size)
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
        resizing = false
    }
    panel.fit = fit
    panel.pin = { pinned = $0 }
    panel.stretch = { f in
        stretched = true
        host.setFrameOrigin(NSPoint(x: panel.frame.minX - f.minX, y: panel.frame.minY - f.minY))
        panel.setFrame(f, display: true)
    }
    host.postsFrameChangedNotifications = true
    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in if !popup.holdLayout && panel.isVisible { fit() } }   // follows text and question changes; not once docked
    NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { _ in
        guard !resizing, !stretched, panel.frame.origin != origin else { return }
        pinned = nil
        origin = panel.frame.origin
        save("origin", [origin.x, origin.y])
    }
    host.layoutSubtreeIfNeeded(); fit()
    guard appear else { return panel }   // the presenter brings it in after a morph
    panel.alphaValue = 0
    panel.makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { fit(); panel.alphaValue = 1 }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { popup.live = true }
    return panel
}

#if TESTING
/// Window point in the middle of option row N (1-based), from the bottom: reply box, gap, rows.
func popupRow(_ panel: NSWindow, _ n: Int) -> NSPoint {
    let base: CGFloat = 104.s + 7.s + 4.5.s + 12.s
    let row: CGFloat = 25.s + 2.s
    return NSPoint(x: shadowPad + 120, y: shadowPad + base + row * CGFloat(3 - n))
}

var testNotch: NotchState?

/// Test builds only: SUPERPOPUP_KEYS="wait 1;type hello;return" drives the real window from inside.
enum Script {
    static func run(_ panelOf: @escaping () -> Panel, _ popup: Popup) {
        var panel: Panel { panelOf() }
        guard let script = env["SUPERPOPUP_KEYS"] else { return }
        let quiet = env["SUPERPOPUP_NOKEY"] != nil
        var at = 0.8
        func key(_ chars: String, _ code: UInt16) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                FileHandle.standardError.write(Data("key=\(panel.isKeyWindow) live=\(popup.live) fr=\(panel.firstResponder.map { "\(type(of: $0))" } ?? "nil") \(chars.debugDescription)\n".utf8))
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
            }
        }
        for step in script.components(separatedBy: ";") {
            let p = step.split(separator: " ", maxSplits: 1).map(String.init)
            switch p.first {
            case "wait": at += Double(p[1])!
            case "link": DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.open(popup.ask.links[0]) }; at += 0.3
            case "open": DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.openConversation() }; at += 0.3
            case "count": DispatchQueue.main.asyncAfter(deadline: .now() + at) { FileHandle.standardError.write(Data("count=\(Waiting.shared.count)\n".utf8)) }
            // Without the keyboard (SUPERPOPUP_NOKEY) the text is set, not typed: whoever is typing elsewhere keeps their keys.
            case "type": for c in p[1] { if quiet { DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.text.append(c) } } else { key(String(c), 0) }; at += 0.06 }
            case "return": if quiet { DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.send() } } else { key("\r", 36) }; at += 0.3
            case "esc": if quiet { DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.dismiss() } } else { key("\u{1b}", 53) }; at += 0.3
            case "drag":   // drag DX DY: press on the header, move, release
                let d = p[1].split(separator: " ").compactMap { Double($0) }
                DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                    let from = d.count > 2 ? popupRow(panel, Int(d[2])) : NSPoint(x: shadowPad + 30, y: panel.frame.height - shadowPad - 12)
                    let screen = panel.convertPoint(toScreen: from), before = panel.frame.origin
                    func send(_ t: NSEvent.EventType, _ k: Double) {
                        let pt = NSPoint(x: screen.x + d[0] * k - panel.frame.origin.x, y: screen.y + d[1] * k - panel.frame.origin.y)
                        NSApp.sendEvent(NSEvent.mouseEvent(with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                    }
                    send(.leftMouseDown, 0)
                    for k in 1...10 { send(.leftMouseDragged, Double(k) / 10) }
                    send(.leftMouseUp, 1)
                    FileHandle.standardError.write(Data("moved=\(panel.frame.origin.x - before.x),\(panel.frame.origin.y - before.y)\n".utf8))
                }
                at += 0.5
            case "dock", "detach":
                DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                    if p[0] == "dock" { presenter?.toNotch() } else { presenter?.toCard() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        FileHandle.standardError.write(Data("\(p[0]) notch=\(presenter?.inNotch ?? false) key=\(panel.isKeyWindow) app=\(NSApp.isActive) keywin=\(NSApp.keyWindow.map { "\($0.frame.size)" } ?? "none") visible=\(panel.isVisible) windows=\(NSApp.windows.filter(\.isVisible).count)\n".utf8))
                    }
                }
                at += 1.5
            case "minimize", "expand":
                let m = p[0] == "minimize"
                DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                    testNotch?.set(minimized: m)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        FileHandle.standardError.write(Data("\(p[0]) key=\(panel.isKeyWindow) frame=\(Int(panel.frame.width))x\(Int(panel.frame.height)) pending=\(Waiting.shared.count)\n".utf8))
                    }
                }
                at += 0.9
            case "click": let i = Int(p[1])! - 1; DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.click(i) }; at += 0.3
            default: break
            }
        }
    }
}
#endif
