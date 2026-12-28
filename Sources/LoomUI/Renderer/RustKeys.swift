#if os(Linux) || os(Windows)
import Foundation
import LoomCore

extension Screen {
    static var rustKeys = ProcessInfo.processInfo.environment["TG_RUST_KEYS"] == "1"
    private static var rustField = (identity: [UInt8](), shown: RenderedField(session: .max - 1)), dragsRustEntry = false
    static var composesInRust: Bool { rustTypist != nil && rustField.shown.marked != nil }

    private static let rustKeyCodes: [String: Int] = [
        "left": 123, "right": 124, "down": 125, "up": 126, "escape": 53, "pageup": 116, "pagedown": 121, "home": 115,
        "end": 119, "enter": 36, "backspace": 51, "delete": 117, "a": 0, "x": 7, "c": 8, "z": 6, "y": 16,
    ]

    static var rustTypist: Screen? { rustTypingScreen.flatMap { $0.drawsRustPage && $0.hostedPage != nil ? $0 : nil } }

    func publishRustField() {
        guard Self.rustTypist === self else { return }
        guard var answer = askRustField([]) else { return RenderWindows.current.publish(RenderedField(session: 0)) }
        let hidesText = [12, 44].contains(answer.data.count)
        let identity = answer.bytes(8), isSame = identity == Self.rustField.identity
        let session = isSame ? Self.rustField.shown.session : Self.rustField.shown.session - 1
        if hidesText {
            Self.rustField = (identity, RenderedField(session: session, isSecret: true, frame: answer.data.count == 44 ? placement.bounds(answer.frame()) : .zero))
            return RenderWindows.current.publish(Self.rustField.shown)
        }
        var field = RenderedField(session: session, text: answer.string())
        (field.anchor, field.caret) = (UInt32(answer.number()), UInt32(answer.number()))
        let from = UInt32(answer.number()), to = UInt32(answer.number())
        if from != .max { field.marked = from..<to }
        let undo = answer.number()
        field.frame = placement.bounds(answer.frame())
        Self.rustField = (identity, field)
        RenderWindows.current.publish(field)
        trace(field, undo: undo)
    }

    private func askRustField(_ question: [Value]) -> RustAnswer? {
        hostedPage?.send([[.int(17)] + question], at: .zero, modifiers: 0).map { RustAnswer(data: $0) }
    }

    static func rustCaret(_ session: UInt32, _ range: Range<Int>) -> CGRect? {
        guard let typist = rustTypist, session == rustField.shown.session, var answer = typist.askRustField([.int(range.lowerBound), .int(range.upperBound)]) else { return nil }
        return typist.placement.bounds(answer.frame())
    }

    static func rustIndex(_ session: UInt32, _ p: CGPoint) -> Int? {
        guard let typist = rustTypist, session == rustField.shown.session else { return nil }
        let p = typist.placement.inverse?.apply(p) ?? p
        guard var answer = typist.askRustField([.double(Double(p.x)), .double(Double(p.y)), .null]) else { return nil }
        return answer.number()
    }

    func pressRustField(_ p: CGPoint, clicks: Int, modifiers: UInt32) -> Bool {
        guard Self.rustKeys else { return false }
        Self.dragsRustEntry = false
        let target = drawsRustPage && hostedPage != nil ? hit(p) { [.textField, .timePicker, .keyEntry].contains($0.kind) }?.element : nil
        let field = target.flatMap { $0.kind == .timePicker ? !$0.style.disabled : Field.opens($0) } == true ? target : nil
        if target != nil, field == nil, Self.rustTypist === self { return true }
        if let typist = Self.rustTypist, typist !== self || field == nil {
            typist.sendRust([[.int(16), .int(-1)]])
            Self.leaveRustField()
        }
        guard let field, let index = rustFields.firstIndex(where: { $0 === field }) else { return false }
        Self.rustTypingScreen = self
        Self.dragsRustEntry = field.kind == .keyEntry
        sendRust([[.int(16), .int(index), .double(Double(p.x)), .double(Double(p.y)), .int(clicks), .bool(modifiers & 1 != 0)]])
        if askRustField([]) == nil { Self.leaveRustField() }
        return true
    }

    func dragRustEntry(_ p: CGPoint, modifiers: UInt32) {
        guard Self.dragsRustEntry, Self.rustTypist === self else { return }
        sendRust([[.int(19), .double(Double(p.x)), .double(Double(p.y)), .bool(modifiers & 1 != 0)]])
    }

    private var rustFields: [Element] {
        var found: [Element] = []
        func collect(_ e: Element) {
            if Field.kinds.contains(e.kind) || e.kind == .timePicker { found.append(e) }
            e.children.forEach(collect)
        }
        collect(runtime.root)
        return found
    }

    private static func leaveRustField() {
        rustTypingScreen = nil
        rustField = ([], RenderedField(session: rustField.shown.session))
        RenderWindows.current.publish(RenderedField(session: 0))
    }

    func rustKey(_ name: String, modifiers: UInt32, window: (() -> Bool)?) {
        if !Self.composesInRust, window?() == true { return }
        if name == "tab" {
            sendRust([[.int(5), .bool(modifiers & 1 == 0)]])
            return sendRust([[.int(15)]])
        }
        guard let code = Self.rustKeyCodes[name] else { return }
        var flags = 0
        if modifiers & 1 != 0 { flags |= 1 << 17 }
        if modifiers & 2 != 0 { flags |= 1 << 18 }
        if modifiers & 4 != 0 { flags |= 1 << 19 }
        if modifiers & 16 != 0 { flags |= 1 << 20 }
        sendRust([[.int(11), .int(code), name.count == 1 ? .string(name) : .null, .int(flags)]])
    }

    func rustEdit(_ kind: UInt32, session: UInt32, range: Range<Int>?, text: String, selected: Range<Int>?) {
        guard session == 0 || session == Self.rustField.shown.session else { return }
        let place = range.map { [Value.int($0.lowerBound), .int($0.upperBound)] } ?? [], end = text.utf16.count
        switch kind {
        case 0: sendRust([[.int(12), .string(text)] + place])
        case 1: sendRust([[.int(14), .string(text)] + place + [.int(selected?.lowerBound ?? end), .int(selected?.upperBound ?? end)]])
        case 2: sendRust([[.int(15)]])
        case 3: sendRust([[.int(18)] + place])
        case 4: sendRust([[.int(13), .string(text)]])
        default: break
        }
    }

    private func sendRust(_ events: [[Value]]) {
        defer { redraw() }
        guard let data = hostedPage?.send(events, at: .zero, modifiers: 0), data.count > 4, events.first?.first != .int(5) else { return }
        let flags = data[4]
        var answer = RustAnswer(data: data, at: 5)
        if flags & 2 != 0 { _ = Self.copyVisible(answer.string()) }
        if flags & 4 != 0 { _ = runtime.set(slot: answer.number(), .string(answer.string())) }
        if flags & 32 != 0 {
            wakeHostedPage()
            let fields = rustFields
            var reports = LoomRustReader(data, start: answer.at)
            for _ in 0..<(reports.count() ?? 0) {
                guard let place = reports.count(), let kind = reports.byte(), let value = reports.value(), fields.indices.contains(place) else { break }
                switch kind {
                case 1: submit(fields[place], value.text)
                case 2: fields[place].style.onChange.map { runtime.perform(action: $0, on: fields[place], arguments: [value], directInput: false) }
                default: change(fields[place], value)
                }
            }
            hostedPage?.follow(runtime)
        }
        if flags & 8 != 0 { Self.leaveRustField() } else { publishRustField() }
        if flags & 16 != 0 { returned?() }
    }
}

private struct RustAnswer {
    let data: [UInt8]
    var at = 4

    mutating func bytes(_ count: Int) -> [UInt8] {
        defer { at = min(data.count, at + count) }
        return Array(data[at..<min(data.count, at + count)])
    }

    mutating func number() -> Int { bytes(4).reversed().reduce(0) { $0 << 8 | Int($1) } }
    mutating func string() -> String { String(decoding: bytes(number()), as: UTF8.self) }
    mutating func double() -> Double { Double(bitPattern: bytes(8).reversed().reduce(0) { $0 << 8 | UInt64($1) }) }
    mutating func frame() -> CGRect { CGRect(x: double(), y: double(), width: double(), height: double()) }
}
#endif
