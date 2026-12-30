import AppKit
import WebKit

enum Service: Int, CaseIterable {
    case chatGPT, grok, gemini, claude, codex, gena

    var name: String { ["ChatGPT","Grok","Gemini","Claude","Codex","GenA"][rawValue] }
    var symbol: String { ["bubble.left.fill","circle.lefthalf.filled","sparkle","sun.max.fill","chevron.left.forwardslash.chevron.right","hexagon.fill"][rawValue] }
    var color: NSColor { [NSColor.systemTeal,.labelColor,.systemIndigo,.systemOrange,.systemBlue,.systemPurple][rawValue] }
    var domain: String { ["chatgpt.com","grok.com","gemini.google.com","claude.ai","chatgpt.com","gena.kr"][rawValue] }
    var home: URL { URL(string: "https://" + domain + ["/","/","/app","/new","/codex","/chat/"][rawValue])! }
    var targetName:String {self == .codex ? "codex":domain}
    var shortName:String {self == .chatGPT ? "GPT":name}
    var badgeColor:NSColor {self == .grok ? .labelColor : self == .chatGPT ? NSColor.systemTeal : color}
    var storeID: UUID {
        UUID(uuidString: "F39AB42E-4BFA-4F8C-9B72-41BB51A3211\(rawValue)")!
    }
    func isFileURL(_ u:URL) -> Bool {
        if u.scheme=="blob" {return u.absoluteString.hasPrefix("blob:https://"+domain+"/")}
        guard u.scheme=="https", let host=u.host?.lowercased(),u.user==nil,u.password==nil,
            u.port==nil || u.port==443 else{return false}
        if host==domain {return true}
        switch self {
        case .gena:return false
        case .claude:return host=="claudeusercontent.com" || host.hasSuffix(".claudeusercontent.com")
        case .chatGPT,.codex:return host=="files.oaiusercontent.com" || host.hasSuffix(".oaiusercontent.com")
        case .grok:return host=="assets.grok.com" || host=="assets.x.ai"
        case .gemini:return host.hasSuffix(".googleusercontent.com") || host=="drive.usercontent.google.com"
        }
    }
    /// A new conversation never carries prompt text, tokens or thread IDs in its URL.
    func startURL(from url: URL?) -> URL {
        guard self == .gemini, let url, url.host == domain else {return home}
        let p = url.pathComponents
        guard p.count >= 4, p[1] == "u", let account=Int(p[2]), account >= 0, p[3]=="app" else {return home}
        return URL(string:"https://gemini.google.com/u/\(account)/app")!
    }
    func isHome(_ url: URL?) -> Bool {
        guard let u=url, u.host==domain, u.query==nil, u.fragment==nil else {return false}
        return u.path == startURL(from:u).path || u.path.isEmpty && self != .gemini
    }
    enum Destination {case service, authentication, outside, blocked}
    func destination(_ url:URL) -> Destination {
        guard url.scheme=="https", url.user==nil, url.password==nil,
              url.port==nil || url.port==443, let host=url.host?.lowercased() else { return .blocked }
        #if CHECK
        // Reserved, in-memory fixture origins. No network load.
        if ["identity.mandoo.invalid","other.mandoo.invalid"].contains(host) {return .authentication}
        #endif
        if host == domain || host == "www."+domain {
            let path = (url.path.removingPercentEncoding ?? url.path).lowercased()
            let first = path.split(separator:"/").first.map(String.init) ?? ""
            if ["login","logout","signin","signup","auth","oauth","auth0","verify","account","accounts","cdn-cgi"].contains(first) || path.hasPrefix("/api/auth") {return .authentication}
            if self == .codex && ["c","work","dots"].contains(first) {return .blocked}
            if self == .chatGPT {
                if ["work","codex","tasks","agent","workspace-agents"].contains(first) {return .blocked}
                let params=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
                if params.contains(where:{["mode","surface","intent","tool"].contains($0.name.lowercased()) &&
                    ["codex","work","agent"].contains($0.value?.lowercased() ?? "")}) {return .blocked}
            }
            return .service
        }
        let common: Set<String>=["accounts.google.com","accounts.youtube.com","accounts.google.co.kr","appleid.apple.com","account.apple.com","login.microsoftonline.com","login.live.com","login.microsoft.com","challenges.cloudflare.com"]
        if common.contains(host) {return .authentication}
        switch self {
        case .gena:
            if ["auth.gena.kr","accounts.gena.kr","login.gena.kr","auth.genon.ai","accounts.genon.ai"].contains(host) {return .authentication}
        case .claude:
            if ["accounts.anthropic.com","auth.anthropic.com","auth.claude.com","login.claude.ai","console.anthropic.com","claude.com"].contains(host) {return .authentication}
        case .codex,.chatGPT:
            if ["auth.openai.com","auth0.openai.com","login.openai.com","accounts.openai.com","auth.chatgpt.com","auth0.chatgpt.com","platform.openai.com"].contains(host) {return .authentication}
        case .grok:
            if ["accounts.x.ai","accounts.spacexsi.com","accounts.grok.com","auth.grok.com","auth.grokusercontent.com","auth.grokipedia.com","auth.x.ai","login.x.com","api.x.com","id.x.ai","x.com","twitter.com","api.twitter.com","accounts.x.com"].contains(host) {return .authentication}
        case .gemini:
            if ["myaccount.google.com","consent.google.com","ogs.google.com","accounts.googleusercontent.com","accounts.google","gds.google.com"].contains(host) {return .authentication}
        }
        return .outside
    }
}

enum Presentation: Int { case single=1, comparison }
enum Resources {
    static let mode = resource("ChatMode")
    static let composer = resource("Composer")
    static func resource(_ file:String) -> String {
        guard let url=Bundle.main.url(forResource:file,withExtension:"js"),
              let text=try? String(contentsOf:url,encoding:.utf8) else {
            fatalError("Missing bundled resource: "+file)
        }
        return text
    }
}


/// The shared profile reuses the exact store already owned by the ChatGPT tab in 1.3.
/// WebKit enforces per-origin access. No cookie enumeration or copying.
enum LoginMode:String,CaseIterable {
    case shared, separateGenA, isolated
    static let setting="loginProfile"
    var label:String {
        switch self {
        case .shared:return "모든 탭 공유 (ChatGPT)"
        case .separateGenA:return "GenA만 분리"
        case .isolated:return "서비스별 분리"
        }
    }
    func owner(_ service:Service)->Service {
        if self == .isolated || (self == .separateGenA && service == .gena) {return service}
        return .chatGPT
    }
}

final class LoginProfiles {
    var mode:LoginMode
    private let ephemeral:Bool
    private var stores:[Service:WKWebsiteDataStore]=[:]
    init(mode:LoginMode,ephemeral:Bool){
        self.mode=mode
        self.ephemeral=ephemeral
    }
    func store(for service:Service)->WKWebsiteDataStore{
        let owner=mode.owner(service)
        if let existing=stores[owner] {return existing}
        let data:WKWebsiteDataStore = MainActor.assumeIsolated { ephemeral ? .nonPersistent():WKWebsiteDataStore(forIdentifier:owner.storeID) }
        stores[owner]=data
        return data
    }
}
