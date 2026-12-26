import AIUsageCore
import Foundation

/// Antigravity CLI(`agy`) 사용량.
///
/// `agy usage --json` 으로 현재 CLI 세션을 사용한다. 아래는 이 명령이 없는 구버전용이다.
/// - 토큰: agy 가 키체인(service `gemini`, account `antigravity`)에 go-keyring 형식으로 둔다
///   (`go-keyring-base64:` 접두사 + base64 JSON `{token:{access_token,refresh_token,expiry}, id_token}`).
///   `~/.gemini/oauth_creds.json` 은 agy 가 갱신하지 않는 옛 파일이라 읽지 않는다.
/// - 갱신: Google 갱신 토큰은 1회용이 아니라 메모리에서 갱신해도 agy 와 경쟁하지 않는다. 새 액세스 토큰은
///   앱 전용 키체인 항목에만 두고 agy 의 항목은 건드리지 않는다. 클라이언트 ID·비밀은 저장소에 넣지 않고
///   설치된 agy 바이너리에서 읽는다. agy 1.5 는 스스로 갱신한 뒤 `id_token` 을 빼고 `id_token_email` 만 남기므로
///   클라이언트 ID 를 id_token 의 `aud` 에만 기대면 안 된다 — 바이너리의 후보를 모두 짝지어 보고 통한 짝을 기억한다.
///   Homebrew 의 `agy` 는 실제 바이너리를 exec 하는 셸 래퍼라 래퍼를 따라가 실제 파일을 읽는다.
/// - 쿼터: `loadCodeAssist` 로 받은 `cloudaicompanionProject` 를 넣어 `retrieveUserQuotaSummary` 를 부른다.
///   프로젝트 없이 부르면 403(#3501 SUBSCRIPTION_REQUIRED). User-Agent 에 `antigravity` 가 있어야 한다.
public enum AntigravityFetcher {
    static let api = "https://daily-cloudcode-pa.googleapis.com/v1internal"
    static let tokenURL = "https://oauth2.googleapis.com/token"
    static let cacheService = "AI Usage-antigravity-token"

    struct Token: Sendable {
        var access: String
        var refresh: String?
        var expiresAt: Date
        var clientID: String?
        var email: String?
    }

    /// 우리가 갱신한 액세스 토큰과, 그때 통한 클라이언트 비밀 (바이너리에 둘이 들어 있어 맞는 것을 기억한다)
    struct Cached: Codable { var access: String; var expiresAt: Date; var clientSecret: String?; var clientID: String? }

    enum Failure: Error, CustomStringConvertible {
        case noRefreshToken, noClientSecret, http(Int, String?)
        var description: String {
            switch self {
            case .noRefreshToken: return String(localized: "갱신 토큰 없음")
            case .noClientSecret: return String(localized: "agy 실행 파일을 찾지 못해 토큰을 갱신할 수 없습니다")
            case let .http(status, error?): return String(localized: "서버 응답 \(status) (\(error))")
            case let .http(status, nil): return String(localized: "서버 응답 \(status)")
            }
        }
    }

    public static func version(agyPath: String?) async -> String {
        guard let agyPath else { return "1.3.4" }
        let r = await Shell.run(agyPath, ["--version"], timeout: 10)
        let v = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? "1.3.4" : v
    }

    public static func fetch(dir: String, version: String, agyPath: String? = nil) async -> FetchOutcome {
        if let executable = Shell.locate("agy", override: agyPath) {
            let result = await Shell.run(executable, ["usage", "--json"], timeout: 20)
            if result.timedOut {
                return .failed(String(localized: "agy 사용량 조회 시간이 초과되었습니다."), email: nil, raw: nil)
            }
            // 구버전은 명령을 인식하지 못하면 JSON 없이 종료한다.
            if result.status == 0 || !result.stdout.isEmpty {
                guard result.status == 0,
                      let parsed = try? UsageParser.parseAntigravity(result.stdout, plan: nil) else {
                    return .failed(String(localized: "사용량을 가져오지 못했습니다. 터미널에서 agy usage를 확인하세요."),
                                   email: nil, raw: result.stdout)
                }
                return .ok(parsed, email: nil, raw: result.stdout)
            }
        }
        guard var token = await readToken() else {
            return .expired(String(localized: "agy 로그인 정보가 없습니다 — 터미널에서 agy 를 실행해 로그인하세요"), email: nil, raw: nil)
        }
        if token.expiresAt.timeIntervalSinceNow < 60 {
            do { token = try await refresh(token, dir: dir) } catch {
                return .expired(String(localized: "토큰 갱신 실패 — \(String(describing: error))"), email: token.email, raw: nil)
            }
        }
        let headers = ["Authorization": "Bearer \(token.access)", "Accept": "application/json",
                       "User-Agent": "antigravity/\(version) darwin/arm64"]
        do {
            let meta = try JSONSerialization.data(withJSONObject: ["metadata": ["ideType": "ANTIGRAVITY", "platform": "DARWIN_ARM64", "pluginType": "GEMINI"]])
            let (load, s1) = try await HTTP.post("\(api):loadCodeAssist", body: meta, headers: headers)
            if s1 == 429 { return .rateLimited(email: token.email) }
            if s1 == 401 || s1 == 403 { return .expired(String(localized: "인증 실패(\(s1))"), email: token.email, raw: load) }
            let info = (try? JSONSerialization.jsonObject(with: load) as? [String: Any]) ?? [:]
            let project = info["cloudaicompanionProject"] as? String ?? ""
            let plan = (info["currentTier"] as? [String: Any])?["name"] as? String
            let (data, status) = try await HTTP.post("\(api):retrieveUserQuotaSummary", json: ["project": project], headers: headers)
            if status == 429 { return .rateLimited(email: token.email) }
            if status == 401 || status == 403 { return .expired(String(localized: "인증 실패(\(status))"), email: token.email, raw: data) }
            do {
                return .ok(try UsageParser.parseAntigravity(data, plan: plan), email: token.email, raw: data)
            } catch {
                return .failed("\(error)", email: token.email, raw: data)
            }
        } catch {
            return .failed(error.localizedDescription, email: token.email, raw: nil)
        }
    }

    static func readToken() async -> Token? {
        guard let blob = await AppKeychain.read(service: "gemini", account: "antigravity") else { return nil }
        var raw = String(decoding: blob, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "go-keyring-base64:"
        if raw.hasPrefix(prefix), let d = Data(base64Encoded: String(raw.dropFirst(prefix.count))) {
            raw = String(decoding: d, as: UTF8.self)
        }
        guard let o = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let t = o["token"] as? [String: Any], let access = t["access_token"] as? String else { return nil }
        let idToken = o["id_token"] as? String
        var token = Token(access: access, refresh: t["refresh_token"] as? String,
                          expiresAt: (t["expiry"] as? String).flatMap(UsageParser.parseISO) ?? .distantPast,
                          clientID: idToken.flatMap { UsageParser.jwtPayload($0)?["aud"] as? String },
                          email: idToken.flatMap(UsageParser.emailFromJWT) ?? o["id_token_email"] as? String)
        // 우리가 갱신해 둔 토큰이 더 새것이면 그걸 쓴다
        if let data = await AppKeychain.read(service: cacheService, account: "antigravity"),
           let cached = try? decoder.decode(Cached.self, from: data), cached.expiresAt > token.expiresAt {
            token.access = cached.access
            token.expiresAt = cached.expiresAt
        }
        return token
    }

    static func refresh(_ token: Token, dir: String) async throws -> Token {
        guard let refresh = token.refresh else { throw Failure.noRefreshToken }
        let known = await AppKeychain.read(service: cacheService, account: "antigravity").flatMap { try? decoder.decode(Cached.self, from: $0) }
        let creds = await clientCredentials()
        // 시도 순서: 지난번에 통한 짝 → id_token 의 aud → 바이너리의 나머지 ID
        var ids: [String] = []
        for id in [known?.clientID, token.clientID].compactMap({ $0 }) + creds.ids where !ids.contains(id) { ids.append(id) }
        var secrets = creds.secrets
        if let s = known?.clientSecret { secrets.removeAll { $0 == s }; secrets.insert(s, at: 0) }
        guard !ids.isEmpty, !secrets.isEmpty else { throw Failure.noClientSecret }
        var last = Failure.http(0, nil)
        for clientID in ids {
            for secret in secrets {
                var c = URLComponents()
                c.queryItems = [.init(name: "client_id", value: clientID), .init(name: "client_secret", value: secret),
                                .init(name: "refresh_token", value: refresh), .init(name: "grant_type", value: "refresh_token")]
                let (data, status) = try await HTTP.post(tokenURL, body: Data((c.percentEncodedQuery ?? "").utf8),
                                                         contentType: "application/x-www-form-urlencoded")
                let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                guard status == 200, let access = o?["access_token"] as? String,
                      let expires = (o?["expires_in"] as? NSNumber)?.doubleValue else {
                    last = .http(status, o?["error"] as? String)
                    if status == 401 { continue }   // invalid_client / unauthorized_client: 다른 짝으로
                    throw last                      // 400 invalid_grant 등은 갱신 토큰 자체의 문제
                }
                var fresh = token
                fresh.access = access
                fresh.expiresAt = Date().addingTimeInterval(expires)
                let cached = Cached(access: access, expiresAt: fresh.expiresAt, clientSecret: secret, clientID: clientID)
                if let d = try? encoder.encode(cached) {
                    _ = await AppKeychain.write(service: cacheService, account: "antigravity", data: d)
                }
                return fresh
            }
        }
        throw last
    }

    /// 설치 앱 OAuth 클라이언트 ID·비밀 후보 — agy 바이너리 안의 `…apps.googleusercontent.com` 과 `GOCSPX-…` 문자열.
    /// 저장소에 넣지 않는다.
    static func clientCredentials() async -> (ids: [String], secrets: [String]) {
        guard let agy = Shell.locate("agy", override: nil).map(binaryPath) else { return ([], []) }
        async let ids = grepUnique("[0-9]\\{6,\\}-[a-z0-9]\\{32\\}\\.apps\\.googleusercontent\\.com", in: agy)
        async let secrets = grepUnique("GOCSPX-[A-Za-z0-9_-]\\{28\\}", in: agy)
        return await (ids, secrets)
    }

    private static func grepUnique(_ pattern: String, in file: String) async -> [String] {
        let r = await Shell.run("/usr/bin/grep", ["-a", "-o", pattern, file], timeout: 60)
        var seen: [String] = []
        for line in String(decoding: r.stdout, as: UTF8.self).split(separator: "\n") where !seen.contains(String(line)) {
            seen.append(String(line))
        }
        return seen
    }

    /// 심볼릭 링크를 풀고, 셸 래퍼(Homebrew cask 의 `exec "…/antigravity" "$@"`)면 exec 대상을 따라간다.
    static func binaryPath(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let h = FileHandle(forReadingAtPath: resolved) else { return resolved }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 4096)) ?? Data()
        guard head.starts(with: Data("#!".utf8)) else { return resolved }
        for line in String(decoding: head, as: UTF8.self).split(separator: "\n") {
            // `VAR="…" exec "/path/bin" "$@"` 처럼 앞에 환경 변수가 붙을 수 있다
            guard let r = line.range(of: "exec ") else { continue }
            let parts = line[r.upperBound...].split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count >= 2, FileManager.default.isExecutableFile(atPath: String(parts[1])) {
                return binaryPath(String(parts[1]))
            }
        }
        return resolved
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
}
