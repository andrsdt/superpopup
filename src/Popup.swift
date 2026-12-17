import SwiftUI
import AppKit

let closeNote = Notification.Name("dev.superpopup.close")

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
    func dismiss() { if live { exit(0) } }   // no output: Claude Code shows its normal prompt

    private func finish(_ r: Reply) {
        replies.append(r)
        if replies.count == asks.count { onAnswer(replies); exit(0) }
        text = ""; toggled = []; index += 1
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

// MARK: Look. Sizes and colors are measured from captures of the original.

struct Block: ViewModifier {   // dark rounded slab with a dark rim and a faint inner line
    var fill: Color, radius: CGFloat, rim = true
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(fill, in: shape)
            .overlay(shape.inset(by: 1).stroke(.white.opacity(rim ? 0.13 : 0), lineWidth: 0.5))
            .overlay(shape.strokeBorder(Color(0x161615).opacity(rim ? 1 : 0), lineWidth: 0.75))
            .clipShape(shape)
    }
}

struct Keycap: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(0xdededd))
            .padding(.horizontal, 3).frame(minWidth: 15, minHeight: 15)
            .background(Color(0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
    }
}

struct Logo: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color(0xd07a5b)).frame(width: 14, height: 14)
            .overlay { ForEach(0..<6) { i in Capsule().fill(.white).frame(width: 0.9, height: 10).rotationEffect(.degrees(Double(i) * 30)) } }
    }
}

struct OptionRow: View {
    @ObservedObject var popup: Popup
    let i: Int
    let last: Bool
    @State private var hover = false
    var body: some View {
        let on = popup.toggled.contains(i)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: last ? 13 : 6, bottomTrailingRadius: last ? 13 : 6, topTrailingRadius: 6, style: .continuous)
        Button { popup.click(i) } label: {
            HStack(spacing: 8) {
                Text(popup.ask.options[i]).font(.system(size: 10)).tracking(-0.03).foregroundStyle(Color(on ? 0xffffff : 0xcacac9))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(0xf9ae66)) }
                Keycap(label: "\(i + 1)")
            }
            .padding(.leading, 7).padding(.trailing, 6.5).padding(.vertical, 5).frame(minHeight: 25)
            .background(Color(hover || on ? 0x3f3f3e : 0x2f2f2e), in: shape).contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(i < popup.ask.tips.count ? popup.ask.tips[i] : "")
        .accessibilityLabel("\(i + 1), \(popup.ask.options[i])").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct CodeBlock: View {
    let code: String
    let isShell: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(colored).font(.system(size: 11.25, design: .monospaced)).padding(.top, 1.5).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string) }
                .buttonStyle(.plain).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Color(0xbbbbbb))
                .padding(.horizontal, 5).frame(height: 17).background(Color(0x494948), in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.leading, 10.5).padding(.trailing, 5).padding(.vertical, 5.5).frame(minHeight: 28)
        .background(Color(0x4e4d4c), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
    @FocusState private var focused: Bool
    @State private var contentHeight: CGFloat = 0
    let maxContent: CGFloat

    var body: some View {
        let ask = popup.ask
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Logo()
                Text(popup.header).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Color(0xeeeeee)).lineLimit(1)
            }
            .padding(.leading, 10).padding(.trailing, 9.5).frame(height: 28.5).modifier(Block(fill: Color(0x393837), radius: 13))

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        if !ask.title.isEmpty { Text(ask.title).font(.system(size: 11.5, weight: .semibold)) }
                        if !ask.body.isEmpty { Text(ask.body).font(.system(size: 11.5)).tracking(-0.05).lineSpacing(0.5).textSelection(.enabled) }
                        if !ask.code.isEmpty { CodeBlock(code: ask.code, isShell: ask.title == "Bash command").padding(.trailing, 14) }
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13.5).padding(.top, 14).padding(.bottom, ask.options.isEmpty ? 28.5 : ask.code.isEmpty ? 14 : 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: min(contentHeight, maxContent)).scrollDisabled(contentHeight <= maxContent)
                .scrollIndicators(contentHeight <= maxContent ? .never : .automatic)
                if !ask.options.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(ask.options.indices, id: \.self) { OptionRow(popup: popup, i: $0, last: $0 == ask.options.count - 1) }
                    }
                    .padding(.horizontal, 5).padding(.bottom, 4.5)
                }
            }
            .modifier(Block(fill: Color(0x393837), radius: 18))

            VStack(spacing: 0) {
                TextField("", text: $popup.text, prompt: Text(placeholder).foregroundColor(Color(0x9b9a9a)), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 10.5)).foregroundStyle(.white).lineLimit(1...3)
                    .focused($focused).disabled(!ask.canReply)
                    .padding(.horizontal, 18.5).padding(.top, 15).frame(maxHeight: .infinity, alignment: .top)
                HStack(spacing: 5) {
                    Text("Claude Code").foregroundStyle(Color(0x8b8b8a))
                    Spacer()
                    Button { popup.dismiss() } label: { HStack(spacing: 5) { Text("Dismiss").foregroundStyle(Color(0x8b8b8a)); Text("esc").font(.system(size: 8, weight: .semibold)).foregroundStyle(Color(0xdededd))
                        .padding(.leading, 2.5).frame(width: 25, height: 15, alignment: .leading)
                        .background(Color(0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)) } }
                    Button { popup.send() } label: { HStack(spacing: 5) { Text("Send").foregroundStyle(Color(popup.pending == nil ? 0x5a5a59 : 0xdededd)); Image(systemName: "return").font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(Color(popup.pending == nil ? 0x7a7a79 : 0xdededd)).frame(width: 15, height: 15)
                        .background(Color(popup.pending == nil ? 0x383837 : 0x4f4f4f), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)) } }
                        .padding(.leading, 5)
                }
                .buttonStyle(.plain).font(.system(size: 10.5)).padding(.leading, 12).padding(.trailing, 10).frame(height: 30)
                .background(Color(0x2b2a29), in: UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 13, bottomTrailingRadius: 13, topTrailingRadius: 5, style: .continuous))
                .padding(.horizontal, 6).padding(.bottom, 5)
            }
            .frame(height: 104).modifier(Block(fill: Color(0x353433), radius: 18, rim: false))
        }
        .frame(width: 359.5).fixedSize().environment(\.colorScheme, .dark)
        .onAppear { focused = true }.onChange(of: popup.index) { focused = true }
    }

    private var placeholder: String {
        if !popup.ask.canReply { return "Nothing to answer here." }
        if popup.ask.multi { return "Reply with numbers (e.g. 1,3) or type your answer." }
        return popup.ask.options.isEmpty ? "Type what you want changed." : "Reply with a number (e.g. 1) or type your answer."
    }
}

// MARK: Window

final class Panel: NSPanel {
    var popup: Popup!
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown {
            let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
            if !popup.live { return }
            if e.keyCode == 53 { return popup.dismiss() }
            if (e.keyCode == 36 || e.keyCode == 76) && !composing && !e.modifierFlags.contains(.shift) { return popup.send() }
        }
        super.sendEvent(e)
    }
}

func show(_ popup: Popup) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // Without an Edit menu, paste and friends do nothing in the reply field.
    let menu = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
    for (t, a, k) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
        edit.addItem(withTitle: t, action: Selector((a)), keyEquivalent: k)
    }
    item.submenu = edit; menu.addItem(item); app.mainMenu = menu

    // A new prompt in that session, or the session ending, makes this popup moot. Works while queued too.
    if !popup.session.isEmpty {
        DistributedNotificationCenter.default().addObserver(forName: closeNote, object: popup.session, queue: .main) { _ in exit(0) }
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

    // Queue: one popup on screen at a time. The system drops the lock if a process dies.
    var dir = [CChar](repeating: 0, count: Int(PATH_MAX))
    confstr(_CS_DARWIN_USER_TEMP_DIR, &dir, dir.count)
    let lock = open(String(cString: dir) + "superpopup.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    var panel: Panel?
    Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { timer in
        // Never open under someone's fingers: wait for a pause in typing.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        guard idle > 0.8, lock < 0 || flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }
        timer.invalidate()
        panel = present(popup)
    }
    withExtendedLifetime(panel) { app.run() }
}

private func present(_ popup: Popup) -> Panel {
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.popup = popup
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let host = NSHostingView(rootView: PopupView(popup: popup, maxContent: screen.visibleFrame.height * 0.45))
    host.sizingOptions = [.intrinsicContentSize]
    panel.contentView = host
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
    panel.level = .floating; panel.hidesOnDeactivate = false; panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.title = "Superpopup"

    // Anchored at the bottom left: the card grows upward.
    var origin = NSPoint(x: screen.visibleFrame.midX - 180, y: screen.visibleFrame.minY + 80)
    if let s = store.array(forKey: "origin") as? [Double], s.count == 2,
       NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(NSRect(x: s[0], y: s[1], width: 360, height: 250)) }) {
        origin = NSPoint(x: s[0], y: s[1])
    }
    var resizing = false
    func fit() {
        let size = host.fittingSize
        guard size.height > 0, size != panel.frame.size else { return }
        resizing = true
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
        resizing = false
    }
    host.postsFrameChangedNotifications = true
    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in fit() }   // follows text and question changes
    NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { _ in
        guard !resizing, panel.frame.origin != origin else { return }
        origin = panel.frame.origin
        save("origin", [origin.x, origin.y])
    }
    host.layoutSubtreeIfNeeded(); fit()
    panel.alphaValue = 0
    panel.makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { fit(); panel.alphaValue = 1 }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { popup.live = true }
    #if TESTING
    Script.run(panel, popup)
    #endif
    return panel
}

#if TESTING
/// Test builds only: SUPERPOPUP_KEYS="wait 1;type hello;return" drives the real window from inside.
enum Script {
    static func run(_ panel: Panel, _ popup: Popup) {
        guard let script = env["SUPERPOPUP_KEYS"] else { return }
        var at = 0.8
        func key(_ chars: String, _ code: UInt16) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                FileHandle.standardError.write(Data("key=\(panel.isKeyWindow) \(chars.debugDescription)\n".utf8))
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
            }
        }
        for step in script.components(separatedBy: ";") {
            let p = step.split(separator: " ", maxSplits: 1).map(String.init)
            switch p.first {
            case "wait": at += Double(p[1])!
            case "type": for c in p[1] { key(String(c), 0); at += 0.06 }
            case "return": key("\r", 36); at += 0.3
            case "esc": key("\u{1b}", 53); at += 0.3
            case "click": let i = Int(p[1])! - 1; DispatchQueue.main.asyncAfter(deadline: .now() + at) { popup.click(i) }; at += 0.3
            default: break
            }
        }
    }
}
#endif
