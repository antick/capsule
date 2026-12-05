import CapsuleActivity
import CapsuleCore
import CapsuleUsage
import Foundation

public var userHome: String { FileManager.default.homeDirectoryForCurrentUser.path }

/// The usage readers' view of this Mac.
public struct MacUsageHost: UsageHost {
  private let session: URLSession
  /// For a local app's own server on loopback, whose certificate is its own.
  private let loopback: URLSession
  private let keys: KeyFile?
  /// Whether readers may run another program, such as the Grok CLI to renew
  /// its sign-in. The command-line tool turns this off: it starts afresh on
  /// every call, so it could not keep the app's once-per-token limit.
  private let runsCommands: Bool
  /// Where readers keep their small notes across launches.
  private let marks: JSONStore?

  public init(keys: KeyFile? = nil, marks: JSONStore? = nil, runsCommands: Bool = true) {
    self.keys = keys
    self.marks = marks
    self.runsCommands = runsCommands
    let configuration = URLSessionConfiguration.ephemeral
    // Each request carries exactly the headers its provider sets: no cookies
    // a response left behind, and no cached answers.
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = PollerTuning.requestTimeoutSeconds
    configuration.timeoutIntervalForResource = PollerTuning.responseTimeoutSeconds
    session = URLSession(configuration: configuration)
    loopback = URLSession(configuration: configuration, delegate: LoopbackTrust(), delegateQueue: nil)
  }

  public var homeDir: String { userHome }

  public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    guard let url = URL(string: request.url) else { throw URLError(.badURL) }
    var outgoing = URLRequest(url: url)
    outgoing.httpMethod = request.method
    for (name, value) in request.headers { outgoing.setValue(value, forHTTPHeaderField: name) }
    outgoing.httpBody = request.body.map { Data($0.utf8) }
    let local = request.loopbackSelfSigned && LoopbackTrust.hosts.contains(url.host ?? "")
    let (data, response) = try await (local ? loopback : session).data(for: outgoing)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    let headers = Dictionary(
      http.allHeaderFields.compactMap { key, value in
        (key as? String).map { ($0, "\(value)") }
      },
      uniquingKeysWith: { first, _ in first }
    )
    return HTTPResponse(status: http.statusCode, headers: headers, body: data)
  }

  public func readFile(_ path: String) async -> String? { readTextFile(path) }
  public func readSecret(_ service: String) async -> String? { await keychainPassword(service: service) }
  public func query(_ database: String, _ sql: String) async -> [[String]] { sqliteRows(database, sql) }
  public func queryIfReadable(_ database: String, _ sql: String) async -> [[String]]? { sqliteQuery(database, sql) }
  public func environment(_ name: String) -> String? { ProcessInfo.processInfo.environment[name] }
  public func storedKey(_ key: StoredKey) async -> String? { keys?.value(key) }
  public func processes() async -> [RunningProcess] {
    await runningProcesses().map { RunningProcess(pid: $0.pid, command: $0.command) }
  }
  public func listeningPorts(_ pid: Int) async -> [Int] { await CapsuleSystem.listeningPorts(of: pid) }
  public func readSecret(_ service: String, account: String) async -> String? {
    await keychainPassword(service: service, account: account)
  }
  public func runCommand(_ path: String, _ arguments: [String], timeout: Double) async -> Bool {
    guard runsCommands else { return false }
    return await CapsuleSystem.runCommand(path, arguments, timeout: timeout)
  }
  public func loadMark(_ name: String) async -> String? {
    marks?.load(StoreFiles.usageMarks, as: [String: String].self)?[name]
  }
  public func saveMark(_ name: String, _ value: String) async {
    guard let marks else { return }
    var all = marks.load(StoreFiles.usageMarks, as: [String: String].self) ?? [:]
    all[name] = value
    marks.save(StoreFiles.usageMarks, all)
  }
}

/// The activity readers' and token scanner's view of this Mac.
public final class MacActivityHost: TokenScanHost, @unchecked Sendable {
  private let tails: TailReader
  private let store: JSONStore

  public init(store: JSONStore) {
    let home = userHome
    tails = TailReader(
      roots: [ActivityTuning.codexSessionsDir, ActivityTuning.claudeProjectsDir, ActivityTuning.grokSessionsDir]
        .map { joinPath(home, $0) }
    )
    self.store = store
  }

  public func now() -> Date { Date() }
  public var homeDir: String { userHome }
  public func listDir(_ dir: String) async -> [String] { listDirectory(dir) }
  public func readFile(_ path: String) async -> String? {
    readTextFile(path, maxBytes: ActivityTuning.maxRecordBytes)
  }
  public var canReadTail: Bool { true }
  public func readTail(_ path: String, bytes: Int) async -> String? { tails.read(path, bytes: bytes) }
  public func modifiedAt(_ path: String) async -> Date? { modificationDate(path) }
  public func isProcessAlive(_ pid: Int) async -> Bool { CapsuleSystem.isProcessAlive(pid) }
  public func processStartedAt(_ pid: Int) async -> Date? { processStartTime(pid) }
  public func query(_ database: String, _ sql: String) async -> [[String]] { sqliteRows(database, sql) }
  public func walk(_ dir: String) async -> [LogFile] { walkFiles(dir) }
  public func eachLine(_ path: String, _ onLine: (String) -> Void) async -> Bool {
    CapsuleSystem.eachLine(path, onLine)
  }
  public func loadTokenCache() -> [String: TokenFileEntry] {
    store.load(StoreFiles.tokenCache) ?? [:]
  }
  public func saveTokenCache(_ cache: [String: TokenFileEntry]) { store.save(StoreFiles.tokenCache, cache) }
}

/// The poller's clock, and where it remembers penalties and readings across
/// launches.
public struct MacPollerHost: PollerHost {
  public let usage: UsageHost
  private let store: JSONStore

  /// Reads with the keys saved beside the rest of the app's files, unless
  /// a host is given.
  public init(usage: UsageHost? = nil, store: JSONStore) {
    self.usage = usage ?? MacUsageHost(keys: KeyFile(directory: store.directory), marks: store)
    self.store = store
  }

  public func now() -> Date { Date() }
  public func loadBackoff() -> [String: Double] { store.load(StoreFiles.backoff) ?? [:] }
  public func saveBackoff(_ until: [String: Double]) { store.save(StoreFiles.backoff, until) }
  public func loadSnapshots() -> [UsageSnapshot] { store.load(StoreFiles.snapshots) ?? [] }
  public func saveSnapshots(_ snapshots: [UsageSnapshot]) { store.save(StoreFiles.snapshots, snapshots) }
}

/// The documents the hosts keep. Readings get their own files: they change
/// every poll, and the settings file should not.
public enum StoreFiles {
  public static let backoff = "usage-backoff.json"
  public static let snapshots = "usage-snapshots.json"
  public static let tokenCache = "token-cache.json"
  /// Readers' notes across launches, such as which lapsed Grok sign-in the
  /// CLI was last asked to renew (as a digest, never the token).
  public static let usageMarks = "usage-marks.json"
}
