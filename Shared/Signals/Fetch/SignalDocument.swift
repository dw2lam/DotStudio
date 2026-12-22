//  SignalDocument.swift — a signal's value out of what was fetched or read: the JSON Pointer, the
//  outline test_signal shows, numbers, words and yes/no.

import Foundation

enum JSONPointer {
    static func resolve(_ doc: Any, _ pointer: String?) -> Any? {
        guard let pointer, !pointer.isEmpty else { return doc }
        guard pointer.hasPrefix("/") else { return nil }
        var cur: Any = doc
        for raw in pointer.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            let token = raw.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            if let o = cur as? [String: Any], let next = o[token] { cur = next }
            else if let a = cur as? [Any], let i = Int(token), a.indices.contains(i) { cur = a[i] }
            else { return nil }
        }
        return cur
    }

    static func escape(_ key: String) -> String {
        key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }

    /// Up to `limit` leaves (pointer → number / bool / string ≤ 40 characters), depth first.
    static func outline(_ doc: Any, limit: Int = 60) -> [SignalOutlineItem] {
        var out: [SignalOutlineItem] = []
        func walk(_ v: Any, _ path: String, _ depth: Int) {
            guard out.count < limit, depth < 12 else { return }
            if let o = v as? [String: Any] {
                for k in o.keys.sorted() { walk(o[k]!, path + "/" + escape(k), depth + 1) }
            } else if let a = v as? [Any] {
                for (i, x) in a.prefix(20).enumerated() { walk(x, path + "/\(i)", depth + 1) }
            } else if let leaf = leafValue(v) {
                out.append(SignalOutlineItem(pointer: path, value: leaf))
            }
        }
        walk(doc, "", 0)
        return out
    }

    static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    static func leafValue(_ v: Any) -> JSONValue? {
        if let n = v as? NSNumber {
            if isBool(n) { return .bool(n.boolValue) }
            let d = n.doubleValue
            return d.isFinite ? .number(d) : nil
        }
        if let s = v as? String { return .string(s.count > 40 ? String(s.prefix(39)) + "…" : s) }
        return nil
    }
}

enum SignalExtract {
    enum Outcome { case value(SignalValue), problem(String) }

    /// The signal's value from a parsed document (JSON) or plain text, as SignalValue (no `at`).
    static func value(_ s: Signal, json: Any?, text: String?) -> Outcome {
        let raw: Any
        if let json {
            guard let r = JSONPointer.resolve(json, s.pointer) else { return .problem("Nothing at \(s.pointer ?? "")") }
            raw = r
        } else {
            let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return .problem("Empty") }
            raw = String(t.split(separator: "\n").first ?? "")
        }
        switch s.valueType {
        case .number:
            var d: Double?
            if let n = raw as? NSNumber { d = n.doubleValue }
            else if let str = raw as? String { d = Double(str.trimmingCharacters(in: .whitespaces)) }
            guard let x = d, x.isFinite else { return .problem("Not a number") }
            let y = x * (s.scale ?? 1) + (s.offset ?? 0)
            return y.isFinite ? .value(SignalValue(v: y)) : .problem("Not a number")
        case .bool:
            if let n = raw as? NSNumber { return .value(SignalValue(v: n.doubleValue != 0 ? 1 : 0)) }
            if let str = (raw as? String)?.lowercased().trimmingCharacters(in: .whitespaces) {
                if ["true", "yes", "on", "1"].contains(str) { return .value(SignalValue(v: 1)) }
                if ["false", "no", "off", "0"].contains(str) { return .value(SignalValue(v: 0)) }
            }
            return .problem("Not yes or no")
        case .string:
            if let str = raw as? String {
                let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? .problem("Empty") : .value(SignalValue(s: String(t.prefix(64))))
            }
            if let n = raw as? NSNumber {
                return .value(SignalValue(s: JSONPointer.isBool(n) ? (n.boolValue ? "true" : "false") : SignalValue.format(n.doubleValue)))
            }
            return .problem("Not a word")
        }
    }

    /// Parse bytes as JSON, else as text (a file signal may be either).
    static func parse(_ data: Data, preferJSON: Bool) -> (json: Any?, text: String?) {
        if let j = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) { return (j, nil) }
        if preferJSON { return (nil, nil) }
        return (nil, String(data: data, encoding: .utf8))
    }
}
