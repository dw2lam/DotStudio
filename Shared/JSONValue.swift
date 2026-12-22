//  JSONValue.swift — any JSON value, kept as it is, and undoing one change inside it.

import Foundation

/// Any JSON value, kept verbatim: what this build can't model but must write back unchanged
/// (UnknownEffect).
enum JSONValue: Codable, Equatable, Hashable {
    /// `integer` before `number`: an integer beyond 2^53 (an ID, a timestamp in µs) would lose
    /// digits as a Double.
    case null, bool(Bool), integer(Int64), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        if var a = try? decoder.unkeyedContainer() {
            var out: [JSONValue] = []
            while !a.isAtEnd { out.append(try a.decode(JSONValue.self)) }
            self = .array(out)
        } else if let o = try? decoder.container(keyedBy: AnyKey.self) {
            var out: [String: JSONValue] = [:]
            for k in o.allKeys { out[k.stringValue] = try o.decode(JSONValue.self, forKey: k) }
            self = .object(out)
        } else {
            let v = try decoder.singleValueContainer()
            if v.decodeNil() { self = .null }
            else if let b = try? v.decode(Bool.self) { self = .bool(b) }
            else if let i = try? v.decode(Int64.self) { self = .integer(i) }
            else if let n = try? v.decode(Double.self) { self = .number(n) }
            else { self = .string(try v.decode(String.self)) }
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .array(let a):
            var c = encoder.unkeyedContainer()
            for v in a { try c.encode(v) }
        case .object(let o):
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in o { try c.encode(v, forKey: AnyKey(k)) }
        case .null:
            var c = encoder.singleValueContainer(); try c.encodeNil()
        case .bool(let b):
            var c = encoder.singleValueContainer(); try c.encode(b)
        case .integer(let i):
            var c = encoder.singleValueContainer(); try c.encode(i)
        case .number(let n):
            var c = encoder.singleValueContainer(); try c.encode(n)
        case .string(let s):
            var c = encoder.singleValueContainer(); try c.encode(s)
        }
    }

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

// MARK: - Undo

extension JSONValue {
    /// `now` with one change (`before` → `after`) taken back, and whatever changed since kept:
    /// Undo of an assistant's change must not take the user's own later edits with it.
    static func undo<T: Codable & Equatable>(_ before: T, _ after: T, now: T) -> T {
        if before == after { return now }
        if now == after { return before }
        func json(_ v: T) -> JSONValue? { (try? JSONEncoder().encode(v)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
        guard let b = json(before), let a = json(after), let n = json(now), let out = undoJSON(b, a, now: n),
              let data = try? JSONEncoder().encode(out) else { return now }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? now
    }

    /// The same on JSON (nil = no such field): field by field, lists item by item where the items
    /// have an id. What was changed again since stays as it is now.
    private static func undoJSON(_ before: JSONValue?, _ after: JSONValue?, now: JSONValue?) -> JSONValue? {
        if before == after { return now }
        if now?.unstamped == after?.unstamped { return before }
        if case .object(let b)? = before, case .object(let a)? = after, case .object(var n)? = now {
            for k in Set(b.keys).union(a.keys) { n[k] = undoJSON(b[k], a[k], now: n[k]) }
            return .object(n)
        }
        if let b = before?.items, let a = after?.items, let n = now?.items {
            let ids = Set(n.map(\.id))
            var out: [JSONValue] = n.compactMap { item in
                undoJSON(b.first { $0.id == item.id }?.value, a.first { $0.id == item.id }?.value, now: item.value)
            }
            // …and the ones the change took away, back where they were.
            for (i, item) in b.enumerated() where !ids.contains(item.id) && !a.contains(where: { $0.id == item.id }) {
                out.insert(item.value, at: min(i, out.count))
            }
            return .array(out)
        }
        return now
    }

    /// A list's items by their `id` (or a display's `key`); nil when it isn't a list of such.
    private var items: [(id: String, value: JSONValue)]? {
        guard case .array(let list) = self else { return nil }
        var out: [(id: String, value: JSONValue)] = []
        for v in list {
            guard case .object(let o) = v, case .string(let id)? = o["id"] ?? o["key"],
                  !out.contains(where: { $0.id == id }) else { return nil }
            out.append((id, v))
        }
        return out
    }

    /// Without the "last seen" times, which the app stamps by itself.
    private var unstamped: JSONValue {
        switch self {
        case .object(let o): return .object(o.filter { $0.key != "seen" }.mapValues(\.unstamped))
        case .array(let a): return .array(a.map(\.unstamped))
        default: return self
        }
    }
}
