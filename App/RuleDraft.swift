//  RuleDraft.swift — what the When editor's sentence (RuleSentenceEditor.swift) holds, and the rule
//  it makes. No views: tools/displays-selftest compiles this file on its own.

import Foundation

/// What the sentence editor holds: one test, a time of day and one style (the common rule). A rule
/// with more (made by an assistant) keeps the rest as it is, and so does whatever isn't edited here:
/// its other tests and how they combine, its other styles, its hold.
struct RuleDraft: Equatable {
    var id: UUID
    var name: String
    var signal: String
    var op: RuleOp
    var number: Double
    var words: Set<String>
    var yes: Bool
    var text: String
    var timeOfDay: String?
    var style: UUID?
    /// The test's further values ("between 20 and 30": 30), said after the field.
    private(set) var moreValues: [JSONValue] = []
    /// The rule as it was opened (nil: a new one).
    private(set) var original: PlayRule?

    init(new lib: Library) {
        id = UUID(); name = ""; signal = "weather.condition"; op = .in; number = 0
        words = ["snow"]; yes = true; text = ""; timeOfDay = nil
        style = lib.presets.first?.id
    }

    init(_ r: PlayRule, in lib: Library) {
        self.init(new: lib)
        id = r.id; name = r.name; timeOfDay = r.when.timeOfDay; style = r.play.first; original = r
        guard let c = r.when.clauses.first else { return }
        signal = c.signal; op = c.op
        switch c.value ?? c.values?.first {
        case .number(let d): number = d
        case .integer(let i): number = Double(i)
        case .bool(let b): yes = b == (c.op != .neq)      // "isn't no" is said as "is yes"
        case .string(let s): words = [s]; text = s
        default: break
        }
        if let vs = c.values {
            let ws = vs.compactMap { j -> String? in if case .string(let s) = j { return s } else { return nil } }
            if !ws.isEmpty { words = Set(ws) }
            moreValues = Array(vs.dropFirst())
        }
    }

    /// Tests and styles the rule has beyond the sentence.
    var extraTests: Int { max((original?.when.clauses.count ?? 0) - 1, 0) }
    var extraStyles: Int { max((original?.play.count ?? 0) - 1, 0) }

    func rule(in lib: Library) -> PlayRule {
        guard let original else {
            let c = clause(in: lib)
            return named(PlayRule(id: id, name: name, when: RuleCondition(all: [c], timeOfDay: timeOfDay),
                                  play: style.map { [$0] } ?? []), in: lib)
        }
        // Only what was edited changes, on the rule as it is now (its switch may have moved).
        var r = lib.rules?.first { $0.id == id } ?? original
        let was = RuleDraft(original, in: lib)
        if name != was.name { r.name = name }
        if timeOfDay != was.timeOfDay { r.when.timeOfDay = timeOfDay }
        if let style, style != was.style { r.play = [style] + r.play.dropFirst().filter { $0 != style } }
        if !saysSameTest(as: was) {
            let c = clause(in: lib)
            if r.when.all?.isEmpty == false { r.when.all?[0] = c }
            else if r.when.any?.isEmpty == false { r.when.any?[0] = c }
            else { r.when.all = [c] }
        }
        return named(r, in: lib)
    }

    /// A rule without a name takes its first test's words.
    private func named(_ r: PlayRule, in lib: Library) -> PlayRule {
        guard r.name.trimmingCharacters(in: .whitespaces).isEmpty, let c = r.when.clauses.first else { return r }
        var r = r
        r.name = String(RuleText.clause(c, in: lib).prefix(60))
        return r
    }

    private func saysSameTest(as d: RuleDraft) -> Bool {
        guard signal == d.signal, op == d.op, number == d.number else { return false }
        return words == d.words && yes == d.yes && text == d.text
    }

    /// The test the sentence says.
    private func clause(in lib: Library) -> RuleClause {
        func test(_ v: JSONValue) -> RuleClause {
            if op == .in || op == .between { return RuleClause(signal: signal, op: op, values: [v] + moreValues) }
            return RuleClause(signal: signal, op: op, value: v)
        }
        let info = lib.signalInfo(signal)
        switch info?.type ?? .number {
        case .number: return test(.number(number))
        case .bool: return RuleClause(signal: signal, op: .eq, value: .bool(yes))
        case .string:
            guard info?.options != nil else { return test(.string(text.trimmingCharacters(in: .whitespaces))) }
            let ws = words.sorted()
            guard ws.count == 1 else { return RuleClause(signal: signal, op: .in, values: ws.map { .string($0) }) }
            return RuleClause(signal: signal, op: op == .neq ? .neq : .eq, value: .string(ws[0]))
        }
    }

    /// Another signal: its test starts over.
    mutating func pick(_ id: String, in lib: Library) {
        signal = id
        let info = lib.signalInfo(id)
        op = info?.type == .number ? .gt : .eq
        if info?.type == .number, let r = info?.range { number = (r.lowerBound + (r.upperBound - r.lowerBound) / 2).rounded() }
        if let opts = info?.options, !opts.contains(where: words.contains) { words = [opts[0]] }
    }
}
