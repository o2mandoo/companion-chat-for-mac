import Foundation

struct Website: Codable, Hashable {
    let id: Int
    let name: String
    let url: URL
    let storeID: UUID

    static let suggestions = [
        Website(id: 6, name: "Perplexity", url: URL(string: "https://www.perplexity.ai/")!,
                storeID: UUID(uuidString: "A7067CBB-6C6A-4A92-80BE-A46AE6107139")!),
        Website(id: 7, name: "Kimi", url: URL(string: "https://www.kimi.com/")!,
                storeID: UUID(uuidString: "D645E57F-511F-467D-B787-AAD1057AB15E")!)
    ]
    private static let key = "userWebsites.v1"
    private enum Problem: LocalizedError {
        case address, privateHost, sensitive, title, identifier
        var errorDescription: String? {
            switch self {
            case .address: return "올바른 HTTPS 주소를 입력하세요. 기본 포트만 사용할 수 있습니다."
            case .privateHost: return "로컬 주소나 내부망 주소는 등록할 수 없습니다."
            case .sensitive: return "로그인 정보, 세션과 검색 조건이 없는 사이트 시작 주소를 입력하세요."
            case .title: return "이름은 제어 문자 없이 18자 이내로 입력하세요."
            case .identifier: return "사이트 식별자가 올바르지 않습니다."
            }
        }
    }

    private static func clean(_ text: String) -> Bool {
        !text.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ||
            $0.properties.generalCategory == .format || $0.value == 0xB7
        }
    }

    // Validate the literal host offline. Do not resolve DNS or contact the site.
    private static func publicHost(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            var addr = in6_addr()
            guard inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &addr) == 1 else { return false }
            let b = withUnsafeBytes(of: addr) { Array($0) }
            // Global unicast only. Exclude 6to4, documentation and special-use space.
            return b[0] & 0xe0 == 0x20 && !b.starts(with: [0x20,0x02]) &&
                !b.starts(with: [0x20,0x01,0x0d,0xb8]) && !(b[0] == 0x20 && b[1] == 1 && b[2] < 2)
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.count <= 253, labels.count >= 2, let last = labels.last else { return false }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) {
            var addr = in_addr()
            guard inet_pton(AF_INET, host, &addr) == 1 else { return false }
            let a = withUnsafeBytes(of: addr) { Array($0) }
            switch (a[0], a[1], a[2]) {
            case (0,_,_), (10,_,_), (100,64...127,_), (127,_,_), (169,254,_),
                 (172,16...31,_), (192,0,0), (192,0,2), (192,88,99), (192,168,_),
                 (198,18...19,_), (198,51,100), (203,0,113), (224...255,_,_): return false
            default: return true
            }
        }
        guard !["localhost","local","internal","lan","home","localdomain","arpa","invalid","onion"].contains(last),
              !host.hasPrefix("localhost."), last.first?.isLetter == true else { return false }
        return labels.allSatisfy { part in
            (1...63).contains(part.count) && part.first != "-" && part.last != "-" &&
            part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func make(address: String, name: String, id: Int, storeID: UUID = UUID()) throws -> Website {
        guard id >= 6, id < Int.max, !storeID.uuidString.hasPrefix("F39AB42E-4BFA-4F8C-9B72-41BB51A3211"),
              storeID != UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)) else { throw Problem.identifier }
        guard clean(address) else { throw Problem.address }
        let input = address.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty, input.utf8.count <= 2048, !input.contains(where: { $0.isWhitespace }),
              !input.contains("\\") else { throw Problem.address }
        let value = input.lowercased().hasPrefix("https://") ? String(input.dropFirst(8)) : input
        let authority = value.prefix { !"/?#".contains($0) }
        guard !authority.isEmpty, !authority.contains("%"), !authority.contains("@") else { throw Problem.sensitive }
        let raw = "https://" + value
        guard let parsed = URL(string: raw), var parts = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.port == nil || parts.port == 443,
              !authority.hasSuffix(":"), let host = parts.encodedHost?.lowercased() else { throw Problem.address }
        guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { throw Problem.sensitive }
        guard publicHost(host) else { throw Problem.privateHost }
        let path = parts.path
        guard clean(path), path.rangeOfCharacter(from: CharacterSet(charactersIn: "%?#@;=\\")) == nil,
              path.range(of: #"(?i)(?:^|/)(?:auth|oauth2?|callback|signin|login|sso|session|token|ticket|invite|reset-password|magic-link)(?:[._/-]|$)|(?:token|sessionid|apikey|api_key|password)|[a-zA-Z0-9_-]{28,}"#, options: .regularExpression) == nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw Problem.sensitive }
        parts.encodedHost = host
        parts.port = nil
        if path.isEmpty { parts.path = "/" }
        guard let url = parts.url else { throw Problem.address }
        let title = name.trimmingCharacters(in: .whitespaces)
        guard clean(name), title.count <= 18 else { throw Problem.title }
        let fallback = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return Website(id: id, name: title.isEmpty ? String(fallback.prefix(18)) : title, url: url, storeID: storeID)
    }

    private static func valid(_ sites: [Website]) -> [Website] {
        var ids = Set<Int>(), stores = Set(suggestions.map(\.storeID)), urls = Set(suggestions.map(\.url))
        var result = [Website]()
        for s in sites {
            guard s.id >= 100, s.id < Int.max - 1, !ids.contains(s.id), !stores.contains(s.storeID),
                  let site = try? make(address: s.url.absoluteString, name: s.name, id: s.id, storeID: s.storeID),
                  !urls.contains(site.url) else { continue }
            ids.insert(site.id); stores.insert(site.storeID); urls.insert(site.url)
            result.append(site)
        }
        return result
    }
    static func load(_ defaults: UserDefaults) -> [Website] {
        guard let data = defaults.data(forKey: key),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        let decoder = JSONDecoder()
        return valid(rows.compactMap { row in
            guard row is [String: Any], let bytes = try? JSONSerialization.data(withJSONObject: row) else { return nil }
            return try? decoder.decode(Website.self, from: bytes)
        })
    }
    static func save(_ sites: [Website], to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(valid(sites)) { defaults.set(data, forKey: key) }
    }

    #if CHECK
    static func runTests(_ check: (Bool, String) -> Void) {
        func site(_ text: String, _ name: String = "", _ id: Int = 100) -> Website? {
            try? make(address: text, name: name, id: id)
        }
        guard let a = site("EXAMPLE.org:443/a", "사이트") else { check(false, "site normalization"); return }
        check(a.url.absoluteString == "https://example.org/a" && a.name == "사이트", "HTTPS and label")
        check(site("example.org")?.name == "example.org", "Hostname fallback")
        check(site("https://한국.한국/질문") != nil, "International address")
        check(site("example.org", String(repeating: "가", count: 19)) == nil, "Limit site label")
        check(site("example.org","a\u{202E}b") == nil, "Reject bidirectional label")
        check(["file:///x", "http://example.org", "data:text,x", "javascript:alert(1)", "example.org:8443"].allSatisfy { site($0) == nil }, "Reject schemes and nonstandard ports")
        check(["localhost","[::1]","127.1","10.1.2.3","0x7f000001","169.254.169.254","[::ffff:127.0.0.1]","test.local"].allSatisfy { site($0) == nil }, "Reject local addresses")
        check(["user@example.org","example.org#x","example.org?a=b","example.org/session/x","example.org/%0a"].allSatisfy { site($0) == nil }, "Reject private routes")
        let duplicate = Website(id: 101, name: "두 번째", url: suggestions[0].url, storeID: a.storeID)
        check(valid(suggestions + [a, a, duplicate]) == [a], "Only unique custom sites")
        check(Set(suggestions.map(\.storeID)).count == 2, "Suggestion identities")
    }
    #endif
}
