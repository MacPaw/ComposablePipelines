//
//  LabeledSpans.swift
//  ComposablePipelines
//
//  Copyright © 2026 MacPaw Inc. All rights reserved.
//  Licensed under the Apache License, Version 2.0 (see LICENSE).
//

/// One labeled range of the text a classification step received.
///
/// Offsets are **UTF-16 code units** of that exact text, half-open. UTF-16 is the unit of `NSRange`,
/// attributed strings, JavaScript and ICU, so a host highlights or redacts a span with no conversion and
/// the JSON stays portable; grapheme offsets would depend on the peer's Unicode tables. `text` is the
/// matched substring, so a span is displayable on its own and a mismatch with an edited source is
/// detectable.
///
/// A `.correction` span also carries `replacement`, the wording that should stand in for `text`; it is
/// `nil` for every other task and absent from the JSON then.
public struct LabeledSpan: Codable, Equatable, Hashable, Sendable {
    public let label: String
    public let score: Float
    public let utf16Range: Range<Int>
    public let text: String
    public let replacement: String?

    public init(label: String, score: Float, utf16Range: Range<Int>, text: String, replacement: String? = nil) {
        self.label = label
        self.score = score
        self.utf16Range = utf16Range
        self.text = text
        self.replacement = replacement
    }

    /// The label of every `.correction` span.
    public static let grammarLabel = "grammar"

    /// The span as a `String.Index` range into `source`, or `nil` when the offsets fall outside it.
    public func range(in source: String) -> Range<String.Index>? {
        Self.range(utf16Range, in: source)
    }

    static func range(_ utf16Range: Range<Int>, in source: String) -> Range<String.Index>? {
        let utf16 = source.utf16
        guard utf16Range.lowerBound >= 0, utf16Range.upperBound <= utf16.count else { return nil }
        let lower = utf16.index(utf16.startIndex, offsetBy: utf16Range.lowerBound)
        let upper = utf16.index(utf16.startIndex, offsetBy: utf16Range.upperBound)
        return lower..<upper
    }
}

/// The result of a `.token`, `.zeroShotToken` or `.correction` classification.
///
/// A span matching several rules appears once per label. An empty `spans` means a clean text only when
/// ``isEvaluated``.
public struct LabeledSpans: Codable, Equatable, Hashable, Sendable {
    public let status: ClassificationStatus
    public let spans: [LabeledSpan]

    /// An evaluated result.
    public init(spans: [LabeledSpan]) {
        self.init(status: .evaluated, spans: spans)
    }

    public init(status: ClassificationStatus, spans: [LabeledSpan]) {
        self.status = status
        self.spans = spans
    }

    public var isEvaluated: Bool { status == .evaluated }

    /// The spans carrying `label`, in text order.
    public func spans(labeled label: String) -> [LabeledSpan] {
        spans.filter { $0.label == label }.sorted { $0.utf16Range.lowerBound < $1.utf16Range.lowerBound }
    }

    /// `text` with every span replaced by `replacement(labels)`, where `labels` are the distinct labels
    /// of the spans covering that stretch, in text order.
    ///
    /// Overlapping spans are merged first: a model's spans are disjoint, but widening them to `Character`
    /// boundaries can make two neighbours share a grapheme, and replacing them one by one would leave
    /// part of one in the text. Offsets outside `text` are ignored. The caller decides what an
    /// unevaluated result means; this replaces whatever spans are present.
    public func redacting(_ text: String, with replacement: ([String]) -> String) -> String {
        var regions: [(range: Range<Int>, labels: [String])] = []
        for span in spans.sorted(by: { $0.utf16Range.lowerBound < $1.utf16Range.lowerBound }) {
            if let last = regions.last, span.utf16Range.lowerBound < last.range.upperBound {
                regions[regions.count - 1].range = last.range.lowerBound..<max(last.range.upperBound, span.utf16Range.upperBound)
                if !last.labels.contains(span.label) { regions[regions.count - 1].labels.append(span.label) }
            } else {
                regions.append((span.utf16Range, [span.label]))
            }
        }
        var result = text
        for region in regions.reversed() {
            guard let range = LabeledSpan.range(region.range, in: result) else { continue }
            result.replaceSubrange(range, with: replacement(region.labels))
        }
        return result
    }

    /// `text` with every span that carries a ``LabeledSpan/replacement`` replaced by it: a `.correction`
    /// result applied to the text it was computed from.
    ///
    /// A span is skipped when its offsets fall outside `text`, when its recorded `text` no longer matches
    /// what is there (the source was edited since), or when it overlaps an earlier span; a corrector's
    /// edits are disjoint, so the last case only guards against a malformed result. Spans without a
    /// replacement are left alone. An unevaluated result returns `text` unchanged.
    public func correcting(_ text: String) -> String {
        // Checked, not assumed: the public initializer and the decoder both accept spans beside a
        // non-evaluated status, and such spans are not a correction of anything.
        guard isEvaluated else { return text }
        // Equal starts by end, so a zero-width insertion at an edit's start comes first and both apply.
        let ordered = spans.sorted {
            ($0.utf16Range.lowerBound, $0.utf16Range.upperBound) < ($1.utf16Range.lowerBound, $1.utf16Range.upperBound)
        }
        // One forward pass over the source: each kept edit copies the untouched text before it, then its
        // replacement. Replacing in place would copy the rest of the text once per edit.
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var cursor = text.startIndex
        var lastUpper: Int?
        for span in ordered {
            guard let replacement = span.replacement,
                  let range = span.range(in: text), text[range] == span.text,
                  lastUpper.map({ span.utf16Range.lowerBound >= $0 }) ?? true
            else { continue }
            result += text[cursor..<range.lowerBound]
            result += replacement
            cursor = range.upperBound
            lastUpper = span.utf16Range.upperBound
        }
        result += text[cursor...]
        return result
    }

    /// What a pipeline gets when no backend is available: no spans, and no claim that the text is clean.
    public static let unavailable = LabeledSpans(status: .unavailable, spans: [])
}
