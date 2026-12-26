import CryptoKit
import Foundation

public struct DiscoveredAccount: Sendable, Hashable {
    public var provider: ProviderKind
    public var path: String
}

public enum AccountDiscovery {
    /// 기본 `~/.claude`(링크가 아닌 실제 디렉토리이고 `~/.claude.json` 이 있을 때),
    /// `~/.claude-*` 중 `.claude.json` 이 있는 것, 기본 `~/.codex`(링크가 아니고 `auth.json` 이 있을 때),
    /// `~/.codex-*` 중 `auth.json` 이 있는 것,
    /// Antigravity CLI(`agy`)는 `~/.gemini/antigravity-cli` 가 있으면 `~/.gemini` 하나.
    /// 순서: one, two, three… 숫자 단어 먼저, 나머지는 이름순.
    public static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [DiscoveredAccount] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        var result: [DiscoveredAccount] = []
        for p in ProviderKind.allCases {
            if p == .antigravity {
                if let account = antigravity(in: home.appendingPathComponent(".gemini")) { result.append(account) }
                continue
            }
            // 기본 디렉토리. 설정 마법사가 계정 디렉토리로 링크해 둔 경우는 중복이라 건너뛴다.
            let defaultDir = home.appendingPathComponent(p == .claude ? ".claude" : ".codex")
            let isRealDir = (try? defaultDir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
                .map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false
            let defaultMarker = p == .claude ? claudeConfigFile(dir: defaultDir.path) : defaultDir.appendingPathComponent("auth.json").path
            if isRealDir, FileManager.default.fileExists(atPath: defaultMarker) {
                result.append(DiscoveredAccount(provider: p, path: defaultDir.path))
            }
            let prefix = p == .claude ? ".claude-" : ".codex-"
            let marker = p == .claude ? ".claude.json" : "auth.json"
            let dirs = names.filter { $0.hasPrefix(prefix) }
                .filter { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).appendingPathComponent(marker).path) }
                .sorted { sortKey(String($0.dropFirst(prefix.count))) < sortKey(String($1.dropFirst(prefix.count))) }
            result += dirs.map { DiscoveredAccount(provider: p, path: home.appendingPathComponent($0).path) }
        }
        return result
    }

    /// agy는 한 계정을 사용한다. 하위 폴더를 직접 골라도 자동 탐지와 같은 경로로 저장한다.
    private static func antigravity(in directory: URL) -> DiscoveredAccount? {
        let root = directory.lastPathComponent == "antigravity-cli" ? directory.deletingLastPathComponent() : directory
        var isDirectory: ObjCBool = false
        guard root.lastPathComponent == ".gemini",
              FileManager.default.fileExists(atPath: root.appendingPathComponent("antigravity-cli").path,
                                             isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return DiscoveredAccount(provider: .antigravity, path: root.path)
    }

    public static func manualAccount(at directory: URL) -> DiscoveredAccount? {
        if let account = antigravity(in: directory) { return account }
        if FileManager.default.fileExists(atPath: claudeConfigFile(dir: directory.path)) {
            return DiscoveredAccount(provider: .claude, path: directory.path)
        }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent("auth.json").path) {
            return DiscoveredAccount(provider: .codex, path: directory.path)
        }
        return nil
    }

    static let numberWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    static func sortKey(_ suffix: String) -> String {
        if let i = numberWords.firstIndex(of: suffix) { return "0\(i)" }
        return "1" + suffix
    }

    /// `CLAUDE_CONFIG_DIR` 없이 쓰는 기본 디렉토리(`~/.claude`)인지
    public static func isDefaultClaudeDir(_ path: String) -> Bool {
        (path as NSString).lastPathComponent == ".claude"
    }

    /// `CODEX_HOME` 없이 쓰는 기본 디렉토리(`~/.codex`)인지
    public static func isDefaultCodexDir(_ path: String) -> Bool {
        (path as NSString).lastPathComponent == ".codex"
    }

    /// 기본 `~/.claude` 는 로그인 정보를 디렉토리 안이 아니라 `~/.claude.json` 에 둔다.
    public static func claudeConfigFile(dir: String) -> String {
        let inside = "\(dir)/.claude.json"
        if isDefaultClaudeDir(dir), !FileManager.default.fileExists(atPath: inside) {
            return ((dir as NSString).deletingLastPathComponent as NSString).appendingPathComponent(".claude.json")
        }
        return inside
    }

    /// `~/.claude` → `cld`, `~/.claude-two` → `cld2`, `~/.codex` → `cdx`, `~/.codex-lms` → `cdx-lms`, Antigravity 는 `agy`
    public static func defaultLabel(provider: ProviderKind, path: String) -> String {
        if provider == .antigravity || (provider == .claude && isDefaultClaudeDir(path))
            || (provider == .codex && isDefaultCodexDir(path)) { return provider.labelPrefix }
        let base = (path as NSString).lastPathComponent
        let suffix = base.split(separator: "-", maxSplits: 1).dropFirst().first.map(String.init) ?? base
        if let i = numberWords.firstIndex(of: suffix) { return "\(provider.labelPrefix)\(i + 1)" }
        return "\(provider.labelPrefix)-\(suffix)"
    }

    /// Claude Code 가 쓰는 키체인 서비스명: `Claude Code-credentials-<sha256(절대경로) 앞 8 hex>`.
    /// 기본 `~/.claude`(`CLAUDE_CONFIG_DIR` 없음)는 접미사 없이 `Claude Code-credentials`.
    public static func claudeKeychainService(configDir: String) -> String {
        if isDefaultClaudeDir(configDir) { return "Claude Code-credentials" }
        let hash = SHA256.hash(data: Data(configDir.utf8)).map { String(format: "%02x", $0) }.joined()
        return "Claude Code-credentials-\(hash.prefix(8))"
    }
}
