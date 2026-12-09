import Foundation

@main struct AIPolicyTests {
    static func main() throws {
        func check(_ value: Bool, _ message: String) { precondition(value, message) }
        func rejects(_ endpoint: String, _ lock: String? = nil) {
            do { _ = try AIEndpointPolicy.url(endpoint: endpoint, route: "v1/models", allowedEndpoint: lock); fatalError("accepted unsafe endpoint") }
            catch { }
        }
        let config = ProviderConfig(name: "Test", endpoint: "https://gateway.test/team/v1", model: "synthetic")
        check(try JSONDecoder().decode(ProviderConfig.self, from: JSONEncoder().encode(config)) == config, "config round trip")
        check(config.kind == nil, "kind defaults nil")
        let url = try AIEndpointPolicy.url(endpoint: config.endpoint, route: "v1/models", allowedEndpoint: "https://gateway.test/team")
        check(url.absoluteString == "https://gateway.test/team/v1/models", "no duplicated v1")
        check(try AIEndpointPolicy.url(endpoint: "https://gateway.test/team/v1/chat/completions", route: "v1/models", allowedEndpoint: "https://gateway.test/team").path == "/team/v1/models", "full endpoint accepted")
        _ = try AIEndpointPolicy.url(endpoint: "http://127.0.0.1:11434", route: "api/tags", allowedEndpoint: "https://company.test/gateway")
        _ = try AIEndpointPolicy.url(endpoint: "http://[::1]:11434", route: "api/tags", allowedEndpoint: nil)
        check(try AIEndpointPolicy.url(endpoint: "http://127.0.0.1:11434/api/tags", route: "api/tags", allowedEndpoint: nil).path == "/api/tags", "full root Ollama URL normalized")
        check(try AIEndpointPolicy.url(endpoint: "http://127.0.0.1:11434/api", route: "api/tags", allowedEndpoint: nil).path == "/api/tags", "Ollama api base normalized")
        for unsafe in ["http://example.com", "https://user:" + "fixture-value" + "@example.com", "https://example.com?a=1", "https://example.com#x", "https://example.com/a/../b", "https://example.com/a%2fb", "file:///tmp/test", "http://127.0.0.1.evil.test", "http://127.1"] { rejects(unsafe) }
        rejects("https://gateway.test/team-other", "https://gateway.test/team")
        rejects("https://gateway.test:444/team", "https://gateway.test/team")
        rejects("https://other.test/team", "https://gateway.test/team")
        rejects("https://gateway.test/team", "")
        check(try AIEndpointPolicy.url(endpoint: "https://gateway.test:443/team", route: "v1/models", allowedEndpoint: "https://gateway.test/team").host == "gateway.test", "default port equivalent")
        print("AI endpoint policy tests passed")
    }
}
