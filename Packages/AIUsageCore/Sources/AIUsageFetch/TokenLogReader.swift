import AIUsageCore
import Foundation

/// Claude Code·Codex 가 이 Mac 에 남긴 세션 로그에서 요청별 토큰 수만 읽는다. 대화 내용은 읽어 들이지도 저장하지도 않는다.
/// 로그는 뒤에만 붙으므로 파일마다 읽은 위치를 기억해 다음부터는 늘어난 부분만 읽는다.
public actor TokenLogReader {
    public static let shared = TokenLogReader()

    private var offsets: [String: Int] = [:]
    /// 계정 디렉토리 → 요청 키 → 이벤트. 스트리밍·세션 이어하기로 같은 요청이 여러 번 적히므로 키로 한 번만 센다.
    private var events: [String: [String: TokenEvent]] = [:]

    public init() {}

    /// 로그가 없는 프로바이더(Antigravity)는 nil
    public func events(provider: ProviderKind, dir: String, since: Date) -> [TokenEvent]? {
        let folders: [String]
        switch provider {
        case .claude: folders = ["projects"]
        case .codex: folders = ["sessions", "archived_sessions"]
        case .antigravity: return nil
        }
        var known = events[dir] ?? [:]
        for folder in folders {
            let root = URL(fileURLWithPath: dir).appendingPathComponent(folder).resolvingSymlinksInPath()
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in files where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), let size = v.fileSize,
                      let modified = v.contentModificationDate, modified >= since else { continue }
                let key = "\(dir)|\(url.path)"
                var offset = offsets[key] ?? 0
                if size < offset { offset = 0 }   // 파일이 새로 쓰였다
                guard size > offset, let data = try? Data(contentsOf: url, options: .alwaysMapped) else { continue }
                offsets[key] = Self.scan(data, from: offset, provider: provider, file: url.lastPathComponent, into: &known)
            }
        }
        events[dir] = known
        return known.values.filter { $0.date >= since }
    }

    /// 완성된 줄(줄바꿈까지)만 읽고 다음에 시작할 위치를 돌려준다
    static func scan(_ data: Data, from offset: Int, provider: ProviderKind, file: String, into out: inout [String: TokenEvent]) -> Int {
        let marker = Array((provider == .claude ? "\"usage\"" : "\"token_count\"").utf8)
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            guard let base = raw.baseAddress else { return offset }
            var pos = offset
            while pos < raw.count, let nl = memchr(base + pos, 10, raw.count - pos) {
                let end = base.distance(to: UnsafeRawPointer(nl))
                if memmem(base + pos, end - pos, marker, marker.count) != nil {
                    autoreleasepool {
                        let line = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + pos), count: end - pos, deallocator: .none)
                        if let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                           let (key, e) = provider == .claude ? claude(o) : codex(o, file: file), out[key] == nil {
                            out[key] = e
                        }
                    }
                }
                pos = end + 1
            }
            return pos
        }
    }

    private static func date(_ o: [String: Any]) -> Date? {
        (o["timestamp"] as? String).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    }

    private static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }

    private static func claude(_ o: [String: Any]) -> (String, TokenEvent)? {
        guard o["type"] as? String == "assistant", let m = o["message"] as? [String: Any], let id = m["id"] as? String,
              let u = m["usage"] as? [String: Any], let date = date(o) else { return nil }
        let tokens = int(u["input_tokens"]) + int(u["cache_creation_input_tokens"]) + int(u["output_tokens"])
        return (id, TokenEvent(date: date, model: m["model"] as? String ?? "", tokens: tokens, cacheRead: int(u["cache_read_input_tokens"])))
    }

    private static func codex(_ o: [String: Any], file: String) -> (String, TokenEvent)? {
        guard let p = o["payload"] as? [String: Any], p["type"] as? String == "token_count", let info = p["info"] as? [String: Any],
              let last = info["last_token_usage"] as? [String: Any], let date = date(o) else { return nil }
        // 같은 누적값이 되풀이 기록되므로 누적값을 키로 쓴다
        let total = int((info["total_token_usage"] as? [String: Any])?["total_tokens"])
        let cached = int(last["cached_input_tokens"])
        let tokens = max(0, int(last["input_tokens"]) - cached) + int(last["output_tokens"])
        return ("\(file)|\(total)", TokenEvent(date: date, model: "", tokens: tokens, cacheRead: cached))
    }
}
