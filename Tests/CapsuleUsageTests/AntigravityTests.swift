import CapsuleCore
import Foundation
import Testing

@testable import CapsuleUsage

/// The version of a copy that is installed but does not answer.
private let hung = "hung"

/// A Mac with some copies of `agy`. Anything Google forbids other software
/// from touching is recorded as a violation.
private final class AgyHost: UsageHost, @unchecked Sendable {
  private let lock = NSLock()
  private let versions: [String: String]
  private var answer: CommandReport?
  private(set) var runs: [String] = []
  private(set) var environments: [[String: String]] = []
  private(set) var violations: [String] = []
  private var marks: [String: String] = [:]
  /// How long a usage run takes, for reads that overlap.
  var usageDelayMs: UInt64 = 0

  init(versions: [String: String], answer: CommandReport?) {
    self.versions = versions
    self.answer = answer
  }

  var homeDir: String { "/home" }
  var usageRuns: Int { runs.filter { $0.hasSuffix("usage --json") }.count }
  func answerNext(_ next: CommandReport?) { lock.withLock { answer = next } }
  private func violate(_ what: String) { lock.withLock { violations.append(what) } }

  func environment(_ name: String) -> String? { nil }
  func loadMark(_ name: String) async -> String? { lock.withLock { marks[name] } }
  func saveMark(_ name: String, _ value: String) async { lock.withLock { marks[name] = value } }
  func readSecret(_ service: String) async -> String? {
    violate("keychain \(service)")
    return nil
  }
  func query(_ database: String, _ sql: String) async -> [[String]] {
    violate("database \(database)")
    return []
  }
  func readFile(_ path: String) async -> String? {
    violate("file \(path)")
    return nil
  }
  func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    violate("request \(request.url)")
    throw URLError(.notConnectedToInternet)
  }
  func runReport(_ path: String, _ arguments: [String], environment: [String: String], timeout: Double) async
    -> CommandReport?
  {
    if arguments != ["--version"], usageDelayMs > 0 { try? await Task.sleep(nanoseconds: usageDelayMs * 1_000_000) }
    return lock.withLock {
      guard let version = versions[path] else { return nil }
      runs.append(([path] + arguments).joined(separator: " "))
      environments.append(environment)
      return arguments == ["--version"]
        ? CommandReport(status: version == hung ? nil : 0, output: version + "\n") : answer
    }
  }
}

/// The shape agy 1.5.31 prints, with made-up figures.
private func report(status: String = "SUCCESS", command: String = "usage") -> CommandReport {
  CommandReport(
    status: 0,
    output: #"""
      {"conversation_id":"","status":"\#(status)","response":"text","num_turns":0,"usage":{"total_tokens":0},
       "command":{"name":"\#(command)","data":{"description":"d","groups":[
         {"name":"Gemini Models","buckets":[
           {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.4,"reset_time":"2027-01-20T00:00:00Z"},
           {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.75,"reset_time":"2027-01-15T10:00:00Z"}]},
         {"name":"Claude and GPT models","buckets":[
           {"id":"3p-weekly","window":"weekly","remaining_fraction":1},
           {"id":"3p-5h","window":"5h"},
           {"id":"off","window":"5h","remaining_fraction":1,"disabled":true}]}]}}}
      """#)
}

@Suite("Antigravity, only through Google's own CLI")
struct AntigravityTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let appCLI = "/home/.gemini/bin/agy"

  @Test func theReportBecomesWindows() async throws {
    let host = AgyHost(versions: [appCLI: "1.5.31"], answer: report())
    let snapshot = try await AntigravityUsageProvider().fetchSnapshot(host, now: now)
    #expect(snapshot.status == .ok && snapshot.primaryPercent == 60)
    #expect(snapshot.buckets.map(\.label) == ["Gemini · Weekly", "Gemini · 5-hour window", "Claude and GPT · Weekly"])
    #expect(snapshot.buckets.map(\.percentUsed) == [60, 25, 0])
    #expect(snapshot.buckets.map(\.hasStarted) == [true, true, false])
    #expect(host.runs == ["\(appCLI) --version", "\(appCLI) usage --json"])
    #expect(host.environments.allSatisfy { $0["AGY_CLI_DISABLE_AUTO_UPDATE"] == "true" })
  }

  /// Google's terms: no credentials, no servers of its own, whatever happens.
  @Test func nothingButTheCLIIsEverTouched() async {
    let answers: [CommandReport?] = [
      report(), nil, report(status: "ERROR"), report(command: "models"), CommandReport(status: 0, output: "junk"),
      CommandReport(status: 1, output: "", errors: "You are not logged into Antigravity. Not signed in."),
    ]
    for answer in answers {
      let host = AgyHost(versions: [appCLI: "1.5.31"], answer: answer)
      _ = try? await AntigravityUsageProvider().fetchSnapshot(host, now: now)
      #expect(host.violations == [])
    }
    let bare = AgyHost(versions: [:], answer: nil)
    #expect(try! await AntigravityUsageProvider().fetchSnapshot(bare, now: now).status == .unauthenticated)
    #expect(bare.violations == [])
  }

  /// An older CLI could take "usage" as a prompt, so it is never given it.
  @Test func anOldCLIIsPassedOver() async throws {
    let old = AgyHost(versions: [appCLI: "1.5.21"], answer: report())
    #expect(try await AntigravityUsageProvider().fetchSnapshot(old, now: now).status == .unauthenticated)
    #expect(old.usageRuns == 0)
    let both = AgyHost(versions: [appCLI: "1.5.21", "/opt/homebrew/bin/agy": "1.6.2"], answer: report())
    #expect(try await AntigravityUsageProvider().fetchSnapshot(both, now: now).status == .ok)
    #expect(both.runs.last == "/opt/homebrew/bin/agy usage --json")
  }

  @Test func versionsAreReadStrictly() {
    for good in ["1.5.22", "1.5.22\n", "1.6.0", "2.0.0", "1.10.0"] { #expect(antigravitySupportsUsage(good)) }
    for bad in ["1.5.21", "1.4.99", "0.9.30", "1.6", "v1.6.0", "", "1.6.0-beta", "1..6"] {
      #expect(!antigravitySupportsUsage(bad), "\(bad)")
    }
  }

  @Test func theCLIRunsAtMostOnceInTheGap() async throws {
    let provider = AntigravityUsageProvider()
    let host = AgyHost(versions: [appCLI: "1.5.31"], answer: report())
    let first = try await provider.fetchSnapshot(host, now: now)
    let held = try await provider.fetchSnapshot(host, now: now.addingTimeInterval(599))
    #expect(held == first && host.usageRuns == 1)
    // A failed run is held too, rather than retried at every poll.
    host.answerNext(nil)
    for seconds in [600.0, 700] {
      await #expect(throws: UsageReadError.unreadable(.antigravity)) {
        try await provider.fetchSnapshot(host, now: now.addingTimeInterval(seconds))
      }
    }
    #expect(host.usageRuns == 2)
  }

  /// Changing accounts or relaunching builds a new reader.
  @Test func aNewReaderKeepsTheGap() async throws {
    let host = AgyHost(versions: [appCLI: "1.5.31"], answer: report())
    let first = try await AntigravityUsageProvider().fetchSnapshot(host, now: now)
    let rebuilt = try await AntigravityUsageProvider().fetchSnapshot(host, now: now.addingTimeInterval(1))
    #expect(rebuilt == first && host.usageRuns == 1)
  }

  @Test func overlappingReadsShareOneRun() async throws {
    let host = AgyHost(versions: [appCLI: "1.5.31"], answer: report())
    host.usageDelayMs = 100
    let provider = AntigravityUsageProvider()
    async let one = provider.fetchSnapshot(host, now: now)
    async let two = provider.fetchSnapshot(host, now: now)
    let readings = try await [one, two]
    #expect(readings[0] == readings[1] && readings[0].status == .ok && host.usageRuns == 1)
  }

  /// A CLI that is there but does not answer is a failed read, which keeps the
  /// last numbers, not a missing sign-in, which drops them.
  @Test func anUnansweredVersionIsAFailedRead() async throws {
    let host = AgyHost(versions: [appCLI: hung], answer: report())
    await #expect(throws: UsageReadError.unreadable(.antigravity)) {
      try await AntigravityUsageProvider().fetchSnapshot(host, now: now)
    }
    #expect(host.usageRuns == 0)
    let both = AgyHost(versions: [appCLI: hung, "/opt/homebrew/bin/agy": "1.6.2"], answer: report())
    #expect(try await AntigravityUsageProvider().fetchSnapshot(both, now: now).status == .ok)
  }

  /// What `capsule --refresh` goes by.
  @Test func aOneOffCommandShowsTheLastReading() {
    let blocked = ["codex": now.timeIntervalSince1970 * 1000 + 1]
    #expect(AntigravityUsageProvider().usesLastReading(blockedUntil: [:], now: now))
    #expect(CodexUsageProvider().usesLastReading(blockedUntil: blocked, now: now))
    #expect(!CodexUsageProvider().usesLastReading(blockedUntil: blocked, now: now.addingTimeInterval(1)))
    #expect(!OpenCodeGoUsageProvider().usesLastReading(blockedUntil: blocked, now: now))
  }

  @Test func signingInShowsAtTheNextRead() async throws {
    let provider = AntigravityUsageProvider()
    let host = AgyHost(
      versions: [appCLI: "1.5.31"], answer: CommandReport(status: 1, output: "", errors: "Please sign in"))
    #expect(try await provider.fetchSnapshot(host, now: now).status == .unauthenticated)
    host.answerNext(report())
    #expect(try await provider.fetchSnapshot(host, now: now.addingTimeInterval(1)).status == .ok)
  }
}
