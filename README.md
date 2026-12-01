# Composable Pipelines

![Composable Pipelines](.github/header.png)

![Swift 6.1+](https://img.shields.io/badge/Swift-6.1%2B-F05138.svg)
![Platforms: macOS 14+ | iOS 17+ | Linux](https://img.shields.io/badge/platforms-macOS%2014%2B%20%7C%20iOS%2017%2B%20%7C%20Linux-1E88E5.svg)
![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-43A047.svg)

**An intermediate representation and compiler for AI pipelines in Swift.**

Composable Pipelines separates an AI pipeline into three layers with well-defined boundaries: a
declarative *front end* (result-builder surface syntax), a serializable *representation* (a
`Codable` AST that serves as the intermediate representation), and a pluggable *backend*
(execution). You author a pipeline declaratively; it **lowers** to the IR; a **compiler** analyzes
the data dependencies and emits an execution graph; and an observable interpreter — the **walker**
— runs that graph with incremental, epoch-based re-execution, delegating every model and tool step
to a backend you supply through a single `Executor` interface.

The same primitives scale from a two-step summary to a full **tool-calling agent**: loops, tools,
and branching are ordinary pipeline constructs. See the
[coding-agent worked example](#worked-example-a-coding-agent-as-a-pipeline) — a real agent built
entirely on this DSL.

```swift
import ComposablePipelines

struct Summary: Pipeline {
    typealias Output = String
    let document: String

    @State var keyPoints = ""
    @State var summary = ""

    var body: some Pipeline {
        Model<String>("Extract the 5 key points.")         // step 1 → slot
            .message(document)
            .assign(to: $keyPoints)
        Model<String>("Write a concise summary from these points.")   // step 2 reads step 1
            .input { $keyPoints }
            .assign(to: $summary)
        $summary                                           // pipeline output
    }
}
```

No manual graph wiring, no callback pyramids: dependencies between steps are inferred from the
`@State` slots they read and write.

Branch on a model's output with **native control flow** — the graph re-evaluates once the value
lands:

```swift
struct Triage: Pipeline {
    typealias Output = String
    let ticket: String

    @State var severity = ""
    @State var reply = ""

    var body: some Pipeline {
        Model<String>("Reply 'high' or 'low'.").message(ticket).assign(to: $severity)   // classify
        if severity == "high" {                            // native `if`, re-evaluated on the result
            Model<String>("Draft an urgent reply.").message(ticket).assign(to: $reply)
        } else {
            $reply.set("Queued for standard handling.")    // a plain value is a step, too
        }
        $reply                                             // pipeline output
    }
}
```

→ More patterns in the [examples guide](docs/examples.md): retrieval, map-reduce (`ForEach`),
model-tier routing, a self-healing retry loop, and a tool-calling agent.

## How it works

```mermaid
flowchart LR
    subgraph client["client · authoring (by default)"]
        A["<b>Front end</b><br/>result-builder DSL"] --> B["<b>Lower</b><br/>Codable AST / IR"]
    end
    subgraph backend["backend · execution (by default)"]
        C["<b>Compile</b><br/>→ execution graph"] --> D["<b>Interpret</b><br/>walker + incremental re-exec"]
        D -- "model / tool step" --> E["<b>Executor</b>"]
        E -- "result" --> D
    end
    B -- "serialize / ship AST" --> C
```

Three separable stages. **Lowering** turns the declarative body into a `Codable` AST — the
intermediate representation. **Compilation** analyzes the data dependencies between `@State` slots
and emits an execution graph, parallelizing independent steps. **Interpretation** walks that graph:
the walker owns ordering, parallelism, state, and epoch-based incremental re-execution, while the
`Executor` backend owns *how a step runs*.

The `Codable` AST is the natural **client/backend boundary**: authoring and lowering typically run
on a client, and everything after the AST — compilation, interpretation, and execution — on a
backend that decodes it. But that boundary is a deployment choice, not a rule: run every stage in
one process, or place the split wherever suits you. The layers never leak into each other; the AST
is the contract between them.

Composable Pipelines is the open authoring, IR, and compiler layer of **Elix**, MacPaw's
proprietary AI engine. Elix supplies a production `Executor` backend for these pipelines;
everything in this repository is the layer *above* that proprietary execution. For the design and
rationale, see the technical note
[**Composable AI Pipelines**](https://research.macpaw.com/publications/composable-ai-pipelines).

## Why

- **Declarative front end, inferred graph.** Author with `@PipelineBuilder`, `@State`, and native
  `if`/`switch`; the execution graph is derived from the data dependencies between state slots, not
  wired by hand.
- **Bring your own runtime.** The walker never runs a model itself; it calls an `Executor` you
  implement — a local model, a hosted API, a remote service, anything. `MockExecutor` ships for
  tests, and a Foundation-only `OpenAIChatExecutor` talks to any OpenAI-compatible endpoint.
- **The AST is the wire format — and the client/backend seam.** A pipeline lowers to a `Codable`
  AST on the client; a backend decodes it, compiles, and runs it. Everything after AST generation
  is the backend's job by default — though you're free to place the split anywhere, or run it all
  in one process. The same pipeline crosses the wire either way.
- **Incremental re-execution.** State writes advance an epoch; on re-evaluation the walker skips
  the unchanged graph prefix instead of re-running completed work — which is what makes reactive
  `While` loops and value-dependent branching cheap.
- **Dependency-light.** Resolves on Foundation and swift-syntax. No proprietary dependencies.

## Install

```swift
.package(url: "https://github.com/MacPaw/ComposablePipelines", from: "0.1.0")
```

The umbrella product re-exports the whole stack:

```swift
.target(name: "MyApp", dependencies: [
    .product(name: "ComposablePipelines", package: "ComposablePipelines"),
])
```

```swift
import ComposablePipelines   // one import: DSL + AST + compiler + walker
```

Prefer narrower imports? Depend on the individual products instead — `PipelineAST`,
`PipelineDSL`, `PipelineCompiler`, `ExecutionEngine`. Requires a Swift 6.1+ toolchain; runs on
macOS 14+, iOS 17+, and Linux.

## Build pipelines with your AI agent

An agent **skill** aggregates the API, patterns, and common pitfalls of building pipelines, so your
AI coding agent authors and debugs them correctly. Install it for the major agents:

```bash
curl -fsSL https://raw.githubusercontent.com/MacPaw/ComposablePipelines/main/.claude/skills/install.sh | sh
```

The script installs every bundled skill into the skill directory of each supported agent it finds
(Claude Code, Codex, opencode, Gemini CLI, Copilot CLI); set `SKILL_DIRS` to choose destinations.
Each skill activates automatically when you work in a project that uses ComposablePipelines. Source:
[`.claude/skills/`](.claude/skills/).

## Run it end to end

The walker delegates each model step to your `Executor`:

```swift
import ComposablePipelines

struct EchoExecutor: Executor {
    func runModel(
        config: ModelConfig,
        arguments: ModelArguments,
        onDelta: (@Sendable (String) -> Void)?
    ) async throws -> ExecutionValue {
        let system = arguments.systemPrompt
        let text: String
        if case .string(let message)? = arguments.message { text = message } else { text = "" }
        return try JSONEncoder().encode("[\(system)] \(text)")   // call a real model here
    }
}

let pipeline = Summary(document: "…")
let graph    = PipelineCompiler().compile(pipeline.loweredGraph())
let walker   = PipelineWalker(executor: EchoExecutor())

let result = try await walker.run(graph: graph) { event in
    print(event)            // observe step lifecycle, state updates, progress
}
print(try JSONDecoder().decode(String.self, from: result))
```

`MockExecutor` ships so the package runs out of the box — model steps return an empty placeholder,
enough to exercise graph shape in demos and tests.

### Against a real model

`OpenAIChatExecutor` (Foundation-only) talks to any OpenAI-compatible endpoint. The bundled
`cp-demo` executable runs a three-step **draft → revise → polish** pipeline on a topic you pass in
— compile, walk, stream the step/state events to stderr, print the finished paragraph. It's
configured entirely through environment variables:

| Variable | Required | Default | Notes |
| --- | --- | --- | --- |
| `OPENAI_API_KEY` | yes | — | Any non-empty value. Local servers usually ignore it — pass `x`. |
| `OPENAI_BASE_URL` | no | `https://api.openai.com/v1` | Any OpenAI-compatible endpoint. |
| `OPENAI_MODEL` | no | `gpt-4o-mini` | Model id the endpoint serves. |

```bash
# OpenAI
export OPENAI_API_KEY=sk-...
swift run cp-demo "Swift result builders"

# Any OpenAI-compatible endpoint — local or remote (Ollama, LM Studio, mlx-lm, vLLM, …).
# Pass a throwaway key for servers that don't require auth.
OPENAI_API_KEY=x OPENAI_BASE_URL=http://localhost:1977/v1 OPENAI_MODEL=your-model \
  swift run cp-demo "Swift result builders"
```

> **Output limits.** The demo requests a generous `max_tokens` (the API-reported cap,
> `OPENAI_MAX_OUTPUT_TOKENS`, or a default) so servers with a small default output cap — some local
> mlx setups cap at 512 — don't truncate a reasoning model before it replies. If a large single
> write is still cut short, raise `OPENAI_MAX_OUTPUT_TOKENS`. The context window is discovered from
> the API, `OPENAI_CONTEXT_TOKENS`, or a known-model default.

## Worked example: a coding agent as a pipeline

The DSL isn't only for linear flows. `cp-agent` is a real, tool-using coding agent — read, list,
search, write, edit files and run `bash` — with a dark, interactive terminal chat UI. The entire
agent loop *is* a pipeline, and it's a compact tour of how you engineer non-trivial pipelines.

![cp-agent building a double-pendulum simulation](.github/cp-agent-demo.png)

```bash
OPENAI_API_KEY=x OPENAI_BASE_URL=http://localhost:1977/v1 OPENAI_MODEL=your-local-model \
  swift run cp-agent ./scratch-dir
```

Here is the shape of the loop (abridged — the shipped [`AgentLoop`](ComposablePipelines/AgentLoop.swift),
which [`CodingAgentPipeline`](CodingAgent/CodingAgentPipeline.swift) wraps with coding defaults, adds
context compaction, stall recovery, window-aware budgeting, and [stop policies](ComposablePipelines/StopPolicy.swift)
declared as modifiers:

```swift
let loop = AgentLoop(task: task, tools: tools, systemPrompt: prompt, maxTurns: 30)
    .finishTool()                 // a `finish` call ends the run with its message as the answer
    .probe(watching: workspace)   // warn the agent off a fixed point; warned again later → answer now
    .answerOnLastTurn()           // the budget's last turn is a text answer, not a tool call
```

A run that continues a conversation — a chat follow-up such as "ok so which" — passes the earlier
turns as `conversation:`. They go ahead of the task on every request, and trimming and compaction
keep them whole: only what the run adds after the task is summarized.

`finish` exists because small models that are calling tools rarely produce the tool-free turn
below. Build the loop and apply its modifiers once — as the root pipeline or a stored property set
in `init`; a loop created or modified inside a `body` traps, since it would get fresh `@State` slots
every turn — and build a fresh one for each run, since its stop policies remember the run they
watched):

```swift
struct CodingAgentPipeline: Pipeline {
    typealias Output = String
    let task: String
    let tools: [any ToolExecutor]

    @State var transcript: String
    @State var lastTurn = ModelTurn()
    @State var reply = ""
    @State var turns = 0

    var body: some Pipeline {
        // The agent loop is a reactive While: it re-reads committed state each iteration.
        While(reply.isEmpty && turns < maxTurns) {
            // 1. Ask the model, advertising the available tools.
            Model<ModelTurn>(systemPrompt)
                .tools(tools.map(\.descriptor))
                .input { $transcript }
                .assign(to: $lastTurn)
            // 2. Run whatever tools the model called; append the results to the transcript.
            Run($lastTurn) { turn in
                guard let calls = turn.toolCalls, !calls.isEmpty else { return transcript }
                var updated = transcript
                for call in calls {
                    let output = try await ToolRegistry(tools).executeJSON(
                        toolName: call.name, inputJSON: Data(call.arguments.utf8))
                    updated += "\n[\(call.name)] " + String(decoding: output, as: UTF8.self)
                }
                return updated
            }
            .assign(to: $transcript)
            // 3. A turn with tool calls keeps looping; a tool-free turn is the final answer.
            Run($lastTurn) { turn in
                (turn.toolCalls?.isEmpty == false) ? "" : (turn.reply ?? "")
            }
            .assign(to: $reply)
            $turns.map { $0 + 1 }.assign(to: $turns)
        }
        $reply
    }
}
```

**What this teaches about engineering pipelines:**

- **A loop is a primitive, not a special case.** The agent's turn loop is a `While` whose condition
  reads ordinary `@State`. Because state writes advance epochs, the walker re-lowers and re-runs
  only what changed each iteration — no bespoke agent runtime required.
- **Tools are client work, expressed as `Run`.** The model returns a `ModelTurn` carrying
  `toolCalls`; a `Run` step dispatches them through a `ToolRegistry` and folds the results back
  into state. Model steps and client steps compose in the same graph.
- **Tools stay client-side.** The loop takes any `ToolExecutor` — the bundled file/`bash` tools are
  `ModelTool`s, and a host can pass its own implementations instead (with a system prompt written
  for them) — locally executed through the registry captured by the `Run` step. The framework itself
  carries only `ToolDescriptor`s; implementations never enter the graph.
- **Cross-cutting concerns are sub-pipelines.** When the transcript approaches the model's context
  window, a compaction *sub-pipeline* summarizes the older middle and rewrites state in place —
  composed into the loop, not bolted onto it. The tail it keeps always keeps its newest thought,
  whatever the budget: it is the plan the next turn follows. `.compacting(_:)` chooses what the
  summarizer reads (by default a transcript to recap; or the task with a report of calls and
  results to pull the needed facts from, for an executor that can keep the summarizer from
  calling) and whether its turn may open a tool call (by default not: an executor that honours
  it bans the call grammar, so the reply is text). A summarizer turn that spent its whole output
  on its thought and replied nothing changes nothing; the loop compacts again without thinking.
- **A thinking model keeps seeing its newest thought.** With `replaysReasoning` (on for the local
  executor) each assistant turn goes back with its reasoning, and every work turn asks the chat
  template to keep it (`preserve_thinking`: the template's own rule keeps only the turns after the
  last user message, and the loop's nudges are user messages). By default the history keeps every
  thought until it is two thirds of the way to the compaction trigger, then the newest alone
  (`.retainingReasoning(_:)`): the newest thought is the plan the next turn follows — without it
  the model redoes finished steps — and the older ones are the first thing given up under pressure.
- **Swap the whole agent behind a protocol.** The terminal UI depends only on a `ChatAgent`
  ([`ChatAgent`](CodingAgent/ChatAgent.swift)); `CodingAgentAdapter` wires this pipeline behind it,
  so another model or a remote service is a drop-in replacement.
- **Reactive runs have one entry point.** [`PipelineRunner`](ComposablePipelines/PipelineRunner.swift)
  drives any `While`/branching pipeline — re-lowering and recompiling as committed state evolves.

> **Safety:** file tools are confined to the working directory (path-escape and symlink traversal
> are rejected). `bash` is an escape hatch — it runs with the directory as its cwd but is not
> otherwise sandboxed, so point the agent at a scratch directory and a model you trust.

> **Reusing the pieces.** `AgentLoop`, its stop modifiers, `CompactHistory` and `ConversationHistory`
> are `public`, so an out-of-package harness can build on the same loop. One such harness — `CodingAgent_lc`, a Swift clone of
> [little-coder](https://github.com/itayinbarr/little-coder)'s hook-based scaffold — lives in the eval
> runner (`Sources/EvalRunner`, target `LittleCoderHarness`), not in this package: it's an
> eval-comparison artifact built on these primitives, kept out of the open DSL package.

## Documentation

- [Getting started](docs/getting-started.md) — install, your first pipeline, compile + walk.
- [Primitives](docs/primitives.md) — `Model`, `While`, `Group`, `ForEach`,
  `Summarize`, `Run` (client tasks), `@State`, and native control flow, with examples.
- [Classification](docs/primitives.md#classification) — `Classify(text, using:)` for label scores and
  `Detect(text, using:)` for spans over the four generic classifiers, with `PromptRouter`, `PIIDetector`
  and `PolicyLinter` spelled for their use, and `GrammarChecker` for corrections (spans with a
  `replacement`, applied by `LabeledSpans.correcting(_:)`, or `Correct($draft)` for the corrected text in one step); `status: .unavailable` when no encoder serves a task.
- [Routing](docs/primitives.md#routing) — `PromptRouter` (a `ZeroShotSequenceClassifier` spelled for routing),
  `RelevanceRanker` (embedding-ordered tools) and `DAGPlanner`, and the `threshold` removal. `Router`
  is gone — use `PromptRouter`, which makes the same choice zero-shot over lanes you write yourself.
- [Executors](docs/executors.md) — the `Executor` seam in depth: `ExecutionValue` encoding,
  observation, errors and fallbacks.
- [Architecture](docs/architecture.md) — AST → compiler → walker, epochs and incremental
  re-execution, and the wire-format AST.
- [Examples](docs/examples.md) — a guided tour of the runnable reference pipelines: sequential flow,
  parallel fan-out, map-reduce (`ForEach`), model-output branching, retrieval (`From`), a
  self-healing retry loop, a tool-calling agent loop, a delegate-of-subagents fan-out
  (`DelegateResearchPipeline`, using the `Delegate` block), a **self-cloning** recursive agent
  (`SelfCloningResearchPipeline`, using `DelegateSelf`), and an **atomically-provisioned** delegate where the
  parent hands each subagent only its own context slice (`ProvisionedDelegateResearchPipeline`). (Source
  in [`Examples/`](Examples/).)
- **Delegate of subagents** — `Delegate` fans a task list out to isolated child runs, bounded by a
  spawn budget, each returning a distilled answer to the parent. `DelegateSelf` lets an agent delegate
  itself recursively. `DelegationTool` goes further: the model splits its own work and names the tools
  and context each subagent gets, narrowed at run time by
  [`Model.toolAllowlist(_:)`](docs/primitives.md#narrowing-the-tool-list-at-run-time). See
  `DelegateResearchPipeline`, `SelfCloningResearchPipeline` and `ProvisionedDelegateResearchPipeline`
  in [`Examples/`](Examples/).
- [Technical note](https://research.macpaw.com/publications/composable-ai-pipelines) — the design
  and rationale behind Composable AI Pipelines.

## License

Apache License 2.0 — © MacPaw Inc. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

## A note on this repository

This repository is a read-only **mirror**: changes are made upstream and exported here, so code
is not edited directly in this repo. Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening
issues or pull requests.
