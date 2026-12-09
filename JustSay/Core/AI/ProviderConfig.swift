import Foundation

enum ProviderKind: String, Codable, CaseIterable, Sendable {
    case anthropic, chatCompletions, responses, ollama
}

struct ProviderConfig: Codable, Equatable, Sendable {
    var name: String
    var endpoint: String
    var model: String
    var kind: ProviderKind?

    init(name: String, endpoint: String, model: String, kind: ProviderKind? = nil) {
        self.name = name
        self.endpoint = endpoint
        self.model = model
        self.kind = kind
    }
}

enum AIProviderError: Error, LocalizedError, Equatable {
    case invalidEndpoint, endpointNotAllowed, redirectRejected, invalidKey, modelRequired
    case unsupportedProvider, invalidResponse, emptyResponse, responseTooLarge, incompleteResponse
    case httpStatus(Int)
    case transport

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Use an HTTPS endpoint or loopback HTTP URL without credentials, query, fragment, or ambiguous path segments."
        case .endpointNotAllowed: return "This endpoint is outside the configured company gateway."
        case .redirectRejected: return "Provider redirects are not allowed."
        case .invalidKey: return "The provider key contains invalid header characters."
        case .modelRequired: return "Select a model in provider settings."
        case .unsupportedProvider: return "Unable to detect a supported provider. Select its API kind explicitly."
        case .invalidResponse: return "The provider returned an unexpected response."
        case .emptyResponse: return "The provider returned no text."
        case .responseTooLarge: return "The provider response exceeds the size limit."
        case .incompleteResponse: return "The provider stopped before completing the output. Try a shorter input or another model."
        case .httpStatus(let code): return "The provider returned HTTP \(code)."
        case .transport: return "The provider could not be reached. Check the endpoint and connection."
        }
    }
}

/// Shared by every request, including detection and local discovery. Never follows redirects.
enum AIEndpointPolicy {
    private static func loopback(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" || host == "::1" || host == "[::1]" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy {
            !$0.isEmpty && ($0 == "0" || !$0.hasPrefix("0")) && $0.allSatisfy { $0.isASCII && $0.isNumber } && (Int($0).map { (0...255).contains($0) } ?? false)
        }
    }

    private static func components(_ endpoint: String) throws -> URLComponents {
        guard endpoint == endpoint.trimmingCharacters(in: .whitespacesAndNewlines),
              !endpoint.contains("\\"), !endpoint.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let c = URLComponents(string: endpoint), let scheme = c.scheme?.lowercased(),
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.url != nil,
              scheme == "https" || (scheme == "http" && loopback(host)),
              c.port == nil || (1...65535).contains(c.port!) else { throw AIProviderError.invalidEndpoint }
        let path = c.percentEncodedPath
        guard !path.contains("%"), !path.contains("//"), path.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~").contains($0) }),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw AIProviderError.invalidEndpoint }
        return c
    }

    static func url(endpoint: String, route: String, allowedEndpoint: String?) throws -> URL {
        var c = try components(endpoint)
        var base = c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for suffix in ["/chat/completions", "/responses", "/messages", "/models", "/api/tags", "/api/chat", "/api/generate"] {
            if base == String(suffix.dropFirst()) { base = ""; break }
            if base.hasSuffix(suffix) { base.removeLast(suffix.count); break }
        }
        var tail = route
        if base == "v1" || base.hasSuffix("/v1") {
            if tail.hasPrefix("v1/") { tail.removeFirst(3) }
            else if tail.hasPrefix("api/") { base = String(base.dropLast(2)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        }
        if (base == "api" || base.hasSuffix("/api")) && tail.hasPrefix("api/") { tail.removeFirst(4) }
        c.path = "/" + [base, tail].filter { !$0.isEmpty }.joined(separator: "/")
        if let allowedEndpoint, !loopback(c.host ?? "") {
            let allowed = try components(allowedEndpoint)
            func port(_ item: URLComponents) -> Int { item.port ?? (item.scheme?.lowercased() == "https" ? 443 : 80) }
            let prefix = allowed.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let path = c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard c.scheme?.lowercased() == allowed.scheme?.lowercased(), c.host?.lowercased() == allowed.host?.lowercased(), port(c) == port(allowed),
                  prefix.isEmpty || path == prefix || path.hasPrefix(prefix + "/") else { throw AIProviderError.endpointNotAllowed }
        }
        guard let url = c.url else { throw AIProviderError.invalidEndpoint }
        return url
    }
}
