//  FiniteNumber.swift — the number format of the typed number fields: a plain number, and only one
//  that can be saved. "nan", "inf" and 1e400 also read as numbers, but JSON has none of them, so one
//  in the library would stop every later save. Refused, the field goes back to what it was.

import Foundation

struct FiniteNumber: ParseableFormatStyle {
    private var style = FloatingPointFormatStyle<Double>.number
    var parseStrategy: Strategy { Strategy(style: style) }

    func format(_ value: Double) -> String { style.format(value) }

    func locale(_ locale: Locale) -> FiniteNumber {
        var s = self
        s.style = style.locale(locale)
        return s
    }

    struct Strategy: ParseStrategy {
        fileprivate var style: FloatingPointFormatStyle<Double>

        func parse(_ text: String) throws -> Double {
            let n = try style.parseStrategy.parse(text)
            guard n.isFinite else { throw CocoaError(.formatting) }
            return n
        }
    }
}

extension FormatStyle where Self == FiniteNumber {
    static var finiteNumber: FiniteNumber { FiniteNumber() }
}
