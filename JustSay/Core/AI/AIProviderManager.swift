import Foundation

private final class AITransportDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

actor AIProviderManager {
    private let session: URLSession
    private let delegate: AITransportDelegate
    private let maximumResponseBytes = 8 * 1024 * 1024

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        Self.harden(configuration)
        let delegate = AITransportDelegate()
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// Internal injection point for offline URLProtocol tests. Security settings cannot be overridden.
    init(configuration: URLSessionConfiguration) {
        let configuration = configuration.copy() as! URLSessionConfiguration
        Self.harden(configuration)
        let delegate = AITransportDelegate()
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    private static func harden(_ configuration: URLSessionConfiguration) {
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        configuration.httpAdditionalHeaders = [:]
    }

    deinit { session.invalidateAndCancel() }

    func detect(_ config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> ProviderConfig {
        // Validate before entering fallback loop, so policy failures never become generic detection failures.
        _ = try AIEndpointPolicy.url(endpoint: config.endpoint, route: "v1/models", allowedEndpoint: allowedEndpoint)
        let candidates = config.kind.map { [$0] } ?? [.chatCompletions, .responses, .anthropic, .ollama]
        for kind in candidates {
            try Task.checkCancellation()
            var candidate = config
            candidate.kind = kind
            do {
                if candidate.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let available = try await modelList(candidate, key: key, allowedEndpoint: allowedEndpoint)
                    guard let first = available.first else { continue }
                    candidate.model = first
                }
                _ = try await completion("Reply OK", config: candidate, key: key, allowedEndpoint: allowedEndpoint, probing: true)
                return candidate
            } catch is CancellationError { throw CancellationError() }
            catch let error as AIProviderError {
                if [.invalidEndpoint, .endpointNotAllowed, .invalidKey, .redirectRejected].contains(error) { throw error }
                if config.kind != nil { throw error }
            }
        }
        throw AIProviderError.unsupportedProvider
    }

    func models(_ config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> [String] {
        if config.kind != nil { return try await modelList(config, key: key, allowedEndpoint: allowedEndpoint) }
        // Model listing does not need inference or a model selection.
        for kind in [ProviderKind.chatCompletions, .anthropic, .ollama] {
            var candidate = config
            candidate.kind = kind
            do { return try await modelList(candidate, key: key, allowedEndpoint: allowedEndpoint) }
            catch is CancellationError { throw CancellationError() }
            catch let error as AIProviderError {
                if [.invalidEndpoint, .endpointNotAllowed, .invalidKey, .redirectRejected].contains(error) { throw error }
            }
        }
        throw AIProviderError.unsupportedProvider
    }

    /// Explicit settings action only: checks fixed loopback services, never a LAN scan or a cloud API.
    func discover() async -> [ProviderConfig] {
        let candidates = [
            ProviderConfig(name: "Ollama (local)", endpoint: "http://127.0.0.1:11434", model: "", kind: .ollama),
            ProviderConfig(name: "LM Studio (local)", endpoint: "http://127.0.0.1:1234", model: "", kind: .chatCompletions)
        ]
        var discovered: [ProviderConfig] = []
        for var candidate in candidates {
            if Task.isCancelled { break }
            if let models = try? await modelList(candidate, key: "", allowedEndpoint: nil, timeout: 1.5) {
                candidate.model = models.first ?? ""
                discovered.append(candidate)
            }
        }
        return discovered
    }

    func complete(_ prompt: String, config: ProviderConfig, key: String, allowedEndpoint: String?) async throws -> String {
        let selected: ProviderConfig
        if config.kind == nil { selected = try await detect(config, key: key, allowedEndpoint: allowedEndpoint) }
        else { selected = config }
        return try await completion(prompt, config: selected, key: key, allowedEndpoint: allowedEndpoint, probing: false)
    }

    private func modelList(_ config: ProviderConfig, key: String, allowedEndpoint: String?, timeout: TimeInterval = 30) async throws -> [String] {
        let kind = config.kind ?? .chatCompletions
        let response = try await request(config, kind: kind, route: kind == .ollama ? "api/tags" : "v1/models", key: key, allowedEndpoint: allowedEndpoint, body: nil, timeout: timeout)
        let entries: [[String: Any]]
        let field: String
        if kind == .ollama { guard let value = response["models"] as? [[String: Any]] else { throw AIProviderError.invalidResponse }; entries = value; field = "name" }
        else { guard let value = response["data"] as? [[String: Any]] else { throw AIProviderError.invalidResponse }; entries = value; field = "id" }
        var seen = Set<String>()
        return entries.compactMap { $0[field] as? String }.filter { !$0.isEmpty && seen.insert($0).inserted }.sorted()
    }

    private func completion(_ prompt: String, config: ProviderConfig, key: String, allowedEndpoint: String?, probing: Bool) async throws -> String {
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIProviderError.modelRequired }
        guard let kind = config.kind else { throw AIProviderError.unsupportedProvider }
        var body: [String: Any] = ["model": config.model, "stream": false]
        let route: String
        switch kind {
        case .anthropic:
            route = "v1/messages"
            body["messages"] = [["role": "user", "content": prompt]]
            body["max_tokens"] = probing ? 16 : 8192
        case .chatCompletions:
            route = "v1/chat/completions"
            body["messages"] = [["role": "user", "content": prompt]]
            body["store"] = false
            if probing { body["max_completion_tokens"] = 16 }
        case .responses:
            route = "v1/responses"
            body["input"] = prompt
            body["store"] = false
            if probing { body["max_output_tokens"] = 16 }
        case .ollama:
            route = "api/chat"
            body["messages"] = [["role": "user", "content": prompt]]
            if probing { body["options"] = ["num_predict": 16] }
        }
        let response = try await request(config, kind: kind, route: route, key: key, allowedEndpoint: allowedEndpoint, body: body)
        let text: String
        if !probing {
            let choices = response["choices"] as? [[String: Any]]
            if response["stop_reason"] as? String == "max_tokens" ||
                choices?.first?["finish_reason"] as? String == "length" ||
                choices?.first?["finish_reason"] as? String == "content_filter" ||
                response["status"] as? String == "incomplete" ||
                response["status"] as? String == "failed" ||
                response["done_reason"] as? String == "length" {
                throw AIProviderError.incompleteResponse
            }
        }
        switch kind {
        case .anthropic:
            guard let blocks = response["content"] as? [[String: Any]] else { throw AIProviderError.invalidResponse }
            text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .chatCompletions:
            guard let choices = response["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any] else { throw AIProviderError.invalidResponse }
            text = message["content"] as? String ?? ""
        case .responses:
            guard let output = response["output"] as? [[String: Any]] else { throw AIProviderError.invalidResponse }
            text = output.filter { $0["type"] as? String == "message" }.flatMap { $0["content"] as? [[String: Any]] ?? [] }.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
        case .ollama:
            guard let message = response["message"] as? [String: Any], let content = message["content"] as? String else { throw AIProviderError.invalidResponse }
            text = content
        }
        // A tiny synthetic probe may spend its whole budget on reasoning. Its API-shaped
        // response still identifies the protocol; real completions must contain visible text.
        guard probing || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIProviderError.emptyResponse }
        return text
    }

    private func request(_ config: ProviderConfig, kind: ProviderKind, route: String, key: String, allowedEndpoint: String?, body: [String: Any]?, timeout: TimeInterval = 30) async throws -> [String: Any] {
        try Task.checkCancellation()
        let url = try AIEndpointPolicy.url(endpoint: config.endpoint, route: route, allowedEndpoint: allowedEndpoint)
        guard key.unicodeScalars.allSatisfy({ (0x21...0x7e).contains(Int($0.value)) }) else { throw AIProviderError.invalidKey }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if kind == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw AIProviderError.invalidResponse }
            guard !(300...399).contains(http.statusCode) else { bytes.task.cancel(); throw AIProviderError.redirectRejected }
            guard (200...299).contains(http.statusCode) else { bytes.task.cancel(); throw AIProviderError.httpStatus(http.statusCode) }
            guard response.expectedContentLength <= maximumResponseBytes else { bytes.task.cancel(); throw AIProviderError.responseTooLarge }
            var data = Data()
            for try await byte in bytes {
                if data.count >= maximumResponseBytes { bytes.task.cancel(); throw AIProviderError.responseTooLarge }
                data.append(byte)
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIProviderError.invalidResponse }
            return json
        } catch is CancellationError { throw CancellationError() }
        catch let error as AIProviderError { throw error }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AIProviderError.transport
        }
    }
}
