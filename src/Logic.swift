// Pure decisions: hook JSON in, what to show, hook JSON out. No UI here, so `--selftest` covers it.
import Foundation

typealias JSON = [String: Any]

/// One screen of the popup.
struct Ask {
    var title = ""
    var body = ""
    var code = ""
    var options: [String] = []
    var tips: [String] = []
    var multi = false
    var isPermission = false
    var canReply = true
    var links: [Link] = []
}

struct Link: Equatable { let label: String; let url: URL }

/// Pulls the web links out of a sentence: what is left reads on its own, and each link becomes a button.
func splitLinks(_ text: String) -> (String, [Link]) {
    guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return (text, []) }
    var rest = text, links: [Link] = []
    for m in d.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        guard let url = m.url, url.scheme == "https" || url.scheme == "http", let r = Range(m.range, in: rest) else { continue }
        // "is green: <link>" reads "is green", so a colon or dash that introduced the link goes with it.
        let before = rest[..<r.lowerBound].replacingOccurrences(of: #"[\s:\-–—]+$"#, with: "", options: .regularExpression)
        rest = before + " " + rest[r.upperBound...]
        if !links.contains(where: { $0.url == url }) { links.insert(Link(label: linkLabel(url), url: url), at: 0) }
    }
    rest = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"\s+([.,;:!?)])"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"\(\)|[\s:(]+$"#, with: "", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return (rest, Array(links.prefix(3)))
}

/// What the button says, as short as a hint: #571, TICKET-9, Slack, else the site.
func linkLabel(_ url: URL) -> String {
    let p = url.pathComponents, host = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
    if host == "github.com", p.count >= 5 {
        switch p[3] { case "pull", "issues": return "#\(p[4])"; case "actions": return "Actions"; default: break }
    }
    if host.hasSuffix("atlassian.net"), let i = p.firstIndex(of: "browse"), i + 1 < p.count { return p[i + 1] }
    if host.hasSuffix("slack.com") { return "Slack" }
    return host
}

/// Where the conversation behind a popup is. The Claude app opens it by its own id; anywhere else, `host`, the app it runs in, is
/// all there is to bring forward: a terminal has no way to name one of its tabs.
/// The link is undocumented: read in the Claude app 19.56994, whose own Dock menu uses it. Its sibling /needs-input opens another
/// conversation when this one is not marked as waiting, and claude://resume may offer to import the session.
func conversationURL(_ env: [String: String], host: URL?) -> URL? {
    guard env["CLAUDE_CODE_ENTRYPOINT"] == "claude-desktop", let id = env["CLAUDE_CODE_HOST_SESSION_ID"],
          id.range(of: #"\Alocal_[A-Za-z0-9-]{1,64}\z"#, options: .regularExpression) != nil else { return host }
    return URL(string: "claude://code/continue?session=" + id)
}

enum Reply: Equatable {
    case picked([Int])          // zero-based option indexes
    case text(String)
    case mixed([Int], String)   // multi-select plus free text
}

/// What Send means for the typed text and the toggled rows. nil: nothing valid to send yet.
func parseReply(_ raw: String, toggled: Set<Int>, ask: Ask) -> Reply? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return toggled.isEmpty ? nil : .picked(toggled.sorted()) }
    let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    let numbers = parts.compactMap { Int($0) }
    let allNumbers = !parts.isEmpty && numbers.count == parts.count
    if allNumbers, numbers.count == 1 || ask.multi, numbers.allSatisfy({ (1...max(ask.options.count, 1)).contains($0) }), !ask.options.isEmpty {
        return .picked(toggled.union(numbers.map { $0 - 1 }).sorted())
    }
    // A mistyped number must not turn into a denial with the message "7".
    if allNumbers && ask.isPermission { return nil }
    return toggled.isEmpty ? .text(text) : .mixed(toggled.sorted(), text)
}

// MARK: Questions

func questionAsks(_ input: JSON) -> [Ask] {
    let questions = (input["tool_input"] as? JSON)?["questions"] as? [JSON] ?? []
    return questions.map { q in
        let options = q["options"] as? [JSON] ?? []
        let (body, links) = splitLinks(q["question"] as? String ?? "")
        return Ask(title: q["header"] as? String ?? "", body: body,
                   options: options.map { $0["label"] as? String ?? "" },
                   tips: options.map { $0["description"] as? String ?? "" },
                   multi: q["multiSelect"] as? Bool ?? false, links: links)
    }
}

func questionOutput(_ input: JSON, asks: [Ask], replies: [Reply]) -> JSON {
    var answers: [String: String] = [:]
    var updated = input["tool_input"] as? JSON ?? [:]
    // Keyed by the question as Claude wrote it: the popup shows it without its links, and that text is not the key.
    let keys = (updated["questions"] as? [JSON] ?? []).map { $0["question"] as? String ?? "" }
    for (key, (ask, reply)) in zip(keys, zip(asks, replies)) {
        switch reply {
        case .picked(let i): answers[key] = i.map { ask.options[$0] }.joined(separator: ", ")
        case .text(let t): answers[key] = t
        case .mixed(let i, let t): answers[key] = (i.map { ask.options[$0] } + [t]).joined(separator: ", ")
        }
    }
    updated["answers"] = answers
    return ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow", "updatedInput": updated] as JSON] as JSON]
}

// MARK: Length

/// The popup is read at a glance, so what Claude writes for it has a length in words. The instruction states both numbers.
let questionWords = 20, sentenceWords = 15

/// The words the popup would show: the text without its links, which become buttons.
func words(_ text: String) -> Int { splitLinks(text).0.split(whereSeparator: \.isWhitespace).count }

/// What Claude reads when its question goes back to be rewritten. nil: every question fits.
func longQuestion(_ asks: [Ask]) -> String? {
    guard let n = asks.map({ words($0.body) }).max(), n > questionWords else { return nil }
    return "Superpopup did not show this: at \(n) words the question is too long to read at a glance. Say what you found in your message, then ask again in one plain sentence of at most \(questionWords) words that names the decision."
}

/// The same for the sentence of `superpopup notify`.
func longSentence(_ text: String) -> String? {
    let n = words(text)
    guard n > sentenceWords else { return nil }
    return "Superpopup did not keep this: at \(n) words the sentence is too long to read at a glance. Run it again with one plain sentence of at most \(sentenceWords) words: only what waits on the user."
}

// MARK: Permissions

enum Choice { case allow(echo: JSON?), always(JSON), bypass, deny }

func permissionAsk(_ input: JSON) -> (Ask, [Choice]) {
    let tool = input["tool_name"] as? String ?? "Tool"
    let args = input["tool_input"] as? JSON ?? [:]
    func str(_ key: String) -> String { args[key] as? String ?? "" }
    var ask = Ask(isPermission: true)

    if tool == "ExitPlanMode" {
        ask.title = "Plan ready"
        ask.body = str("plan").isEmpty ? "Approve the plan?" : str("plan")
        ask.options = ["Yes", "No"]
        return (ask, [.allow(echo: args), .deny])   // a plain allow is ignored here, the input must come back with it
    }
    switch tool {
    case "Bash":
        ask.title = "Bash command"; ask.body = "Run command?"; ask.code = str("command")
    case "Edit":
        ask.title = "Edit file"; ask.body = str("file_path")
        ask.code = (str("old_string").components(separatedBy: "\n").map { "- " + $0 }
            + str("new_string").components(separatedBy: "\n").map { "+ " + $0 }).joined(separator: "\n")
    case "Write":
        ask.title = "Write file"; ask.body = str("file_path"); ask.code = str("content")
    default:
        ask.title = prettyTool(tool); ask.body = "Allow this tool?"
        if !args.isEmpty, let d = try? JSONSerialization.data(withJSONObject: args, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            ask.code = String(decoding: d, as: UTF8.self)
        }
    }
    var choices: [Choice] = [.allow(echo: nil)]
    ask.options = ["Yes"]
    for s in input["permission_suggestions"] as? [JSON] ?? [] {
        choices.append(.always(s)); ask.options.append(suggestionLabel(s))
    }
    choices += [.bypass, .deny]
    ask.options += ["Bypass permissions for this session", "No"]
    return (ask, choices)
}

/// mcp__claude_ai_Slack__slack_search_users -> slack_search_users (claude_ai_Slack)
func prettyTool(_ name: String) -> String {
    let parts = name.components(separatedBy: "__")
    return parts.count >= 3 && parts[0] == "mcp" ? "\(parts[2...].joined(separator: "__")) (\(parts[1]))" : name
}

func suggestionLabel(_ s: JSON) -> String {
    let scope = s["destination"] as? String == "session" ? " (this session)" : ""
    switch s["type"] as? String {
    case "setMode": return "Switch to \(s["mode"] as? String ?? "another") mode" + scope
    case "addDirectories": return "Always allow access to " + (s["directories"] as? [String] ?? []).joined(separator: ", ") + scope
    default:
        let rules = (s["rules"] as? [JSON] ?? []).map { r -> String in
            let content = r["ruleContent"] as? String ?? ""
            return content.isEmpty ? prettyTool(r["toolName"] as? String ?? "") : content
        }
        return "Always allow " + rules.joined(separator: ", ") + scope
    }
}

func permissionOutput(_ reply: Reply, _ choices: [Choice]) -> (JSON, bypass: Bool) {
    var decision: JSON = ["behavior": "deny", "message": "The user said no from the popup."]
    var bypass = false
    switch reply {
    case .text(let t), .mixed(_, let t): decision["message"] = "The user said no and replied: \(t)"
    case .picked(let i):
        switch choices[i[0]] {
        case .allow(let echo):
            decision = ["behavior": "allow"]
            if let echo { decision["updatedInput"] = echo }
        case .always(let s): decision = ["behavior": "allow", "updatedPermissions": [s]]
        case .bypass: decision = ["behavior": "allow"]; bypass = true
        case .deny: break
        }
    }
    return (["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision] as JSON], bypass)
}

/// Claude running our own notify command should not itself raise a permission popup.
/// Only one literal quoted argument counts: anything the shell could expand or chain does not.
func isOwnNotify(_ input: JSON) -> Bool {
    guard input["tool_name"] as? String == "Bash",
          let command = (input["tool_input"] as? JSON)?["command"] as? String else { return false }
    return command.range(of: #"\Asuperpopup notify( ("[^"$`\\!\n]*"|'[^'\n]*'))+\z"#, options: .regularExpression) != nil
}

// MARK: Answered in the terminal

/// Claude Code does not tell a permission hook that the user said yes, or answered the question, in the terminal.
/// The transcript does: the tool call gets a result. Feed it new lines, it says when that happened.
/// ponytail: the result lands when the tool ends, so a long command keeps a stale popup until then (esc closes it).
struct TranscriptWatch {
    let tool: String
    let args: NSDictionary
    private var open: Set<String> = [], seen = false

    init(_ input: JSON) {
        tool = input["tool_name"] as? String ?? ""
        args = Self.known(tool, input["tool_input"] as? JSON ?? [:])
    }

    /// What tells one call from another. A question goes by its text: the hook gets it with the fields Claude left out filled in
    /// (multiSelect), the transcript has it as Claude wrote it.
    private static func known(_ tool: String, _ args: JSON) -> NSDictionary {
        guard tool == "AskUserQuestion" else { return args as NSDictionary }
        return ["questions": (args["questions"] as? [JSON] ?? []).map { $0["question"] as? String ?? "" }]
    }

    mutating func answered(after lines: [String]) -> Bool {
        for line in lines where line.contains("\"tool_use\"") || line.contains("\"tool_result\"") {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? JSON,
                  let blocks = (row["message"] as? JSON)?["content"] as? [JSON] else { continue }
            for b in blocks {
                if b["type"] as? String == "tool_use", b["name"] as? String == tool, let id = b["id"] as? String,
                   args == Self.known(tool, b["input"] as? JSON ?? [:]) { open.insert(id) }
                if b["type"] as? String == "tool_result", let id = b["tool_use_id"] as? String { open.remove(id) }
            }
        }
        if !open.isEmpty { seen = true }
        return seen && open.isEmpty
    }
}

// MARK: Self-test

func selftest() -> Int32 {
    var failed: Int32 = 0
    func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL", what); failed = 1 } }
    func dig(_ j: JSON, _ path: String...) -> Any? { path.reduce(j as Any?) { ($0 as? JSON)?[$1] } }

    let q: JSON = ["tool_input": ["questions": [
        ["question": "Which?", "header": "H", "multiSelect": false, "options": [["label": "A", "description": "a"], ["label": "B"]]],
        ["question": "Many?", "multiSelect": true, "options": [["label": "X"], ["label": "Y"], ["label": "Z"]]]]]]
    let asks = questionAsks(q)
    check(parseReply("2", toggled: [], ask: asks[0]) == .picked([1]), "number picks")
    check(parseReply(" ", toggled: [], ask: asks[0]) == nil, "empty sends nothing")
    check(parseReply("3", toggled: [], ask: asks[0]) == .text("3"), "out of range is free text in a question")
    check(parseReply("0", toggled: [], ask: asks[0]) == .text("0"), "zero is not an option")
    check(parseReply("1,2", toggled: [], ask: asks[0]) == .text("1,2"), "lists only in multi-select")
    check(parseReply("3, 1", toggled: [], ask: asks[1]) == .picked([0, 2]), "multi numbers")
    check(parseReply("", toggled: [1], ask: asks[1]) == .picked([1]), "multi toggles")
    check(parseReply("hey", toggled: [1], ask: asks[1]) == .mixed([1], "hey"), "multi plus text")
    let out = questionOutput(q, asks: asks, replies: [.text("neither"), .picked([0, 2])])
    let answers = dig(out, "hookSpecificOutput", "decision", "updatedInput", "answers") as? [String: String]
    check(answers == ["Which?": "neither", "Many?": "X, Z"], "answers")
    check((dig(out, "hookSpecificOutput", "decision", "updatedInput", "questions") as? [JSON])?.count == 2, "questions echoed")
    let linked: JSON = ["tool_input": ["questions": [["question": "Merge https://github.com/a/b/pull/7 now?", "options": [["label": "Yes"], ["label": "No"]]]]]]
    let linkedOut = questionOutput(linked, asks: questionAsks(linked), replies: [.picked([0])])
    check(dig(linkedOut, "hookSpecificOutput", "decision", "updatedInput", "answers") as? [String: String] == ["Merge https://github.com/a/b/pull/7 now?": "Yes"], "a question with a link keeps its own text as the key")

    let twenty = Array(repeating: "word", count: questionWords).joined(separator: " ")
    func asking(_ text: String) -> [Ask] { questionAsks(["tool_input": ["questions": [["question": "Which?"], ["question": text]]]]) }
    check(words("Merge https://github.com/a/b/pull/7 now?") == 2, "a link is not a word")
    check(longQuestion(asking(twenty)) == nil, "a question at the limit fits")
    check(longQuestion(asking(twenty + " more?"))?.contains("at \(questionWords + 1) words") == true, "the longest question decides, and the note says its length")
    check(longSentence(twenty) != nil && longSentence("Pull request 12 is green and waits on your review. https://github.com/a/b/pull/12") == nil, "a sentence has its own length")

    let rule: JSON = ["type": "addRules", "behavior": "allow", "rules": [["toolName": "Bash", "ruleContent": "ls *"]]]
    let p: JSON = ["tool_name": "Bash", "tool_input": ["command": "ls"], "permission_suggestions": [rule]]
    let (pa, choices) = permissionAsk(p)
    check(pa.options == ["Yes", "Always allow ls *", "Bypass permissions for this session", "No"], "permission rows")
    func decide(_ r: Reply) -> (JSON, Bool) { let o = permissionOutput(r, choices); return (dig(o.0, "hookSpecificOutput", "decision") as! JSON, o.bypass) }
    check(decide(.picked([0])).0["behavior"] as? String == "allow" && !decide(.picked([0])).1, "yes")
    check((decide(.picked([1])).0["updatedPermissions"] as? [JSON])?.count == 1, "always")
    check(decide(.picked([2])).1, "bypass")
    check(decide(.picked([3])).0["behavior"] as? String == "deny", "no")
    check(decide(.text("use rg")).0["message"] as? String == "The user said no and replied: use rg" && decide(.text("x")).0["behavior"] as? String == "deny", "deny with message")
    check(parseReply("9", toggled: [], ask: pa) == nil, "mistyped number never decides a permission")
    check(permissionAsk(["tool_name": "ExitPlanMode", "tool_input": ["plan": "P"]]).0.options == ["Yes", "No"], "plan has no bypass")

    func own(_ c: String) -> Bool { isOwnNotify(["tool_name": "Bash", "tool_input": ["command": c]]) }
    check(own(#"superpopup notify "PR 12 is green.""#) && own("superpopup notify 'It''s'") == false, "own notify")
    for bad in [#"superpopup notify "$(rm -rf x)""#, #"superpopup notify "a"; rm x"#, "superpopup notify \"a\"\nrm x", "superpopup notify \"`id`\"", "superpopup notify 'a' && id", "superpopup notify \"a\"\n"] {
        check(!own(bad), "not auto-allowed: \(bad)")
    }

    let (said, links) = splitLinks("Pull request 571 is green: https://github.com/acme-co/x/pull/571 and TICKET-9 https://teams.atlassian.net/browse/TICKET-9.")
    check(said == "Pull request 571 is green and TICKET-9.", "sentence without links: \(said)")
    check(links.map(\.label) == ["#571", "TICKET-9"], "link labels: \(links.map(\.label))")
    check(splitLinks("Nothing to open.").1.isEmpty, "no links")
    check(own(#"superpopup notify "PR 12 is green." "https://github.com/a/b/pull/12""#), "own notify with a link")

    let app = URL(fileURLWithPath: "/Applications/Some.app")
    func place(_ id: String?, _ entry: String = "claude-desktop") -> String? {
        conversationURL(["CLAUDE_CODE_ENTRYPOINT": entry, "CLAUDE_CODE_HOST_SESSION_ID": id].compactMapValues { $0 }, host: app)?.absoluteString
    }
    check(place("local_12ab-CD") == "claude://code/continue?session=local_12ab-CD", "the Claude app opens the conversation")
    for bad in [nil, "", "12ab", "local_", "local_a&source=x", "local_a\n", "local_" + String(repeating: "a", count: 65)] {
        check(place(bad) == app.absoluteString, "no link from the id \(bad ?? "nil")")
    }
    check(place("local_12ab", "cli") == app.absoluteString, "a terminal session goes to its app")
    check(conversationURL([:], host: nil) == nil, "nowhere to go")

    func use(_ id: String) -> String { #"{"message":{"content":[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"ls"}}]}}"# }
    func result(_ id: String) -> String { #"{"message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)"}]}}"# }
    var w = TranscriptWatch(p)
    check(!w.answered(after: [use("old"), result("old")]), "an older identical call does not count")
    check(!w.answered(after: [use("new")]), "still waiting")
    check(w.answered(after: [result("new")]), "answered in the terminal")
    var wq = TranscriptWatch(["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Which?", "multiSelect": false]]]])
    check(!wq.answered(after: [#"{"message":{"content":[{"type":"tool_use","id":"q","name":"AskUserQuestion","input":{"questions":[{"question":"Which?"}]}}]}}"#])
        && wq.answered(after: [result("q")]), "a question answered in the terminal, with a field Claude left out")

    if failed == 0 { print("selftest OK") }
    return failed
}
