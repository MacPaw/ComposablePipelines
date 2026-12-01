//
//  ProofreadPipeline.swift
//  ComposablePipelines
//
//  Copyright © 2026 MacPaw Inc. All rights reserved.
//  Licensed under the Apache License, Version 2.0 (see LICENSE).
//

import PipelineDSL

/// Corrects grammar and spelling in a draft and returns the corrected text.
///
/// Demonstrates:
/// - `Detect(using: GrammarChecker())` — a tagger, not a prompt: the draft is the only input, and the
///   result is one span per edit with its `replacement`.
/// - Applying the edits on the host with a two-binding `Run` and `LabeledSpans.correcting(_:)`.
/// - Branching on `status`: with no spellchecker the result is `.unavailable`, never an empty "no
///   errors", so the pipeline can tell the two apart and fall back to a generative proofread.
struct ProofreadPipeline: Pipeline {
    typealias Output = String

    @State var draft: String
    @State var fixes = LabeledSpans.unavailable
    @State var corrected = ""

    var body: some Pipeline {
        $fixes.set { Detect(using: GrammarChecker()) { $draft.get() } }

        if fixes.isEvaluated {
            // The tagger ran: apply its edits. An empty result means the draft was already correct.
            Run($fixes, $draft) { fixes, draft in fixes.correcting(draft) }
                .assign(to: $corrected)
        } else {
            // No spellchecker on this host: ask a model instead.
            Model<String>(
                "Fix grammar and spelling only. Change nothing else. Reply with the corrected text alone.",
                requirements: ModelSelectionRequirements(traits: [.quick, .localOnly])
            )
            .input { $draft }
            .assign(to: $corrected)
        }

        $corrected
    }
}
