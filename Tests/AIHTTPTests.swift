import Foundation

@main struct AIHTTPTests {
    static func main() async throws {
        let base = "http://127.0.0.1:" + CommandLine.arguments[1]
        let manager = AIProviderManager()
        let regular = ProviderConfig(name: "Fixture", endpoint: base, model: "synthetic", kind: .chatCompletions)
        let models = try await manager.models(regular, key: "synthetic-key", allowedEndpoint: nil)
        precondition(models == ["synthetic"])
        let again = try await manager.models(regular, key: "synthetic-key", allowedEndpoint: nil)
        precondition(again == models)
        var redirect = regular
        redirect.endpoint = base + "/redirect"
        do { _ = try await manager.models(redirect, key: "synthetic-key", allowedEndpoint: nil); fatalError("redirect followed") }
        catch AIProviderError.redirectRejected { }
        var large = regular
        large.endpoint = base + "/large"
        do { _ = try await manager.models(large, key: "", allowedEndpoint: nil); fatalError("oversized response accepted") }
        catch AIProviderError.responseTooLarge { }
        var slow = regular
        slow.endpoint = base + "/slow"
        let task = Task { try await manager.models(slow, key: "", allowedEndpoint: nil) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        do { _ = try await task.value; fatalError("cancelled request returned") }
        catch is CancellationError { }
        print("AI real HTTP tests passed (redirect refusal, no cookies, response limit, cancellation)")
    }
}
