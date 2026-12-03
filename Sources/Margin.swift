// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers

let mdType = UTType("net.daringfireball.markdown") ?? .plainText

struct MarkdownDoc: FileDocument {
    static var readableContentTypes: [UTType] { [mdType, .plainText] }
    static var writableContentTypes: [UTType] { [mdType] }
    var text = ""
    init() {}
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

// NSTextView with a centered 720pt column (48pt minimum side margins) and optional typewriter scrolling
// (caret line stays vertically centered).
final class TextView: NSTextView {
    var typewriter = false { didSet { updateInsets(); centerCaret() } }
    var collapse = false { didSet { if collapse != oldValue { highlight() } } }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); updateInsets() }

    // Live markdown styling: attributes only, the text itself is never touched.
    // ponytail: restyles the whole document per keystroke, fine for notes, switch to edited-paragraph-only for huge files.
    func highlight() {
        guard let ts = textStorage else { return }
        let base = NSFont(name: "Menlo", size: 16)!
        let fm = NSFontManager.shared
        let bold = fm.convert(base, toHaveTrait: .boldFontMask)
        let italic = fm.convert(base, toHaveTrait: .italicFontMask)
        let faint = NSColor.secondaryLabelColor
        let rules: [(String, [NSAttributedString.Key: Any])] = [
            ("^#{1,6}[ \\t].*$", [.font: fm.convert(bold, toSize: 20)]),
            ("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__", [.font: bold]),
            ("(?<![*\\w])[*_][^*_\\n]+[*_](?!\\w)", [.font: italic]),
            ("\\[[^\\]\\n]+\\]\\([^)\\n]+\\)", [.foregroundColor: NSColor.linkColor]),
            ("`[^`\\n]+`", [.foregroundColor: faint, .backgroundColor: NSColor.quaternaryLabelColor]),
            ("^```[\\s\\S]*?^```", [.foregroundColor: faint]),
            ("^>.*$", [.foregroundColor: faint]),
        ]
        let all = NSRange(location: 0, length: ts.length)
        ts.beginEditing()
        ts.setAttributes([.font: base, .paragraphStyle: defaultParagraphStyle as Any, .foregroundColor: NSColor.textColor], range: all)
        for (pattern, attrs) in rules {
            let re = try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
            re.enumerateMatches(in: ts.string, range: all) { m, _, _ in
                if let r = m?.range { ts.addAttributes(attrs, range: r) }
            }
        }
        if collapse { // fold frontmatter and shortcodes to ~zero height; text untouched
            let tiny = NSMutableParagraphStyle(); tiny.maximumLineHeight = 0.1; tiny.lineSpacing = 0; tiny.paragraphSpacing = 0
            let hide: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear, .paragraphStyle: tiny]
            for pattern in ["\\A(\\+\\+\\+|---)\\n[\\s\\S]*?\\n\\1\\n?", "\\{\\{[\\s\\S]*?\\}\\}\\n?", "\\{%[\\s\\S]*?%\\}\\n?"] {
                try! NSRegularExpression(pattern: pattern).enumerateMatches(in: ts.string, range: all) { m, _, _ in
                    if let r = m?.range { ts.addAttributes(hide, range: r) }
                }
            }
        }
        ts.endEditing()
    }

    // Print/PDF: render the markdown (no markers) into an offscreen view instead of printing the editor as-is.
    // ponytail: headings, bold/italic/code/links, quotes, fenced code, bullets; no tables or nested list indents.
    // The stock Print item sends printDocument: (window snapshot); catch it here first in the responder chain.
    @objc func printDocument(_ sender: Any?) { printView(sender) }

    override func printView(_ sender: Any?) {
        let body = NSFont(name: "Georgia", size: 12)!, mono = NSFont(name: "Menlo", size: 11)!
        let fm = NSFontManager.shared
        let out = NSMutableAttributedString()
        func add(_ line: String, font: NSFont, color: NSColor = .black, inline: Bool = true) {
            guard inline, let a = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
                out.append(NSAttributedString(string: line + "\n", attributes: [.font: font, .foregroundColor: color])); return
            }
            for r in a.runs {
                var f = font, i = r.inlinePresentationIntent ?? []
                if i.contains(.code) { f = mono }
                if i.contains(.stronglyEmphasized) { f = fm.convert(f, toHaveTrait: .boldFontMask) }
                if i.contains(.emphasized) { f = fm.convert(f, toHaveTrait: .italicFontMask) }
                var at: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
                if let l = r.link { at[.link] = l; at[.underlineStyle] = 1 }
                if i.contains(.strikethrough) { at[.strikethroughStyle] = 1 }
                out.append(NSAttributedString(string: String(a[r.range].characters), attributes: at))
            }
            out.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        }
        var fenced = false
        for var line in string.components(separatedBy: "\n") {
            if line.hasPrefix("```") { fenced.toggle(); continue }
            if fenced { add(line, font: mono, inline: false); continue }
            if let m = line.range(of: "^#{1,6}[ \\t]+", options: .regularExpression) {
                let n = line[m].filter { $0 == "#" }.count
                add(String(line[m.upperBound...]), font: fm.convert(fm.convert(body, toSize: [18, 16, 14, 13, 12, 12][n - 1]), toHaveTrait: .boldFontMask))
            } else if line.hasPrefix(">") {
                add(line.drop(while: { $0 == ">" || $0 == " " }).description, font: fm.convert(body, toHaveTrait: .italicFontMask), color: .darkGray)
            } else {
                if let m = line.range(of: "^\\s*[-*+] ", options: .regularExpression) { line.replaceSubrange(m, with: "• ") }
                add(line, font: body)
            }
        }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.leftMargin = 54; info.rightMargin = 54; info.topMargin = 54; info.bottomMargin = 54
        info.isVerticallyCentered = false; info.isHorizontallyCentered = false
        let w = info.paperSize.width - 108
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: w, height: 100))
        tv.textContainerInset = .zero
        tv.textStorage?.setAttributedString(out)
        tv.sizeToFit()
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = window.flatMap { NSDocumentController.shared.document(for: $0)?.displayName } ?? window?.title ?? "Untitled"
        op.runModal(for: window ?? NSApp.keyWindow!, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func updateInsets() {
        guard let sv = enclosingScrollView else { return }
        let inset = NSSize(width: max(48, (sv.contentSize.width - 720) / 2),
                           height: typewriter ? sv.contentSize.height / 2 : 28)
        if textContainerInset != inset { textContainerInset = inset }
    }

    func centerCaret() {
        guard typewriter, let lm = layoutManager, let sv = enclosingScrollView else { return }
        let n = (string as NSString).length
        let loc = selectedRange().location
        var rect = lm.extraLineFragmentRect // empty doc, or caret after a trailing newline
        if n > 0, !(loc == n && string.hasSuffix("\n")) {
            let g = lm.glyphIndexForCharacter(at: min(loc, n - 1))
            rect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        }
        let y = rect.midY + textContainerInset.height - sv.contentSize.height / 2
        sv.contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
        sv.reflectScrolledClipView(sv.contentView)
    }
}

struct EditorView: NSViewRepresentable {
    @Binding var text: String
    var typewriter: Bool
    var collapse: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true

        let tv = TextView()
        tv.delegate = context.coordinator
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isContinuousSpellCheckingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false // keep markdown/code characters literal
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        let para = NSMutableParagraphStyle(); para.lineSpacing = 6
        tv.font = NSFont(name: "Menlo", size: 16)
        tv.defaultParagraphStyle = para
        tv.typingAttributes = [.font: tv.font!, .paragraphStyle: para, .foregroundColor: NSColor.textColor]
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = sv.documentView as? TextView else { return }
        if tv.string != text { tv.string = text; tv.highlight() }
        tv.collapse = collapse
        tv.typewriter = typewriter
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditorView
        init(_ p: EditorView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? TextView else { return }
            parent.text = tv.string
            tv.highlight()
            tv.centerCaret()
        }
        func textViewDidChangeSelection(_ n: Notification) { (n.object as? TextView)?.centerCaret() }
    }
}

// Hide title bar chrome so only the text shows.
struct Chromeless: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
        }
        return v
    }
    func updateNSView(_: NSView, context: Context) {}
}

struct Editor: View {
    @Binding var doc: MarkdownDoc
    @AppStorage("typewriter") private var typewriter = false
    @AppStorage("collapse") private var collapse = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            EditorView(text: $doc.text, typewriter: typewriter, collapse: collapse)
            let words = doc.text.split(whereSeparator: \.isWhitespace).count
            Text("\(words) \(words == 1 ? "word" : "words")")
                .font(.caption).monospacedDigit()
                .foregroundStyle(.tertiary)
                .padding(12)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .background(Chromeless())
    }
}

// Square window, 90% of the screen's usable height.
let side = (NSScreen.main?.visibleFrame.height ?? 900) * 0.9

@main struct Margin: App {
    @AppStorage("typewriter") private var typewriter = false
    @AppStorage("collapse") private var collapse = false

    init() {
        // SwiftUI's document Print item prints a window snapshot and ignores our command; take ⌘P ourselves.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            func find(_ v: NSView?) -> TextView? { v as? TextView ?? v?.subviews.lazy.compactMap(find).first }
            guard e.modifierFlags.isDisjoint(with: [.shift, .option, .control]), e.modifierFlags.contains(.command),
                  e.charactersIgnoringModifiers == "p", let tv = find(NSApp.keyWindow?.contentView) else { return e }
            tv.printView(nil); return nil
        }
    }

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDoc()) { Editor(doc: $0.$document) }
            .defaultSize(width: side, height: side)
            .commands {
                CommandGroup(replacing: .printItem) {
                    Button("Print…") { NSApp.sendAction(#selector(NSView.printView(_:)), to: nil, from: nil) }
                        .keyboardShortcut("p")
                }
                CommandGroup(after: .toolbar) {
                    Toggle("Typewriter Mode", isOn: $typewriter)
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                    Toggle("Collapse Metadata", isOn: $collapse)
                        .keyboardShortcut("m", modifiers: [.command, .shift])
                }
            }
    }
}
