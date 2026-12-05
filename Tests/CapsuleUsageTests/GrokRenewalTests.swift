import CapsuleCore
import CapsuleUsage
import Foundation
import Testing

/// A Mac with a Grok CLI whose run may renew the sign-in file.
private final class RenewingHost: UsageHost, @unchecked Sendable {
  private let lock = NSLock()
  private var auth: String
  private let renewed: String?
  private(set) var runs: [[String]] = []
  private(set) var sent: [String] = []
  /// Notes kept across launches, as the app's store keeps them.
  private(set) var marks: [String: String] = [:]

  init(auth: String, renewed: String?) {
    self.auth = auth
    self.renewed = renewed
  }

  var homeDir: String { "/home" }
  func environment(_ name: String) -> String? { nil }
  func readSecret(_ service: String) async -> String? { nil }
  func query(_ database: String, _ sql: String) async -> [[String]] { [] }
  func readFile(_ path: String) async -> String? {
    lock.withLock { path == "/home/.grok/auth.json" ? auth : nil }
  }

  func replaceAuth(_ next: String) { lock.withLock { auth = next } }
  func loadMark(_ name: String) async -> String? { lock.withLock { marks[name] } }
  func saveMark(_ name: String, _ value: String) async { lock.withLock { marks[name] = value } }

  func runCommand(_ path: String, _ arguments: [String], timeout: Double) async -> Bool {
    lock.withLock {
      runs.append([path] + arguments)
      // Only the CLI in its own folder is installed here.
      guard path == "/home/.grok/bin/grok", let renewed else { return false }
      auth = renewed
      return true
    }
  }

  func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    lock.withLock { sent.append(request.headers["Authorization"] ?? "") }
    return HTTPResponse(status: 200, body: Data(#"{"config":{"creditUsagePercent":40}}"#.utf8))
  }
}

private func authFile(_ signature: String, expires: String) -> String {
  #"{"k":{"key":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.e30.\#(signature)","expires_at":"\#(expires)"}}"#
}

@Suite("Grok asks its own CLI to renew a lapsed sign-in")
struct GrokRenewalTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func aRenewedSignInIsRead() async throws {
    let host = RenewingHost(
      auth: authFile("old", expires: "2020-01-01T00:00:00Z"),
      renewed: authFile("new", expires: "2099-01-01T00:00:00Z"))
    let snapshot = try await GrokUsageProvider().fetchSnapshot(host, now: now)
    #expect(host.runs == [["/home/.grok/bin/grok", "models"]])
    #expect(host.sent == ["Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.e30.new"])
    #expect(snapshot.status == .ok && snapshot.primaryPercent == 40)
  }

  @Test func aLiveSignInRunsNothing() async throws {
    let host = RenewingHost(auth: authFile("live", expires: "2099-01-01T00:00:00Z"), renewed: nil)
    _ = try await GrokUsageProvider().fetchSnapshot(host, now: now)
    #expect(host.runs.isEmpty)
    #expect(host.sent.count == 1)
  }

  @Test func aFailedRenewalIsAskedOncePerToken() async throws {
    let host = RenewingHost(auth: authFile("old", expires: "2020-01-01T00:00:00Z"), renewed: nil)
    let provider = GrokUsageProvider()
    let first = try await provider.fetchSnapshot(host, now: now)
    // Only the CLI in its own folder: never a `grok` elsewhere on the Mac.
    #expect(host.runs == [["/home/.grok/bin/grok", "models"]])
    #expect(first.status == .error && host.sent.isEmpty)

    // The same lapsed token is never asked about again, however long it waits.
    _ = try await provider.fetchSnapshot(host, now: now.addingTimeInterval(86_400))
    #expect(host.runs.count == 1)

    // A different lapsed token, written by a later CLI run, is asked about.
    host.replaceAuth(authFile("older", expires: "2020-02-01T00:00:00Z"))
    _ = try await provider.fetchSnapshot(host, now: now.addingTimeInterval(86_460))
    #expect(host.runs.count == 2)
    #expect(host.sent.isEmpty)
  }

  /// A relaunch starts a fresh reader; the same lapsed token is still not
  /// asked about again, so a CLI that falls back to its browser sign-in
  /// cannot open it at every launch.
  @Test func aRelaunchDoesNotAskAgain() async throws {
    let token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.e30.old"
    let host = RenewingHost(auth: authFile("old", expires: "2020-01-01T00:00:00Z"), renewed: nil)
    _ = try await GrokUsageProvider().fetchSnapshot(host, now: now)
    _ = try await GrokUsageProvider().fetchSnapshot(host, now: now.addingTimeInterval(60))
    #expect(host.runs.count == 1)
    // Only a digest is kept, never the token itself.
    let kept = try #require(host.marks[UsageEndpoints.Grok.renewalMark])
    #expect(!kept.contains(token) && !kept.contains("e30"))
  }
}
