import CapsuleCore
import Foundation

public struct HTTPRequest: Sendable, Equatable {
  public var method: String
  public var url: String
  public var headers: [String: String]
  public var body: String?

  public init(
    method: String = "GET", url: String, headers: [String: String], body: String? = nil
  ) {
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
  }
}

public struct HTTPResponse: Sendable {
  public var status: Int
  public var headers: [String: String]
  public var body: Data

  public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
    self.status = status
    self.headers = headers
    self.body = body
  }

  public var ok: Bool { (200...299).contains(status) }

  /// Header names are case-insensitive.
  public func header(_ name: String) -> String? {
    headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
  }
}

/// Everything a provider's read needs from the machine, so it runs against a
/// stub world in tests and against the real Mac in the app.
public protocol UsageHost: Sendable {
  var homeDir: String { get }
  /// Throws only when no response arrived at all.
  func send(_ request: HTTPRequest) async throws -> HTTPResponse
  func readFile(_ path: String) async -> String?
  /// A generic-password item from the login keychain.
  func readSecret(_ service: String) async -> String?
  /// Rows from a read-only SQL query, or none if the store cannot be read.
  func query(_ database: String, _ sql: String) async -> [[String]]
  /// The same, but nil when the store could not be read at all.
  func queryIfReadable(_ database: String, _ sql: String) async -> [[String]]?
  func storedKey(_ key: StoredKey) async -> String?
  func environment(_ name: String) -> String?
  /// Runs a program with no input and its output discarded. True when it
  /// exited cleanly within the time given.
  func runCommand(_ path: String, _ arguments: [String], timeout: Double) async -> Bool
  /// Runs a tool's documented command and returns what it printed. It gets no
  /// input, an empty folder to run in, and no way to open a browser. Nil when
  /// there is no such program, or none may be run.
  func runReport(_ path: String, _ arguments: [String], environment: [String: String], timeout: Double) async
    -> CommandReport?
  /// A small note a reader keeps across launches, never a credential.
  func loadMark(_ name: String) async -> String?
  func saveMark(_ name: String, _ value: String) async
  /// Where "today" begins for spend read by the day.
  var timeZone: TimeZone { get }
}

public protocol UsageProvider: Sendable {
  var id: ProviderId { get }
  /// The meter this reader fills: the provider's own sign-in unless it reads
  /// an added account.
  var meter: MeterId { get }
  /// Whether only the running app may read this: a one-off command may not run
  /// other programs, and is not given the app's note of when it last did.
  var readsOnlyInApp: Bool { get }
  /// How long to leave it alone after it answered "not signed in", unless the
  /// user asks for it by name.
  var signedOutRetryMs: Double { get }
  /// The provider's current reading. Throws ``RateLimited`` when told to wait,
  /// and ``UsageReadError`` when the read failed some other way.
  func fetchSnapshot(_ host: UsageHost, now: Date) async throws -> UsageSnapshot
}

/// How a command ended and what it printed. `errors` can name accounts or
/// paths, so it is only ever searched, never shown or logged.
public struct CommandReport: Sendable, Equatable {
  /// Nil when the program is there but did not start or finish in time.
  public var status: Int?
  public var output: String
  public var errors: String

  public init(status: Int?, output: String = "", errors: String = "") {
    self.status = status
    self.output = output
    self.errors = errors
  }
}

extension UsageHost {
  public func queryIfReadable(_ database: String, _ sql: String) async -> [[String]]? { await query(database, sql) }
  /// A key the user saved in Settings.
  public func storedKey(_ key: StoredKey) async -> String? { nil }
  public func runCommand(_ path: String, _ arguments: [String], timeout: Double) async -> Bool { false }
  public func runReport(_ path: String, _ arguments: [String], environment: [String: String], timeout: Double) async
    -> CommandReport?
  { nil }
  public func loadMark(_ name: String) async -> String? { nil }
  public func saveMark(_ name: String, _ value: String) async {}
  public var timeZone: TimeZone { .current }
}

extension UsageProvider {
  public var meter: MeterId { MeterId(id) }
  public var readsOnlyInApp: Bool { false }
  public var signedOutRetryMs: Double { PollerTuning.signedOutRetryMs }

  /// Whether a one-off command shows the app's last reading instead of asking
  /// again: only the app may read it, or it is still being backed off from.
  public func usesLastReading(blockedUntil: [String: Double], now: Date) -> Bool {
    readsOnlyInApp || (blockedUntil[meter.rawValue] ?? 0) > now.timeIntervalSince1970 * 1000
  }
}

public enum UsageReadError: Error, Equatable {
  case http(ProviderId, Int)
  case unreadable(ProviderId)
}

/// The headers every usage request carries, plus the provider's own.
func usageHeaders(_ extra: [String: String] = [:]) -> [String: String] {
  ["Accept": "application/json", "User-Agent": UsageEndpoints.userAgent]
    .merging(extra) { _, new in new }
}

/// A tool's auth file, which its own environment variable can move.
func credentialPath(_ host: UsageHost, env: String, _ segments: [String]) -> String {
  if let override = host.environment(env), !override.isEmpty {
    return joinPath(override, [segments.last ?? "auth.json"])
  }
  return joinPath(host.homeDir, segments)
}

/// A request body as JSON text, for values that must be escaped.
func jsonBody(_ object: [String: Any]) -> String {
  guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
  return String(decoding: data, as: UTF8.self)
}

func decode<Payload: Decodable>(_ type: Payload.Type, _ response: HTTPResponse, _ provider: ProviderId) throws
  -> Payload
{
  do {
    return try JSONDecoder().decode(type, from: response.body)
  } catch {
    throw UsageReadError.unreadable(provider)
  }
}

func rateLimited(_ response: HTTPResponse, now: Date, fallback: UsageSnapshot? = nil) -> RateLimited {
  RateLimited(retryAfterMs: retryAfterMs(header: response.header("Retry-After"), now: now), fallback: fallback)
}
