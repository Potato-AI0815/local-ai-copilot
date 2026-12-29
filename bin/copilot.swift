import Cocoa
import Carbon.HIToolbox

// Local AI Copilot — floating result panel
// Hotkeys: Ctrl+Option+Z 译中 | Ctrl+Option+Y 译英 | Ctrl+Option+P SCI润色 | Ctrl+Option+E 扩写
//          Ctrl+Option+S 名词解释(先确认：默认本地 explain.md；可选单次联网) | Ctrl+Option+O 截图翻译
// Flow: Cmd+C captures selection -> localhost:8000 Qwen -> floating panel near cursor
//       panel stays until you copy the result (or press Esc / click elsewhere)
// 网络说明：仅 S 键在用户于确认框显式点按「联网检索一次」时联网，且仅本次有效，
//       仅向 Wikipedia / DuckDuckGo / PubMed 发送所选词语本身；其余任务不做网页检索，推理仍会调用配置的模型端点

let TASKS: [Int: (String, String)] = [
    1: ("trans_zh.md",    "译为中文"),
    2: ("sci_polish.md",  "润色"),
    3: ("expand.md",      "扩写"),
    4: ("trans_en.md",    "译为英文"),
    5: ("explain.md",      "名词解释"),
    6: ("image_ocr.md",   "截图翻译"),
]

let promptsDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("LocalAI/prompts")
var hotkeyTable: [UInt32: String] = [:]
var eventHandler: EventHandlerRef?
var activePanel: NSPanel?
var outsideClickMonitor: Any?
var escMonitor: Any?

func loadPrompt(_ file: String) -> String {
    (try? String(contentsOf: promptsDir.appendingPathComponent(file), encoding: .utf8)) ?? ""
}

let logFile = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("LocalAI/logs/copilot.log")

func logLine(_ s: String) {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss"
    let line = "[\(df.string(from: Date()))] \(s)\n"
    if let h = try? FileHandle(forWritingTo: logFile) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        h.closeFile()
    } else {
        try? line.data(using: .utf8)!.write(to: logFile)
    }
}

func captureSelection() -> String {
    let pb = NSPasteboard.general
    let before = pb.changeCount
    usleep(120_000) // 等快捷键完全释放，避免干扰
    let src = CGEventSource(stateID: .combinedSessionState)
    let kd = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true) // C
    kd?.flags = .maskCommand
    let ku = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false)
    ku?.flags = .maskCommand
    kd?.post(tap: .cghidEventTap)
    usleep(40_000)
    ku?.post(tap: .cghidEventTap)
    // 最长等待 2 秒，慢应用也能完成复制
    for _ in 0..<40 {
        usleep(50_000)
        if pb.changeCount != before {
            usleep(150_000) // 大文本复制需要额外落盘时间
            if let s = pb.string(forType: .string), !s.isEmpty { return s }
        }
    }
    return "" // 明确失败，绝不用旧剪贴板内容顶替
}

// ---- 可配置项（读取 ~/LocalAI/config.json，缺省值如下）----
let CFG: [String: Any] = {
    let p = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("LocalAI/config.json")
    if let d = try? Data(contentsOf: p),
       let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
        return j
    }
    return [:]
}()
func cfgStr(_ k: String, _ def: String) -> String { CFG[k] as? String ?? def }
let TEXT_URL = cfgStr("text_url", "http://127.0.0.1:8000")
let TEXT_MODEL = cfgStr("text_model", "Qwen3.5-9B")
let API_KEY = cfgStr("api_key", "local")
let PROXY_ADDR = cfgStr("proxy_socks5", "127.0.0.1:10886") // 置空 "" 可禁用代理通道

let proxyArgs: [String] = PROXY_ADDR.isEmpty ? [] : ["--socks5-hostname", PROXY_ADDR]

@discardableResult
func runCurl(_ url: String, timeout: Double = 12, proxy: Bool = true) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    p.arguments = ["-s", "--max-time", String(Int(timeout))]
        + (proxy ? proxyArgs : [])
        + [url]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8) ?? ""
}

func wikiSummary(_ term: String) -> String {
    let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? term
    for lang in ["zh", "en"] {
        let raw = runCurl("https://\(lang).wikipedia.org/api/rest_v1/page/summary/\(encoded)")
        if let d = raw.data(using: .utf8),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let extract = j["extract"] as? String, !extract.isEmpty {
            let title = (j["title"] as? String) ?? term
            return "【Wikipedia(\(lang))】\(title)：\(extract)"
        }
    }
    return ""
}

func ddgSnippets(_ query: String) -> String {
    let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
    let html = runCurl("https://html.duckduckgo.com/html/?q=\(encoded)", timeout: 15)
    guard !html.isEmpty else { return "" }
    var out: [String] = []
    // 逐条提取 result__snippet ... </a>
    let chunks = html.components(separatedBy: "result__snippet")
    for c in chunks.dropFirst() {
        guard let start = c.range(of: ">")?.upperBound,
              let end = c.range(of: "</a>")?.lowerBound, start < end else { continue }
        var s = String(c[start..<end])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 30 { out.append(s) }
        if out.count == 4 { break }
    }
    return out.enumerated().map { "【搜索\($0.offset+1)】\($0.element)" }.joined(separator: "\n")
}

func gatherContext(term: String) -> String {
    // 并行检索：代理源(Wikipedia/DDG) + 直连源(PubMed)，双通道合并
    let group = DispatchGroup()
    let lock = NSLock()
    var parts: [String] = []
    group.enter()
    DispatchQueue.global().async {
        let w = wikiSummary(term)
        let d = ddgSnippets(term)
        lock.lock()
        if !w.isEmpty { parts.append(w) }
        if !d.isEmpty { parts.append(d) }
        lock.unlock()
        group.leave()
    }
    group.enter()
    DispatchQueue.global().async {
        let p = pubmedAbstracts(term)
        lock.lock()
        if !p.isEmpty { parts.append(p) }
        lock.unlock()
        group.leave()
    }
    _ = group.wait(timeout: .now() + 25)
    if parts.isEmpty { return "[网络检索不可用（代理未开启且PubMed无结果），请基于自身知识解释]" }
    return parts.joined(separator: "\n")
}

func pubmedAbstracts(_ term: String) -> String {
    let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? term
    // 1. 搜索 top3 PMID（直连，不依赖代理）
    let searchXml = runCurl("https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi?db=pubmed&term=\(encoded)&retmax=3&sort=relevance", proxy: false)
    let ids = searchXml.components(separatedBy: "<Id>")
        .dropFirst()
        .compactMap { $0.prefix(while: { $0.isNumber }) }
        .map(String.init)
    guard !ids.isEmpty else { return "" }
    // 2. 抓取摘要
    let abstracts = runCurl("https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&id=\(ids.joined(separator: ","))&rettype=abstract&retmode=text", timeout: 20, proxy: false)
    guard !abstracts.isEmpty else { return "" }
    var cleaned = abstracts
    // 去掉 Author information 等噪音段，控制长度
    if let r = cleaned.range(of: "Author information") {
        cleaned = String(cleaned[..<r.lowerBound]) + "\n..."
    }
    if cleaned.count > 2400 {
        cleaned = String(cleaned.prefix(2400)) + "\n...(摘要截断)"
    }
    return "【PubMed 近期文献】\n\(cleaned)"
}

func callAI(task: String, text: String, done: @escaping (String) -> Void) {
    guard let url = URL(string: "\(TEXT_URL)/v1/chat/completions") else { return }
    var req = URLRequest(url: url, timeoutInterval: 300)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !API_KEY.isEmpty {
        req.setValue("Bearer \(API_KEY)", forHTTPHeaderField: "Authorization")
    }
    let payload: [String: Any] = [
        "model": TEXT_MODEL,
        "messages": [
            ["role": "system", "content": loadPrompt(task)],
            ["role": "user", "content": text],
        ],
        "temperature": 0.4,
        "max_tokens": 2048,
        "chat_template_kwargs": ["enable_thinking": false],
    ]
    req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
    URLSession.shared.dataTask(with: req) { data, _, _ in
        var out = "⚠️ 调用失败：请确认 llama-server 正在运行\n(curl http://127.0.0.1:8000/health)"
        if let d = data,
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let choices = j["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let content = msg["content"] as? String, !content.isEmpty {
            out = content
        }
        done(out)
    }.resume()
}

func closePanel() {
    activePanel?.orderOut(nil)
    activePanel = nil
    if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
    if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
}

final class BlockButton: NSButton {
    var onClick: (() -> Void)?
    @objc private func fire() { onClick?() }
    convenience init(_ title: String) {
        self.init(title: title, target: nil, action: nil)
        bezelStyle = .rounded
        target = self
        action = #selector(fire)
    }
}

func showPanel(text: String, title: String) {
    closePanel()
    let width: CGFloat = 480, height: CGFloat = 380
    let mouse = NSEvent.mouseLocation
    let screens = NSScreen.screens
    let vis = screens.first { $0.frame.contains(mouse) }?.visibleFrame ?? screens[0].visibleFrame
    var x = mouse.x + 24
    var y = mouse.y - height - 16
    x = min(max(vis.minX + 8, x), vis.maxX - width - 8)
    y = min(max(vis.minY + 8, y), vis.maxY - height - 8)

    let panel = NSPanel(contentRect: NSRect(x: x, y: y, width: width, height: height),
                        styleMask: [.titled, .resizable, .nonactivatingPanel, .utilityWindow],
                        backing: .buffered, defer: false)
    panel.title = title
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.becomesKeyOnlyIfNeeded = true
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.appearance = NSAppearance(named: .vibrantDark)

    let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    stack.orientation = .vertical
    stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)

    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 20, height: height - 80))
    tv.isEditable = false
    tv.isSelectable = true
    tv.font = NSFont.systemFont(ofSize: 13)
    tv.textContainerInset = NSSize(width: 6, height: 6)
    tv.string = text
    scroll.documentView = tv

    let btnRow = NSStackView()
    btnRow.orientation = .horizontal
    btnRow.spacing = 10
    let copyBtn = BlockButton("📋 复制并关闭")
    copyBtn.keyEquivalent = "\r"
    copyBtn.onClick = { [weak tv, weak panel] in
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(tv?.string ?? "", forType: .string)
        panel?.orderOut(nil)
        closePanel()
    }
    let closeBtn = NSButton(title: "关闭 (Esc)", target: panel, action: #selector(NSWindow.orderOut(_:)))
    closeBtn.bezelStyle = .rounded
    btnRow.addArrangedSubview(NSView()) // spacer pushes right
    btnRow.addArrangedSubview(closeBtn)
    btnRow.addArrangedSubview(copyBtn)

    stack.addArrangedSubview(scroll)
    stack.addArrangedSubview(btnRow)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    btnRow.translatesAutoresizingMaskIntoConstraints = false
    panel.contentView = stack
    NSLayoutConstraint.activate([
        scroll.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: -46),
        btnRow.heightAnchor.constraint(equalToConstant: 32),
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])

    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
        guard let p = activePanel else { return }
            let loc = NSEvent.mouseLocation
            if !p.frame.insetBy(dx: -4, dy: -4).contains(loc) { closePanel() }
    }
    escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
        if e.keyCode == 53 { closePanel(); return nil }
        return e
    }

    activePanel = panel
    panel.orderFrontRegardless()
    tv.scrollRangeToVisible(NSRange(location: 0, length: 0))
}

enum ExplainChoice { case local, web, cancel }

// S 键确认浮窗：主线程展示、nonactivating 不抢焦点（保证确认后仍能抓取原文选区）。
// 默认本地解释；联网仅限用户显式点按「联网检索一次」且仅本次有效；Esc/点击面板外=取消。
func confirmExplainMode(done: @escaping (ExplainChoice) -> Void) {
    DispatchQueue.main.async {
        closePanel()
        let width: CGFloat = 460, height: CGFloat = 200
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let vis = screens.first { $0.frame.contains(mouse) }?.visibleFrame ?? screens[0].visibleFrame
        var x = mouse.x + 24
        var y = mouse.y - height - 16
        x = min(max(vis.minX + 8, x), vis.maxX - width - 8)
        y = min(max(vis.minY + 8, y), vis.maxY - height - 8)
        let panel = NSPanel(contentRect: NSRect(x: x, y: y, width: width, height: height),
                            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "名词解释 · 请确认"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .vibrantDark)

        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        stack.spacing = 10

        let msg = NSTextField(labelWithString: "默认使用配置的模型解释，不检索网页。模型端点默认为本机。\n联网选项仅本次生效：向 Wikipedia、DuckDuckGo、PubMed 发送单行短词（最多 50 字符）。")
        msg.font = NSFont.systemFont(ofSize: 12)
        msg.preferredMaxLayoutWidth = width - 20

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        let localBtn = BlockButton("本地解释")
        let webBtn = BlockButton("联网检索一次")
        let cancelBtn = BlockButton("取消")
        localBtn.onClick = { closePanel(); done(.local) }
        webBtn.onClick = { closePanel(); done(.web) }
        cancelBtn.onClick = { closePanel(); done(.cancel) }
        cancelBtn.keyEquivalent = "\u{1b}"
        btnRow.addArrangedSubview(NSView()) // spacer pushes right
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(webBtn)
        btnRow.addArrangedSubview(localBtn)

        stack.addArrangedSubview(msg)
        stack.addArrangedSubview(btnRow)
        panel.contentView = stack

        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { closePanel(); done(.cancel); return nil }
            return e
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            guard let p = activePanel else { return }
            let loc = NSEvent.mouseLocation
            if !p.frame.insetBy(dx: -4, dy: -4).contains(loc) { closePanel(); done(.cancel) }
        }

        activePanel = panel
        panel.orderFrontRegardless()
    }
}

func trigger(hotkeyID: Int) {
    guard let (file, label) = TASKS[hotkeyID] else { return }
    if hotkeyID == 5 {
        // 名词解释：先主线程明确确认，再执行；取消则不抓取、不联网、不记录
        confirmExplainMode { choice in
            switch choice {
            case .cancel:
                break
            case .local:
                logLine("hotkey=5 task=explain mode=local")
                runTask(hotkeyID: hotkeyID, file: "explain.md", label: label, needsWeb: false)
            case .web:
                logLine("hotkey=5 task=explain mode=web-once")
                runTask(hotkeyID: hotkeyID, file: "explain_term.md", label: label, needsWeb: true)
            }
        }
        return
    }
    runTask(hotkeyID: hotkeyID, file: file, label: label, needsWeb: false)
}

func runTask(hotkeyID: Int, file: String, label: String, needsWeb: Bool) {
    // 立即出浮窗反馈，不让用户干等
    let initialMsg: String
    switch file {
    case "image_ocr.md":    initialMsg = "⏳ 请框选截图区域…（按 Esc 取消）"
    case "explain_term.md": initialMsg = "⏳ 检索网络与文献资料…"
    default:                initialMsg = "⏳ 抓取选中文本中…"
    }
    DispatchQueue.main.async {
        showPanel(text: initialMsg, title: "\(label) · 工作中")
    }
    DispatchQueue.global(qos: .userInitiated).async {
        var sel = ""
        if file == "image_ocr.md" {
            // 截图流程：框选 -> 系统OCR
            let tmp = NSTemporaryDirectory() + "copilot_shot_\(Int(Date().timeIntervalSince1970)).png"
            let cap = Process()
            cap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            cap.arguments = ["-x", "-i", tmp]
            let errPipe = Pipe()
            cap.standardError = errPipe
            try? cap.run()
            cap.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8) ?? ""
            let exists = FileManager.default.fileExists(atPath: tmp)
            logLine("hotkey=\(hotkeyID) task=\(file) shot exit=\(cap.terminationStatus) exists=\(exists)")
            if !exists {
                DispatchQueue.main.async {
                    showPanel(text: "截图失败（exit=\(cap.terminationStatus)）\(errMsg.isEmpty ? "" : "：\(errMsg)")\n请检查 系统设置→隐私与安全性→屏幕录制 是否已添加 copilot",
                              title: label)
                }
                return
            }
            guard let o = try? Process() else { return }
            o.executableURL = URL(fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path + "/LocalAI/bin/ocr")
            o.arguments = [tmp]
            let pipe = Pipe(); o.standardOutput = pipe; o.standardError = FileHandle.nullDevice
            try? o.run()
            let out = pipe.fileHandleForReading.readDataToEndOfFile()
            sel = String(data: out, encoding: .utf8) ?? ""
        } else {
            sel = captureSelection()
        }
        let selOK = !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if file != "image_ocr.md" {
            logLine("hotkey=\(hotkeyID) task=\(file) captured=\(selOK) len=\(sel.count)")
        } else {
            logLine("hotkey=\(hotkeyID) task=\(file) ocr len=\(sel.count)")
        }
        DispatchQueue.main.async {
            if !selOK {
                showPanel(text: "未捕获到选中文本。\n请先选中文字，再按快捷键。", title: label)
                return
            }
            showPanel(text: needsWeb ? "⏳ 并行检索网络与文献资料…" : "⏳ 本地推理中…（Qwen3.5-9B，通常 5~40 秒）",
                      title: "\(label) · 推理中")
            var userText = sel
            if needsWeb {
                let sel = sel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard sel.count <= 50, sel.utf8.count <= 200,
                      sel.rangeOfCharacter(from: .newlines) == nil,
                      !sel.contains("/"), !sel.contains("\\"), !sel.hasPrefix("~") else {
                    showPanel(text: "未发送。联网只接受单行短词（最多 50 字符），请勿选择文件路径。", title: label)
                    return
                }
                let ctx = gatherContext(term: sel)
                logLine("web context len=\(ctx.count)")
                userText = "名词：\(sel)\n\n\(ctx)"
            }
            callAI(task: file, text: userText) { result in
                DispatchQueue.main.async {
                    showPanel(text: result, title: "\(label) · 完成")
                }
            }
        }
    }
}

func hotkeyCallback(_ _: EventHandlerCallRef?, _ event: EventRef?, _ _: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    guard let ev = event else { return noErr }
    GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    if let taskFile = hotkeyTable[id.id], let hk = TASKS.first(where: { $0.value.0 == taskFile }) {
        DispatchQueue.main.async { trigger(hotkeyID: hk.key) }
    }
    return noErr
}

func registerHotkeys() {
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), hotkeyCallback, 1, &type, nil, &eventHandler)
    let keys: [(Int, UInt32)] = [ // (id, keycode)
        (1, UInt32(kVK_ANSI_Z)), // Ctrl+Opt+Z 译中
        (2, UInt32(kVK_ANSI_P)), // Ctrl+Opt+P 润色
        (3, UInt32(kVK_ANSI_E)), // Ctrl+Opt+E 扩写
        (4, UInt32(kVK_ANSI_Y)), // Ctrl+Opt+Y 译英
        (5, UInt32(kVK_ANSI_S)), // Ctrl+Opt+S 名词解释(先确认：默认本地，可选单次联网)
        (6, UInt32(kVK_ANSI_O)), // Ctrl+Opt+O 截图翻译
    ]
    for (i, kc) in keys {
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4C41_4943), id: UInt32(i)) // 'LAIC'
        RegisterEventHotKey(kc, UInt32(controlKey | optionKey), hid, GetApplicationEventTarget(), 0, &ref)
        hotkeyTable[UInt32(i)] = TASKS[i]!.0
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    func applicationDidFinishLaunching(_: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let axOK = AXIsProcessTrusted()
        item.button?.title = axOK ? "✓AI" : "⚠️AI"
        let m = NSMenu()
        let head = NSMenuItem(title: axOK ? "辅助功能：已授权" : "辅助功能：未授权(点击下方授权)",
                              action: nil, keyEquivalent: "")
        head.isEnabled = false
        m.addItem(head)
        for (key, name) in [("Z", "译为中文"), ("Y", "译为英文"), ("P", "润色"), ("E", "扩写"), ("S", "名词解释(默认本地·可选联网)"), ("O", "截图翻译")] {
            let it = NSMenuItem(title: "⌃⌥\(key)  \(name)", action: nil, keyEquivalent: "")
            it.isEnabled = false
            m.addItem(it)
        }
        m.addItem(.separator())
        let fix = NSMenuItem(title: "打开授权设置", action: #selector(openAXSettings), keyEquivalent: "")
        fix.target = self
        m.addItem(fix)
        let quit = NSMenuItem(title: "退出 Copilot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(quit)
        item.menu = m
        statusItem = item
    }
    @objc func openAXSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func applicationWillTerminate(_: Notification) { closePanel() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)

if !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) {
    logLine("WARN: 辅助功能未授权，快捷键将无法抓取选中文本")
}

logLine("launched ax_trusted=\(AXIsProcessTrusted())")
registerHotkeys()
app.run()
