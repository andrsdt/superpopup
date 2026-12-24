import AppKit

setvbuf(stdout, nil, _IONBF, 0)
let env = ProcessInfo.processInfo.environment
// ponytail: UserDefaults is the state store (mute, bypass, pending sentence, window position). It is already
// per-user, atomic across processes and needs no files of our own.
let store = UserDefaults(suiteName: "dev.superpopup")!

func save(_ key: String, _ value: Any?) {
    if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
    store.synchronize()
}

func isMuted(_ paths: [String]) -> Bool {
    paths.contains { path in
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while true {
            if store.bool(forKey: "muted." + url.path) { return true }
            if url.path == "/" { return false }
            url.deleteLastPathComponent()
        }
    }
}

let unattended = env["CLAUDE_CODE_SESSION_ATTENDED"] == "0" || (env["CLAUDE_CODE_ENTRYPOINT"] ?? "").hasPrefix("sdk")

func emit(_ json: JSON) {
    if let d = try? JSONSerialization.data(withJSONObject: json) { FileHandle.standardOutput.write(d) }
}

let instruction = """
The user has Superpopup installed: a small desktop popup for moments when you wait on them and they may be in another window.
They read it at a glance, between other work. It says in plain words what you need from them and nothing else: what you did, found or checked goes in your message.
A question you ask with AskUserQuestion pops up as you wrote it. Ask one plain sentence of at most \(questionWords) words that names the decision and makes sense alone, such as "Which ticket should the pull request carry?", and keep each option label to a few words. Say what led to the question in your message, before you ask.
As the last action of a turn, run `superpopup notify "<one sentence>"` when the turn leaves something waiting on the user that they were probably not watching: a long or unattended job finished, a pull request is ready or went green, a draft is ready to send, or you are blocked on them.
Do not run it when you just answered a question, for progress updates, when you use AskUserQuestion or need a permission (those pop up by themselves), or from a subagent.
The sentence is one plain sentence of at most \(sentenceWords) words, as you would say it aloud: what waits on them, such as "Pull request 12 is green and waits on your review." No markdown, paths, ids, quotes, or the characters $ ` \\ !.
When they act somewhere, such as a pull request, a ticket, a Slack draft or a page, put its full URL after the sentence, inside the same quotes: the popup shows it as a button that opens it, and leaves it out of the sentence and of its length.
A question or a sentence over its length is not shown. It comes back to you once, to be written shorter.
Whatever follows "The user replied from the popup:" (a hook message) or "The user said no and replied:" (a denied permission) was typed by the user in the popup. Treat it as their own message and act on it.
"""

/// Text over its length goes back to Claude to be rewritten, but never twice in a row: the next try of that kind (a question,
/// a sentence) is shown whatever its length, so a question can come late and never gets lost. A script's sentence has nobody
/// to rewrite it and is never sent back.
/// A text that fits takes the mark away as well, on purpose: it is the rewrite that was asked for, so the next over-long text
/// is a new one and goes back in its turn. Keeping the mark until the turn ends would let every later one through unread.
func sendsBack(_ note: String?, _ kind: String, _ session: String) -> Bool {
    let key = "sentback.\(kind)." + session, before = store.bool(forKey: key)
    let back = note != nil && !before
    if back != before { save(key, back ? true : nil) }
    return back
}

func runHook() {
    guard let input = try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? JSON,
          let event = input["hook_event_name"] as? String else { return }
    let session = input["session_id"] as? String ?? ""
    let cwd = input["cwd"] as? String ?? FileManager.default.currentDirectoryPath

    if event == "UserPromptSubmit" || event == "SessionEnd" {
        // A finished background task comes in as a prompt too. Nobody typed it: the popups and the sentence stay.
        // So do the marks below: it can land between a text going back and its rewrite, and that rewrite must be shown.
        if event == "UserPromptSubmit", (input["prompt"] as? String ?? "").hasPrefix("<task-notification>") { return }
        save("pending." + session, nil)
        // A text sent back and never tried again: what the user types next starts with the chance to rewrite intact.
        for kind in ["question", "sentence"] { save("sentback.\(kind)." + session, nil) }
        if event == "SessionEnd" { save("bypass." + session, nil) }
        DistributedNotificationCenter.default().postNotificationName(closeNote, object: session, userInfo: nil, deliverImmediately: true)
        return
    }
    if env["SUPERPOPUP"] == "0" || unattended || isMuted([cwd, env["CLAUDE_PROJECT_DIR"] ?? cwd]) { return }

    switch event {
    case "SessionStart":
        emit(["hookSpecificOutput": ["hookEventName": "SessionStart", "additionalContext": instruction]])

    // Only the length here: Claude Code asks nowhere else until this hook ends, so a popup now would hold back its own dialog.
    case "PreToolUse" where input["tool_name"] as? String == "AskUserQuestion":
        let note = longQuestion(questionAsks(input))
        if sendsBack(note, "question", session) {
            emit(["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": note!] as JSON])
        }

    case "PermissionRequest":
        let tool = input["tool_name"] as? String ?? ""
        let transcript = input["transcript_path"] as? String
        if tool == "AskUserQuestion" {   // before the bypass: that allows tools, it does not answer questions
            let asks = questionAsks(input)
            if asks.isEmpty { return }
            return show(Popup(asks: asks, cwd: cwd, session: session, transcript: transcript, watch: TranscriptWatch(input)) {
                emit(questionOutput(input, asks: asks, replies: $0))
            })
        }
        let (ask, choices) = permissionAsk(input)
        if isOwnNotify(input) || (store.bool(forKey: "bypass." + session) && tool != "ExitPlanMode") {
            return emit(permissionOutput(.picked([0]), choices).0)
        }
        show(Popup(asks: [ask], cwd: cwd, session: session, transcript: transcript, watch: TranscriptWatch(input)) {
            let (json, bypass) = permissionOutput($0[0], choices)
            if bypass { save("bypass." + session, true) }
            emit(json)
        })

    case "Stop":
        guard let text = store.string(forKey: "pending." + session) else { return }
        save("pending." + session, nil)
        let (body, links) = splitLinks(text)
        show(Popup(asks: [Ask(body: body, links: links)], cwd: cwd, session: session) {
            guard case .text(let reply)? = $0.first else { return }
            // asyncRewake: exit code 2 wakes the idle session with what is on stderr.
            FileHandle.standardError.write(Data("The user replied from the popup: \(reply)\n".utf8))
            exitCode = 2   // the popup exits with it once its closing animation ends
        })
    default: return
    }
}

func notify(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let cwd = FileManager.default.currentDirectoryPath
    if text.isEmpty || env["SUPERPOPUP"] == "0" || isMuted([cwd]) { return }
    if let session = env["CLAUDE_CODE_SESSION_ID"], !unattended {
        let note = longSentence(text)
        if sendsBack(note, "sentence", session) { FileHandle.standardError.write(Data((note! + "\n").utf8)); exit(1) }
        save("pending." + session, text)          // the Stop hook shows it when the turn really ends
    } else {                                      // scheduled job, script, headless run: nobody to reply to
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["show", text]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try? p.run()
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "hook": runHook()
case "notify":
    notify(args.count > 1 ? args[1...].joined(separator: " ") : String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self))
case "show":
    let (body, links) = splitLinks(args.dropFirst().joined(separator: " "))
    show(Popup(asks: [Ask(body: body, canReply: false, links: links)], cwd: FileManager.default.currentDirectoryPath, session: "", orphan: true) { _ in })
case "toggle":
    let key = "muted." + URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.path
    let mute = args.count > 1 && ["on", "off"].contains(args[1]) ? args[1] == "off" : !store.bool(forKey: key)
    save(key, mute ? true : nil)
    print("Superpopup: \(mute ? "OFF" : "ON") in this folder")
case "--selftest": exit(selftest())
default:
    print("""
    usage: superpopup notify "text"     pop up a sentence (also reads stdin)
           superpopup toggle [on|off]   mute or unmute the current folder
           superpopup hook              Claude Code hook, reads JSON on stdin
    """)
}
