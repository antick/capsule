import CapsuleCore
import CapsuleUsage
import Foundation
import Testing

private final class OpenCodeHost: UsageHost, @unchecked Sendable {
  var saved: [String]?
  var authFile: String?
  var pasted: String?
  var variables: [String: String] = [:]
  /// The answer to each token; any other is refused.
  var answers: [String: HTTPResponse] = [:]
  private(set) var asked: [String] = []
  private(set) var databases: [String] = []

  var homeDir: String { "/home" }
  func environment(_ name: String) -> String? { variables[name] }
  func readSecret(_ service: String) async -> String? { nil }
  func storedKey(_ key: StoredKey) async -> String? { key == .opencodeGo ? pasted : nil }
  func readFile(_ path: String) async -> String? { path == "/home/.local/share/opencode/auth.json" ? authFile : nil }
  func query(_ database: String, _ sql: String) async -> [[String]] { [] }
  func queryIfReadable(_ database: String, _ sql: String) async -> [[String]]? {
    databases.append(database)
    return saved?.map { [$0] }
  }
  func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    #expect(request.url == "https://opencode.ai/inference/go/v1/usage" && request.method == "GET")
    let token = String((request.headers["Authorization"] ?? "").dropFirst("Bearer ".count))
    asked.append(token)
    return answers[token] ?? HTTPResponse(status: 401)
  }
}

@Suite("OpenCode Go's documented usage endpoint")
struct OpenCodeGoTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let usage = HTTPResponse(
    status: 200,
    body: Data(
      #"{"usage":{"rolling":{"status":"ok","percent":30,"resetsAt":"2027-01-15T10:00:00.000Z"},"weekly":{"status":"rate-limited","percent":100,"resetsAt":"2027-01-18T00:00:00.000Z"},"monthly":{"status":"ok","percent":50,"resetsAt":"2027-02-01T00:00:00.000Z"}}}"#
        .utf8))
  let live = #"{"type":"oauth","access":"login","refresh":"never-used","expires":1800000060000}"#
  let lapsed = #"{"type":"oauth","access":"lapsed","refresh":"never-used","expires":1799999999000}"#
  let key = #"{"type":"key","key":"go-key"}"#

  private func read(_ host: OpenCodeHost) async throws -> UsageSnapshot {
    try await OpenCodeGoUsageProvider().fetchSnapshot(host, now: now)
  }

  @Test func theThreeLimitsBecomeWindows() async throws {
    let host = OpenCodeHost()
    host.saved = [live]
    host.answers = ["login": usage]
    let snapshot = try await read(host)
    #expect(snapshot.status == .ok && snapshot.primaryPercent == 30)
    #expect(snapshot.buckets.map(\.label) == ["5-hour window", "Weekly", "Monthly"])
    #expect(snapshot.buckets.map(\.percentUsed) == [30, 100, 50])
    #expect(host.databases == ["/home/.local/share/opencode/opencode.db"])
  }

  @Test func aRefusedSignInGivesWayToTheNext() async throws {
    let host = OpenCodeHost()
    host.saved = [key, live]
    host.answers = ["login": usage]
    #expect(try await read(host).status == .ok)
    #expect(host.asked == ["go-key", "login"])
  }

  /// A dead key ahead of a good login is not sent again at every poll.
  @Test func aRefusedSignInRestsWhileAnotherWorks() async throws {
    let host = OpenCodeHost()
    host.saved = [key, live]
    host.answers = ["login": usage]
    let provider = OpenCodeGoUsageProvider()
    for seconds in [0.0, 60, 299] {
      let snapshot = try await provider.fetchSnapshot(host, now: now.addingTimeInterval(seconds - 300))
      #expect(snapshot.status == .ok)
    }
    #expect(host.asked == ["go-key", "login", "login", "login"])
    _ = try await provider.fetchSnapshot(host, now: now)
    #expect(host.asked.suffix(2) == ["go-key", "login"])
  }

  @Test func whenNoneWorksTheNextReadTriesThemAll() async throws {
    let host = OpenCodeHost()
    host.saved = [key, live]
    host.answers = ["login": usage]
    let provider = OpenCodeGoUsageProvider()
    _ = try await provider.fetchSnapshot(host, now: now)
    host.answers = [:]
    #expect(try await provider.fetchSnapshot(host, now: now).status == .unauthenticated)
    host.answers = ["go-key": usage]
    #expect(try await provider.fetchSnapshot(host, now: now).status == .ok)
  }

  @Test func aLapsedLoginIsNeverSent() async throws {
    let host = OpenCodeHost()
    host.saved = [lapsed]
    #expect(try await read(host).status == .unauthenticated)
    #expect(host.asked.isEmpty)
  }

  @Test func aPastedKeyStandsAlone() async throws {
    let host = OpenCodeHost()
    host.pasted = "mine"
    host.saved = [live]
    host.answers = ["login": usage]
    #expect(try await read(host).status == .unauthenticated)
    #expect(host.asked == ["mine"])
  }

  @Test func theOldAuthFileCountsOnlyWithoutTheDatabase() async throws {
    let host = OpenCodeHost()
    host.authFile = #"{"opencode-go":{"type":"api","key":"old"}}"#
    host.answers = ["old": usage]
    #expect(try await read(host).status == .ok)
    host.saved = []
    #expect(try await read(host).status == .unauthenticated)
  }

  @Test func noSubscriptionLimitsAndFailuresAreToldApart() async throws {
    let host = OpenCodeHost()
    host.saved = [key]
    host.answers = ["go-key": HTTPResponse(status: 403)]
    #expect(try await read(host).status == .unauthenticated)
    host.answers = ["go-key": HTTPResponse(status: 429, headers: ["Retry-After": "60"])]
    await #expect(throws: RateLimited.self) { try await read(host) }
    host.answers = ["go-key": HTTPResponse(status: 500)]
    await #expect(throws: UsageReadError.http(.opencodeGo, 500)) { try await read(host) }
  }
}
