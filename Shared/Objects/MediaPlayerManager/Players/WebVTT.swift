//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// Standalone WebVTT cues use the media's time base, not an HLS segment's timestamp map.
struct WebVTT: Sendable {

    struct Cue: Sendable {

        let start: Double
        let end: Double
        let runs: [Run]

        var text: String {
            runs.map(\.text).joined()
        }
    }

    struct Run: Sendable {

        enum Style: String, Sendable {

            case italic = "i"
            case bold = "b"
            case underline = "u"
        }

        let text: String
        let styles: Set<Style>
    }

    enum ParseError: Error {

        case invalidHeader
    }

    let cues: [Cue]
    private let latestEnd: [Double]

    init(data: Data) throws {
        guard var source = String(data: data, encoding: .utf8) else { throw ParseError.invalidHeader }

        if source.first == "\u{FEFF}" {
            source.removeFirst()
        }

        var lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let header = lines.first?.split(whereSeparator: \.isWhitespace).first, header == "WEBVTT" else {
            throw ParseError.invalidHeader
        }

        // Drop the header (and optional metadata), then parse cue blocks independently.
        lines.removeFirst()
        var parsed: [Cue] = []

        let markup = try NSRegularExpression(pattern: #"</?[a-zA-Z][^<>\n]*>|<\d[\d:.]*>|&(?:[a-zA-Z]+|#[0-9]+|#[xX][0-9a-fA-F]+);"#)

        for block in lines.drop(while: { !$0.allSatisfy(\.isWhitespace) }).split(whereSeparator: { $0.allSatisfy(\.isWhitespace) }) {
            guard let first = block.first,
                  first != "NOTE",
                  !first.hasPrefix("NOTE "),
                  !first.hasPrefix("NOTE\t"),
                  first != "STYLE",
                  first != "REGION" else { continue }

            let timing = first.contains("-->") ? block.startIndex : block.index(after: block.startIndex)
            guard timing < block.endIndex else { continue }

            let fields = block[timing].split(whereSeparator: \.isWhitespace)
            guard fields.count >= 3,
                  fields[1] == "-->",
                  let start = Self.seconds(fields[0]),
                  let end = Self.seconds(fields[2]),
                  end > start else { continue }

            let payload = block.suffix(from: block.index(after: timing)).joined(separator: "\n")
            let runs = Self.runs(in: payload, matching: markup)
            if !runs.isEmpty {
                parsed.append(Cue(start: start, end: end, runs: runs))
            }
        }

        cues = parsed.sorted { $0.start < $1.start }
        var end: Double = 0
        latestEnd = cues.map {
            end = max(end, $0.end)
            return end
        }
    }

    /// Cue starts are inclusive and ends exclusive. Prefix maxima allow finding overlaps
    /// even when the most recently started cue has already ended.
    func activeCueIndices(at seconds: Double) -> [Int] {
        guard seconds.isFinite, seconds >= 0 else { return [] }

        let end = firstIndex { cues[$0].start > seconds }
        let start = firstIndex(before: end) { latestEnd[$0] > seconds }
        return (start ..< end).filter { cues[$0].end > seconds }
    }

    private func firstIndex(before end: Int? = nil, where predicate: (Int) -> Bool) -> Int {
        var low = 0
        var high = end ?? cues.count

        while low < high {
            let middle = low + (high - low) / 2
            if predicate(middle) {
                high = middle
            } else {
                low = middle + 1
            }
        }

        return low
    }

    private static func seconds(_ timestamp: Substring) -> Double? {
        let fields = timestamp.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2 || fields.count == 3 else { return nil }

        let seconds = fields[fields.count - 1].split(separator: ".", omittingEmptySubsequences: false)

        func digits(_ field: Substring, count: Int? = nil) -> Int? {
            guard count.map({ field.utf8.count == $0 }) ?? true,
                  field.utf8.allSatisfy({ (48 ... 57).contains($0) }) else { return nil }

            return Int(field)
        }

        guard let minutes = digits(fields[fields.count - 2], count: 2),
              minutes < 60,
              seconds.count == 2,
              let whole = digits(seconds[0], count: 2),
              whole < 60,
              let milliseconds = digits(seconds[1], count: 3) else { return nil }

        let hours = fields.count == 3 ? digits(fields[0]) : 0
        guard let hours else { return nil }

        return Double(hours) * 3600 + Double(minutes * 60 + whole) + Double(milliseconds) / 1000
    }

    private static func runs(in text: String, matching markup: NSRegularExpression) -> [Run] {
        var runs: [Run] = []
        var styles: [Run.Style] = []
        var buffer = ""
        var cursor = text.startIndex

        for match in markup.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }

            buffer += text[cursor ..< range.lowerBound]
            let token = text[range]
            cursor = range.upperBound

            if token.hasPrefix("&") {
                buffer += entity(token) ?? String(token)
            } else {
                let closing = token.hasPrefix("</")
                let tag = token.dropFirst(closing ? 2 : 1).prefix { !$0.isWhitespace && $0 != "." && $0 != ">" && $0 != "/" }
                if tag == "br", !closing {
                    buffer += "\n"
                }
                guard let style = Run.Style(rawValue: tag.lowercased()) else { continue }

                if !buffer.isEmpty {
                    runs.append(Run(text: buffer, styles: Set(styles)))
                    buffer = ""
                }
                if closing {
                    if let index = styles.lastIndex(of: style) {
                        styles.remove(at: index)
                    }
                } else {
                    styles.append(style)
                }
            }
        }

        buffer += text[cursor...]
        if !buffer.isEmpty {
            runs.append(Run(text: buffer, styles: Set(styles)))
        }
        return runs
    }

    private static func entity(_ token: Substring) -> String? {
        switch token {
        case "&amp;": "&"
        case "&lt;": "<"
        case "&gt;": ">"
        case "&nbsp;": "\u{00A0}"
        case "&lrm;": "\u{200E}"
        case "&rlm;": "\u{200F}"
        case "&quot;": "\""
        case "&apos;": "'"
        default:
            if token.hasPrefix("&#") {
                numericEntity(token.dropFirst(2).dropLast())
            } else {
                nil
            }
        }
    }

    private static func numericEntity(_ digits: Substring) -> String? {
        let hex = digits.first == "x" || digits.first == "X"
        guard let value = UInt32(hex ? digits.dropFirst() : digits, radix: hex ? 16 : 10),
              value != 0,
              let scalar = Unicode.Scalar(value) else { return nil }

        return String(scalar)
    }
}
