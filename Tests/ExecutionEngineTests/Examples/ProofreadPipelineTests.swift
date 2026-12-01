//
//  ProofreadPipelineTests.swift
//  ComposablePipelines
//
//  Copyright © 2026 MacPaw Inc. All rights reserved.
//  Licensed under the Apache License, Version 2.0 (see LICENSE).
//

import Foundation
import XCTest
import PipelineAST
import PipelineDSL
@testable import Examples
@testable import ExecutionEngine

/// End-to-end execution of ``ProofreadPipeline``: with a spellchecker its edits are applied on the host
/// and no model runs; without one the pipeline sees `unavailable` and falls back to a model.
final class ProofreadPipelineTests: XCTestCase {

    /// Serves `.correction` with a fixed result (or not at all) and every model call through `models`.
    private struct ProofreadExecutor: Executor {
        let models: ScriptedExecutor
        /// `nil` stands in for a host with no spellchecker.
        let corrections: LabeledSpans?
        var onClassify: (@Sendable (String) -> Void)? = nil

        func runModel(
            config: ModelConfig, arguments: ModelArguments, onDelta: (@Sendable (String) -> Void)?
        ) async throws -> ExecutionValue {
            try await models.runModel(config: config, arguments: arguments, onDelta: onDelta)
        }

        func runClassification(
            text: ExecutionValue, task: ClassificationTask, spec: ModelSpecDescriptor?
        ) async throws -> ExecutionValue {
            onClassify?(ScriptedExecutor.decodeString(text))
            guard task == .correction, let corrections else { throw ExecutorError.noBackend }
            return try JSONEncoder().encode(corrections)
        }
    }

    private final class CallLog: @unchecked Sendable {
        private let lock = Lock()
        private(set) var inputs: [String] = []
        func record(_ input: String) { lock.lock(); inputs.append(input); lock.unlock() }
    }

    private let draft = "🙂 He don't like tea."

    private func edit(_ range: Range<Int>, _ text: String, _ replacement: String) -> LabeledSpan {
        LabeledSpan(label: LabeledSpan.grammarLabel, score: 1, utf16Range: range, text: text, replacement: replacement)
    }

    /// `Correct` inside a body that re-lowers after each commit: a building block with no state of its
    /// own, so the re-lowering neither repeats the step nor loses its result.
    private struct ReplyPipeline: Pipeline {
        typealias Output = String
        @State var draft: String
        @State var fixed = ""
        @State var reply = ""
        var body: some Pipeline {
            Correct($draft).assign(to: $fixed)
            if !fixed.isEmpty {
                Run($fixed) { "Sent: \($0)" }.assign(to: $reply)
            }
            $reply
        }
    }

    func testCorrectIsABuildingBlockInAReactiveBody() async throws {
        let calls = CallLog()
        let executor = ProofreadExecutor(
            models: ScriptedExecutor { _ in ScriptedExecutor.string("MODEL-RAN") },
            corrections: LabeledSpans(spans: [edit(3..<5, "go", "goes")]),
            onClassify: { calls.record($0) })

        let (result, _) = try await PipelineRun.runReactive(ReplyPipeline(draft: "We go home"), executor: executor)

        XCTAssertEqual(try JSONDecoder().decode(String.self, from: result), "Sent: We goes home")
        XCTAssertEqual(calls.inputs.count, 1, "re-lowering skips the completed correction instead of re-running it")
    }

    func testWithASpellcheckerTheEditsAreAppliedAndNoModelRuns() async throws {
        let log = CallLog()
        let executor = ProofreadExecutor(
            models: ScriptedExecutor { log.record($0.input); return ScriptedExecutor.string("MODEL-RAN") },
            corrections: LabeledSpans(spans: [edit(6..<11, "don't", "doesn't")]))

        let (result, _) = try await PipelineRun.runReactive(ProofreadPipeline(draft: draft), executor: executor)

        XCTAssertEqual(try JSONDecoder().decode(String.self, from: result), "🙂 He doesn't like tea.")
        XCTAssertTrue(log.inputs.isEmpty, "the tagger answered, so the generative fallback never runs")
    }

    func testACorrectDraftComesBackUnchanged() async throws {
        let executor = ProofreadExecutor(
            models: ScriptedExecutor { _ in ScriptedExecutor.string("MODEL-RAN") },
            corrections: LabeledSpans(spans: []))

        let (result, _) = try await PipelineRun.runReactive(ProofreadPipeline(draft: "He likes tea."), executor: executor)

        XCTAssertEqual(try JSONDecoder().decode(String.self, from: result), "He likes tea.",
                       "an evaluated empty result means nothing to fix, not a missing checker")
    }

    func testWithoutASpellcheckerAModelProofreadsTheDraft() async throws {
        let log = CallLog()
        let executor = ProofreadExecutor(
            models: ScriptedExecutor { log.record($0.input); return ScriptedExecutor.string("He doesn't like tea.") },
            corrections: nil)

        let pipeline = ProofreadPipeline(draft: draft)
        let (result, events) = try await PipelineRun.runReactive(pipeline, executor: executor)

        XCTAssertEqual(try JSONDecoder().decode(String.self, from: result), "He doesn't like tea.")
        XCTAssertEqual(log.inputs.count, 1, "unavailable takes the fallback once")
        XCTAssertTrue(log.inputs.first?.contains("don't") ?? false, "the model is handed the draft")
        let fixes = try XCTUnwrap(events.lastValue(forSlot: pipeline.$fixes.id))
        XCTAssertEqual(try JSONDecoder().decode(LabeledSpans.self, from: fixes), .unavailable)
    }
}
