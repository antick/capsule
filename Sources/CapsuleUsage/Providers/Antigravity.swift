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
  /// The gap between runs is kept in this process, so a one-off command line
  /// call shows the app's last reading instead of running the CLI again.
  public var readsOnlyInApp: Bool { true }
  private let gate = AntigravityGate()
  public init() {}

  public func fetchSnapshot(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    if let recent = await gate.recent(now: now) {
      guard let reading = recent.reading else { throw UsageReadError.unreadable(id) }
      return reading
    }
    guard let program = await supportedCLI(host) else { return unauthenticatedSnapshot(id, fetchedAt: now) }
    let rules = UsageEndpoints.Antigravity.self
    let output = await host.runReport(
      program, rules.usageArguments, environment: rules.environment, timeout: rules.usageTimeoutSeconds)
    if let output, output.status != 0, needsSignIn(output) { return unauthenticatedSnapshot(id, fetchedAt: now) }
    var reading: UsageSnapshot?
    if let output, output.status == 0,
      let report = try? JSONDecoder().decode(AntigravityReport.self, from: Data(output.output.utf8))
    {
      let mapped = mapAntigravity(report, now: now)
      if mapped.status == .ok { reading = mapped }
    }
    await gate.ran(at: now, reading: reading)
    guard let reading else { throw UsageReadError.unreadable(id) }
    return reading
  }

  /// The first installed `agy` that is new enough.
  private func supportedCLI(_ host: UsageHost) async -> String? {
    let rules = UsageEndpoints.Antigravity.self
    for place in rules.cliPlaces {
      let path = place.inHome ? joinPath(host.homeDir, place.path) : "/" + place.path.joined(separator: "/")
      let version = await host.runReport(
        path, rules.versionArguments, environment: rules.environment, timeout: rules.versionTimeoutSeconds)
      if let version, version.status == 0, antigravitySupportsUsage(version.output) { return path }
    }
    return nil
  }

  private func needsSignIn(_ output: CommandReport) -> Bool {
    let text = (output.output + output.errors).lowercased()
    return UsageEndpoints.Antigravity.signInMarkers.contains(where: text.contains)
  }
}

/// Keeps `agy` from running more than once in the gap, whether or not the last
/// run worked. A missing CLI or sign-in is not held, so signing in shows at once.
private actor AntigravityGate {
  private var last: (at: Date, reading: UsageSnapshot?)?

  func recent(now: Date) -> (at: Date, reading: UsageSnapshot?)? {
    guard let last, (0..<UsageEndpoints.Antigravity.minimumGapSeconds).contains(now.timeIntervalSince(last.at))
    else { return nil }
    return last
  }

  func ran(at now: Date, reading: UsageSnapshot?) { last = (now, reading) }
}
