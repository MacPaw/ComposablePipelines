//
//  Correct.swift
//  ComposablePipelines
//
//  Copyright © 2026 MacPaw Inc. All rights reserved.
//  Licensed under the Apache License, Version 2.0 (see LICENSE).
//

import PipelineAST

/// Corrects grammar and spelling and returns the corrected text: ``Detect`` with a ``GrammarChecker``,
/// then ``LabeledSpans/correcting(_:)`` on the host, as one step.
///
/// ```swift
/// Correct($draft).assign(to: $fixed)
/// $reply.set { Correct(userMessage) }
/// ```
///
/// Use it anywhere in a `body`: it keeps no `@State` of its own, so a re-lowering rebuilds nothing.
/// The text is a slot or a constant because the step reads it twice, once for the tagger and once to
/// apply the edits; computing it inline would run that computation twice. With no spellchecker the
/// text comes back unchanged. When a pipeline needs to tell that apart from "nothing to fix", or wants
/// the edits themselves, use `Detect(using: GrammarChecker())` and read `status`.
public struct Correct: Pipeline {
    public typealias Output = String

    public let checker: GrammarChecker
    private let text: any Pipeline

    /// Corrects the text a slot holds when the step runs.
    public init(_ text: Binding<String>, using checker: GrammarChecker = GrammarChecker()) {
        self.checker = checker
        self.text = text.representedAsPipeline
    }

    /// Corrects a fixed text.
    public init(_ text: String, using checker: GrammarChecker = GrammarChecker()) {
        self.checker = checker
        self.text = Just(value: text)
    }

    public var body: some Pipeline {
        let pair = CorrectionPair(fixes: .leaf(.classify(text: text.pipelineGraph, task: checker.task, spec: checker.spec)),
                                  text: text.pipelineGraph)
        return Run(input: { pair }) { (pair: Combined2<LabeledSpans, String>) in
            pair.first.correcting(pair.second)
        }
    }
}

/// The edits and the text they apply to, resolved together into one ``PipelineGraphLeaf/combine(_:)``.
private struct CorrectionPair: LeafPipeline, @unchecked Sendable {
    typealias Output = Combined2<LabeledSpans, String>
    let fixes: PipelineGraph
    let text: PipelineGraph

    var pipelineGraph: PipelineGraph {
        .leaf(.combine([fixes, text]))
    }
}
