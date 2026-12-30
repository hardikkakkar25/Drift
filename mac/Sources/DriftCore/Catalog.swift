import Foundation

/// Known distracting services, shared with the Android app through shared/catalog.json.
public struct Catalog {
    struct Entry: Codable { var name: String; var cat: String; var domains: [String]; var mac: [String] }
    public struct Match: Equatable { public var name: String; public var cat: String }

    private var byBundle: [String: Match] = [:]
    private var byDomain: [String: Match] = [:]

    public init(json: Data) throws {
        for e in try JSONDecoder().decode([Entry].self, from: json) {
            let m = Match(name: e.name, cat: e.cat)
            e.mac.forEach { byBundle[$0] = m }
            e.domains.forEach { byDomain[$0] = m }
        }
    }

    public func app(bundle: String) -> Match? { byBundle[bundle] }

    /// Matches the host or any parent domain, so m.youtube.com is YouTube but music.example is not.
    public func site(host: String) -> Match? {
        var parts = host.lowercased().split(separator: ".")
        while parts.count >= 2 {
            if let m = byDomain[parts.joined(separator: ".")] { return m }
            parts.removeFirst()
        }
        return nil
    }

    /// Only the host is ever kept. Paths, queries and page titles are dropped here.
    public static func host(of url: String) -> String? {
        guard let c = URLComponents(string: url), c.scheme == "http" || c.scheme == "https",
              var h = c.host?.lowercased(), !h.isEmpty else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }
}
