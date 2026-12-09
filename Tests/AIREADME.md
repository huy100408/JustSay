# AI core integration

All declarations are module-internal and require only Foundation. Compile as Swift 5, deployment target macOS 13.

```swift
enum ProviderKind: String, Codable, CaseIterable, Sendable {
    case anthropic, chatCompletions, responses, ollama
}
struct ProviderConfig: Codable, Equatable, Sendable {
    var name: String
    var endpoint: String
    var model: String
    var kind: ProviderKind?
    init(name: String, endpoint: String, model: String, kind: ProviderKind? = nil)
}
actor AIProviderManager {
    init()
    func detect(_ config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> ProviderConfig
    func models(_ config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> [String]
    func discover() async -> [ProviderConfig]
    func complete(_ prompt: String, config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> String
}
enum PromptTemplates {
    static func cleanup(_ text: String, bundleID: String) -> String
    static func meeting(_ text: String, template: String = "") -> String
}
enum DictionarySnippetEngine {
    static func prompt(vocabulary: String) -> String
    static func apply(_ text: String, vocabulary: String, snippets: String) -> String
}
```

## Caller responsibilities

- Keychain ownership stays with the caller. Pass a key at runtime; this engine does not persist or log keys, prompts, transcripts, or server error bodies.
- Run detection, model listing, and discovery from explicit settings actions. Detection may send small synthetic `Reply OK` inference probes to the configured endpoint (and may incur provider charges), never transcripts. `complete` auto-detects only when `kind` is nil; persist the returned detected configuration to avoid repeated probes. A preselected model is recommended; otherwise detection chooses the first sorted model returned by the server.
- `allowedEndpoint == nil` disables company lock. A nonnil URL requires the exact scheme, host, effective port, and segment-boundary route prefix; loopback is always allowed. Use a gateway base URL as the lock value, not a full inference route.
- HTTP is allowed only for exact localhost, canonical 127/8 IPv4, or IPv6 ::1. Other endpoints must use HTTPS. URL credentials, query strings, fragments, dot segments, escaped/ambiguous paths, and non-ASCII path segments are rejected. Trailing slash, `/v1`, full inference URLs, and Ollama `/api` bases are normalized.
- Session uses no cookies, cache, or credential storage. Redirects and non-TLS credential challenges are rejected; system TLS trust remains enabled. Requests use a 30-second timeout / 90-second session resource timeout, with a bounded 8 MiB JSON response. Cancellation propagates. Server status errors never expose response bodies.
- Discovery checks only 127.0.0.1:11434 (Ollama) and :1234 (LM Studio); it sends no inference and uses no key. It does not change selection.
- Prompt templates return prompt strings, not model output. Caller performs meeting map/reduce and controls transcript size. Incomplete real inference results are rejected instead of silently returning truncated text. OpenAI requests explicitly set `store: false`; this is not a guarantee about provider-side retention policies.

## Dictionary/snippet semantics

One entry per line. Vocabulary accepts `Preferred` or `heard => Preferred`; snippets require `trigger => replacement`. The first `=>` is the separator; an empty replacement deletes the match. Empty triggers and malformed bare snippet lines are ignored. Matches are case-insensitive, bounded by Unicode letter/number/underscore boundaries, and selected longest-first. First duplicate wins within a category; snippets override vocabulary on identical triggers. All replacement happens against the original text in one pass, without regex replacement-string interpretation or recursive expansion. Bare vocabulary entries also canonicalize case.

## Offline verification

```sh
cd '/Users/br1annguyen/Documents/Workspace/JustSay!'
python3 Tests/AIRunTests.py
```

Runs four suites with `swiftc -swift-version 5 -warnings-as-errors -target arm64-apple-macosx13.0 -parse-as-library`: text rules/prompts, endpoint policy, URLProtocol fixtures for all four provider APIs, and a real ephemeral loopback HTTP server proving redirect refusal, no cookie replay, response-size rejection, and cancellation. Build products go under `~/.hermes/cache/scratch` and are automatically removed. No cloud calls, real keys, or real transcripts are used.

Focused compile/run example:

```sh
swiftc -swift-version 5 -parse-as-library JustSay/Core/AI/*.swift Tests/AIProviderTests.swift -o "$HOME/.hermes/cache/scratch/justsay-ai-provider-tests"
"$HOME/.hermes/cache/scratch/justsay-ai-provider-tests"
```
