import CapsuleCore
import Foundation

/// What `agy usage --json` prints: groups of models (Gemini, Claude and GPT),
/// each with windows reporting the share *left*.
public struct AntigravityReport: Sendable, Codable, Equatable {
  public struct Bucket: Sendable, Codable, Equatable {
    @Lenient public var id: String?
    @Lenient public var name: String?
    @Lenient public var window: String?
    @Lenient public var remaining_fraction: Double?
    @Lenient public var reset_time: String?
    @Lenient public var disabled: Bool?
  }
  public struct Group: Sendable, Codable, Equatable {
    @Lenient public var name: String?
    @LossyArray public var buckets: [Bucket]?
  }
  public struct Quota: Sendable, Codable, Equatable {
    @LossyArray public var groups: [Group]?
  }
  public struct Command: Sendable, Codable, Equatable {
    @Lenient public var name: String?
    @Lenient public var data: Quota?
  }
  @Lenient public var status: String?
  @Lenient public var command: Command?

  /// The groups of a usage report that succeeded, or none for anything else.
  var groups: [Group] {
    guard status == UsageEndpoints.Antigravity.successStatus,
      command?.name == UsageEndpoints.Antigravity.usageCommand
    else { return [] }
    return command?.data?.groups ?? []
  }
}

/// Each window as used share; a window with no figure is left out rather
/// than shown as full or empty.
public func mapAntigravity(_ report: AntigravityReport, now: Date) -> UsageSnapshot {
  var buckets: [UsageBucket] = []
  for group in report.groups {
    for bucket in group.buckets ?? [] where bucket.disabled != true {
      guard let left = bucket.remaining_fraction, left.isFinite else { continue }
      let id = bucket.id ?? "\(group.name ?? "")-\(bucket.window ?? "")"
      guard !buckets.contains(where: { $0.id == id }) else { continue }
      let weekly = bucket.window == "weekly"
      let short = bucket.window == "5h"
      let window = weekly ? Copy.weeklyWindow : short ? Copy.fiveHourWindow : bucket.name ?? ""
      let family = group.name.map(antigravityFamily) ?? ""
      buckets.append(
        UsageBucket(
          id: id, label: [family, window].filter { !$0.isEmpty }.joined(separator: Copy.accountLabelSeparator),
          percentUsed: clampPercent((1 - min(1, max(0, left))) * 100),
          resetsAt: bucket.reset_time ?? UsageBucket.notStarted, resetStyle: short ? .relative : .absolute,
          windowSeconds: weekly ? WindowLengths.week : short ? WindowLengths.fiveHours : nil))
    }
  }
  return UsageSnapshot(
    providerId: .antigravity, displayName: ProviderLabels.label(.antigravity), iconId: .antigravity,
    primaryPercent: buckets.map(\.percentUsed).max(), buckets: Array(buckets.prefix(HudLimits.maxCardBuckets + 1)),
    status: buckets.isEmpty ? .error : .ok, fetchedAt: isoString(now))
}

/// "Gemini Models" → "Gemini", "Claude and GPT models" → "Claude and GPT".
func antigravityFamily(_ name: String) -> String {
  name.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
}

/// Whether `agy --version` printed a version that has the usage command. An
/// older one could take the word as a prompt and spend quota, so anything
/// that is not plainly a new enough version is refused.
func antigravitySupportsUsage(_ output: String) -> Bool {
  let parts = jsTrim(output).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
  guard parts.count == 3, !parts.contains(nil) else { return false }
  return !parts.compactMap { $0 }.lexicographicallyPrecedes(UsageEndpoints.Antigravity.minimumVersion)
}

/// Antigravity's quota, only ever through Google's own unmodified CLI and its
/// documented script command, `agy usage --json`.
///
/// Google's terms (antigravity.google/terms, section 6) forbid using
/// Antigravity's credentials, such as OAuth tokens, inside other software,
/// and name the CLI's headless use as allowed. So nothing here may read
/// Antigravity's sign-in, call Google's servers, or talk to the app's
/// private language server. No other source is tried when the CLI fails.
public struct AntigravityUsageProvider: UsageProvider {
  public let id = ProviderId.antigravity
  /// Only the app keeps the note of the last run, so a one-off command line
  /// call shows the app's last reading instead of running the CLI again.
  public var readsOnlyInApp: Bool { true }
  /// Signed out, the CLI is left alone as long as after any other run.
  public var signedOutRetryMs: Double { UsageEndpoints.Antigravity.minimumGapSeconds * 1000 }
  private let shared = SharedRead()
  public init() {}

  public func fetchSnapshot(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    try await shared.read { try await readOnce(host, now: now) }
  }

  /// One run per gap, whether or not it worked. The run is noted before it
  /// starts and outlives a relaunch. A missing CLI or sign-in clears the note,
  /// so asking again after signing in is answered at once.
  private func readOnce(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    let mark = UsageEndpoints.Antigravity.lastRunMark
    if let last = await host.loadMark(mark).flatMap(LastRun.init(text:)), last.holds(now) {
      guard let reading = last.reading else { throw UsageReadError.unreadable(id) }
      return reading
    }
    await host.saveMark(mark, LastRun(at: now, reading: nil).text)
    let reading = try await runCLI(host, now: now)
    await host.saveMark(mark, reading.status == .ok ? LastRun(at: now, reading: reading).text : "")
    return reading
  }

  private func runCLI(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    guard let program = try await supportedCLI(host) else { return unauthenticatedSnapshot(id, fetchedAt: now) }
    let rules = UsageEndpoints.Antigravity.self
    guard
      let output = await host.runReport(
        program, rules.usageArguments, environment: rules.environment, timeout: rules.usageTimeoutSeconds),
      let status = output.status
    else { throw UsageReadError.unreadable(id) }
    if status != 0, needsSignIn(output) { return unauthenticatedSnapshot(id, fetchedAt: now) }
    guard status == 0,
      let report = try? JSONDecoder().decode(AntigravityReport.self, from: Data(output.output.utf8))
    else { throw UsageReadError.unreadable(id) }
    let reading = mapAntigravity(report, now: now)
    guard reading.status == .ok else { throw UsageReadError.unreadable(id) }
    return reading
  }

  /// The first installed `agy` that is new enough, or nil when there is none.
  /// Throws when one is installed but could not say its version: that is a
  /// failed read, not a missing CLI.
  private func supportedCLI(_ host: UsageHost) async throws -> String? {
    let rules = UsageEndpoints.Antigravity.self
    var unanswered = false
    for place in rules.cliPlaces {
      let path = place.inHome ? joinPath(host.homeDir, place.path) : "/" + place.path.joined(separator: "/")
      guard
        let version = await host.runReport(
          path, rules.versionArguments, environment: rules.environment, timeout: rules.versionTimeoutSeconds)
      else { continue }
      if version.status != 0 { unanswered = true } else if antigravitySupportsUsage(version.output) { return path }
    }
    if unanswered { throw UsageReadError.unreadable(id) }
    return nil
  }

  private func needsSignIn(_ output: CommandReport) -> Bool {
    let text = (output.output + output.errors).lowercased()
    return UsageEndpoints.Antigravity.signInMarkers.contains(where: text.contains)
  }
}

/// When the CLI last ran and what it said; no reading when it failed or never
/// finished.
private struct LastRun: Codable {
  var at: Date
  var reading: UsageSnapshot?

  init(at: Date, reading: UsageSnapshot?) {
    self.at = at
    self.reading = reading
  }

  init?(text: String) {
    guard let saved = try? JSONDecoder().decode(LastRun.self, from: Data(text.utf8)) else { return nil }
    self = saved
  }

  var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

  func holds(_ now: Date) -> Bool {
    (0..<UsageEndpoints.Antigravity.minimumGapSeconds).contains(now.timeIntervalSince(at))
  }
}

/// Gives a read that starts while another is running the same answer.
private actor SharedRead {
  private var running: Task<UsageSnapshot, Error>?

  func read(_ body: @escaping @Sendable () async throws -> UsageSnapshot) async throws -> UsageSnapshot {
    if let running { return try await running.value }
    let task = Task { try await body() }
    running = task
    defer { running = nil }
    return try await task.value
  }
}
