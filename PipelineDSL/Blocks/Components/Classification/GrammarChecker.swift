//
//  GrammarChecker.swift
//  ComposablePipelines
//
//  Copyright © 2026 MacPaw Inc. All rights reserved.
//  Licensed under the Apache License, Version 2.0 (see LICENSE).
//

import PipelineAST

/// Grammar and spelling correction spelled as a classifier: the `.correction` task, a GECToR tagger that
/// labels every token with an edit in one encoder pass per round.
///
/// `Detect(text, using: GrammarChecker())` returns ``LabeledSpans``: one span per edit, labeled
/// ``LabeledSpan/grammarLabel``, with the corrected wording in ``LabeledSpan/replacement``.
/// ``LabeledSpans/correcting(_:)`` applies them. There is no prompt: the task is in the weights, and the
/// text is the only input. An empty result is a correct text only when `status == .evaluated`; with no
/// backend it is `.unavailable`, so applying it leaves the text as it was.
///
/// ```swift
/// $fixes.set { Detect(using: GrammarChecker()) { $draft.get() } }
/// Run($fixes, $draft) { fixes, draft in fixes.correcting(draft) }.assign(to: $fixed)
/// ```
///
/// The default runtime serves this kind with `LiquidAI/LFM2.5-Encoder-350M-Spellchecker` in 8-bit.
/// Its `score` is `1` for every edit: the tagger does not report a per-edit confidence.
public struct GrammarChecker: Classifier {
    public typealias Output = LabeledSpans

    public let spec: ModelSpecDescriptor?

    public init(spec: ModelSpecDescriptor? = nil) {
        self.spec = spec
    }

    public var task: ClassificationTask { .correction }
}
