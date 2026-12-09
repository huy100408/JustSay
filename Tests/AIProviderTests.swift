import Foundation

final class AIStubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (status, body) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json", "Set-Cookie": "secret-cookie=discard"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

func requestBody(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        result.append(contentsOf: buffer.prefix(count))
    }
    return result
}

@main struct AIProviderTests {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIStubProtocol.self]
        let manager = AIProviderManager(configuration: configuration)
        for kind in ProviderKind.allCases {
            var paths: [String] = []
            AIStubProtocol.handler = { request in
                paths.append(request.url!.path)
                precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
                precondition(request.value(forHTTPHeaderField: "Authorization") == (kind == .anthropic ? nil : "Bearer synthetic-key"))
                precondition(request.value(forHTTPHeaderField: "x-api-key") == (kind == .anthropic ? "synthetic-key" : nil))
                if request.httpMethod == "GET" {
                    return (200, kind == .ollama ? "{\"models\":[{\"name\":\"synthetic\"},{\"name\":\"synthetic\"}]}" : "{\"data\":[{\"id\":\"synthetic\"},{\"id\":\"synthetic\"}]}")
                }
                let body = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
                precondition(body["model"] as? String == "synthetic")
                precondition(body["stream"] as? Bool == false)
                switch kind {
                case .anthropic:
                    precondition(request.value(forHTTPHeaderField: "anthropic-version") != nil)
                    return (200, "{\"content\":[{\"type\":\"text\",\"text\":\"synthetic output\"}]}")
                case .chatCompletions:
                    precondition(body["store"] as? Bool == false)
                    return (200, "{\"choices\":[{\"message\":{\"content\":\"synthetic output\"}}]}")
                case .responses:
                    precondition(body["store"] as? Bool == false)
                    return (200, "{\"output\":[{\"type\":\"reasoning\",\"summary\":[]},{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"synthetic output\"}]}]}")
                case .ollama:
                    return (200, "{\"message\":{\"content\":\"synthetic output\"}}")
                }
            }
            let config = ProviderConfig(name: "Test", endpoint: "https://fixture.test/team", model: "synthetic", kind: kind)
            let models = try await manager.models(config, key: "synthetic-key", allowedEndpoint: "https://fixture.test/team")
            precondition(models == ["synthetic"])
            let output = try await manager.complete("synthetic prompt", config: config, key: "synthetic-key", allowedEndpoint: "https://fixture.test/team")
            precondition(output == "synthetic output")
            let route: String
            switch kind { case .anthropic: route = "v1/messages"; case .chatCompletions: route = "v1/chat/completions"; case .responses: route = "v1/responses"; case .ollama: route = "api/chat" }
            precondition(paths.last == "/team/" + route)
        }
        var probeBodies: [String] = []
        AIStubProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200, "{\"data\":[{\"id\":\"synthetic\"}]}") }
            probeBodies.append(String(data: requestBody(request), encoding: .utf8)!)
            return request.url!.path.hasSuffix("/responses") ? (200, "{\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"OK\"}]}]}") : (404, "private error must never surface")
        }
        let detected = try await manager.detect(ProviderConfig(name: "Auto", endpoint: "https://fixture.test/team", model: ""), key: "", allowedEndpoint: nil)
        precondition(detected.kind == .responses && detected.model == "synthetic")
        precondition(!probeBodies.isEmpty && probeBodies.allSatisfy { $0.contains("Reply OK") })
        AIStubProtocol.handler = { request in
            if request.httpMethod == "GET" { return (200, "{\"data\":[{\"id\":\"synthetic\"}]}") }
            if request.url!.path.hasSuffix("/responses") { return (200, "{\"status\":\"incomplete\",\"output\":[{\"type\":\"reasoning\",\"summary\":[]}]}") }
            return (404, "unsupported")
        }
        let reasoningDetected = try await manager.detect(ProviderConfig(name: "Reasoning", endpoint: "https://fixture.test", model: "synthetic"), key: "", allowedEndpoint: nil)
        precondition(reasoningDetected.kind == .responses, "minimal probe can exhaust reasoning budget without visible text")
        for status in [302, 401, 429, 500] {
            AIStubProtocol.handler = { _ in (status, "synthetic-key confidential-body") }
            do {
                _ = try await manager.models(ProviderConfig(name: "Error", endpoint: "https://fixture.test", model: "m", kind: .responses), key: "", allowedEndpoint: nil)
                fatalError("status accepted")
            } catch {
                precondition(!error.localizedDescription.contains("synthetic-key"))
                precondition(!error.localizedDescription.contains("confidential-body"))
            }
        }
        for kind in ProviderKind.allCases {
            let incomplete: String
            switch kind {
            case .anthropic: incomplete = "{\"stop_reason\":\"max_tokens\",\"content\":[{\"type\":\"text\",\"text\":\"partial\"}]}"
            case .chatCompletions: incomplete = "{\"choices\":[{\"finish_reason\":\"length\",\"message\":{\"content\":\"partial\"}}]}"
            case .responses: incomplete = "{\"status\":\"incomplete\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"partial\"}]}]}"
            case .ollama: incomplete = "{\"done_reason\":\"length\",\"message\":{\"content\":\"partial\"}}"
            }
            AIStubProtocol.handler = { _ in (200, incomplete) }
            do {
                _ = try await manager.complete("synthetic", config: ProviderConfig(name: "Truncated", endpoint: "https://fixture.test", model: "m", kind: kind), key: "", allowedEndpoint: nil)
                fatalError("silently returned incomplete output")
            } catch { }
        }
        AIStubProtocol.handler = { _ in (200, "not JSON") }
        do { _ = try await manager.models(ProviderConfig(name: "Bad", endpoint: "https://fixture.test", model: "m", kind: .responses), key: "", allowedEndpoint: nil); fatalError("invalid JSON accepted") } catch { }
        AIStubProtocol.handler = { _ in fatalError("forbidden request reached transport") }
        do { _ = try await manager.complete("synthetic", config: ProviderConfig(name: "Lock", endpoint: "https://other.test", model: "m", kind: .responses), key: "synthetic-key", allowedEndpoint: "https://company.test"); fatalError("lock bypassed") } catch { }
        do { _ = try await manager.models(ProviderConfig(name: "Key", endpoint: "https://fixture.test", model: "m", kind: .responses), key: "bad\r\nHeader", allowedEndpoint: nil); fatalError("header injection accepted") } catch { }
        AIStubProtocol.handler = { request in
            if request.url!.port == 11434 { return (200, "{\"models\":[{\"name\":\"local-model\"}]}") }
            return (200, "{\"data\":[{\"id\":\"local-model\"}]}")
        }
        let local = await manager.discover()
        precondition(local.count == 2 && local.allSatisfy { $0.endpoint.hasPrefix("http://127.0.0.1:") })
        print("AI provider protocol tests passed (four APIs, detection, discovery, policy, sanitized failures)")
    }
}
