import CapsuleCore
import Foundation

/// OpenCode Go's documented usage answer: one meter for each limit.
public struct OpenCodeGoUsage: Sendable, Codable, Equatable {
  public struct Meter: Sendable, Codable, Equatable {
    @Lenient public var status: String?
    @Lenient public var percent: Double?
    @Lenient public var resetsAt: String?
  }
  public struct Meters: Sendable, Codable, Equatable {
    @Lenient public var rolling: Meter?
    @Lenient public var weekly: Meter?
    @Lenient public var monthly: Meter?
  }
  @Lenient public var usage: Meters?
}

/// The 5-hour, weekly and monthly limits; one with no figure is left out.
public func mapOpenCodeGo(_ payload: OpenCodeGoUsage, now: Date) -> UsageSnapshot {
  func bucket(_ id: String, _ label: String, _ meter: OpenCodeGoUsage.Meter?, _ seconds: Double) -> UsageBucket? {
    guard let used = meter?.percent, used.isFinite else { return nil }
    return UsageBucket(
      id: id, label: label, percentUsed: clampPercent(used), resetsAt: meter?.resetsAt ?? UsageBucket.notStarted,
      resetStyle: seconds == WindowLengths.fiveHours ? .relative : .absolute, windowSeconds: seconds)
  }
  let buckets = [
    bucket("rolling", Copy.fiveHourWindow, payload.usage?.rolling, WindowLengths.fiveHours),
    bucket("weekly", Copy.weeklyWindow, payload.usage?.weekly, WindowLengths.week),
    bucket("monthly", Copy.monthlyWindow, payload.usage?.monthly, WindowLengths.month),
  ].compactMap { $0 }
  return UsageSnapshot(
    providerId: .opencodeGo, displayName: ProviderLabels.label(.opencodeGo), iconId: .opencodeGo,
    primaryPercent: buckets.first?.percentUsed, buckets: buckets, status: buckets.isEmpty ? .error : .ok,
    fetchedAt: isoString(now))
}

/// The bearer token in one saved OpenCode sign-in: an API key, or a login
/// that has not lapsed. OpenCode renews its own logins; Capsule never does.
func openCodeToken(_ saved: JSONValue?, now: Date) -> String? {
  if let key = saved?["key"]?.asString, !key.isEmpty { return key }
  guard let access = saved?["access"]?.asString, !access.isEmpty else { return nil }
  if let expires = saved?["expires"]?.asDouble, expires <= now.timeIntervalSince1970 * 1000 { return nil }
  return access
}

/// OpenCode's own saved sign-ins, the active one first. Its database is the
/// source once it has one; the older auth file counts only without it, so a
/// sign-out there is not undone by a stale file.
func openCodeTokens(_ host: UsageHost, now: Date) async -> [String] {
  let rules = UsageEndpoints.OpenCodeGo.self
  let data = host.environment(rules.dataHomeEnv).flatMap { $0.hasPrefix("/") ? $0 : nil }
    ?? joinPath(host.homeDir, rules.dataHome)
  var tokens: [String?] = []
  if let rows = await host.queryIfReadable(joinPath(data, rules.databasePath), rules.credentialSQL) {
    tokens = rows.map { $0.first.flatMap(JSONValue.parse) }.map { openCodeToken($0, now: now) }
  } else if let auth = await host.readFile(joinPath(data, rules.authPath)).flatMap(JSONValue.parse) {
    tokens = rules.integrations.map { openCodeToken(auth[$0], now: now) }
  }
  return tokens.compactMap { $0 }
}

public struct OpenCodeGoUsageProvider: UsageProvider {
  public let id = ProviderId.opencodeGo
  private let refusals = RefusedTokens()
  public init() {}

  public func fetchSnapshot(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    // A key the user chose is the account they mean; it never falls back to
    // another sign-in.
    let chosen = await providerKey(host, .opencodeGo, env: UsageEndpoints.OpenCodeGo.keyEnv)
    let tokens: [String]
    if let chosen { tokens = [chosen] } else { tokens = await openCodeTokens(host, now: now) }
    // A refused sign-in with a good one behind it would otherwise be sent
    // again at every poll, since the read as a whole succeeds.
    let resting = await refusals.resting(now: now)
    var refused: [String] = []
    for token in tokens where !resting.contains(token) {
      let response = try await host.send(
        HTTPRequest(url: UsageEndpoints.OpenCodeGo.usageURL, headers: usageHeaders(["Authorization": "Bearer \(token)"])))
      // Refused or not subscribed: another saved sign-in may still be good.
      if response.status == 401 || response.status == 403 {
        refused.append(token)
        continue
      }
      if response.status == 429 { throw rateLimited(response, now: now) }
      guard response.ok else { throw UsageReadError.http(id, response.status) }
      let reading = mapOpenCodeGo(try decode(OpenCodeGoUsage.self, response, id), now: now)
      await refusals.add(refused, now: now)
      return reading
    }
    // None is good: the poller waits, and the next read tries them all.
    await refusals.clear()
    return unauthenticatedSnapshot(id, fetchedAt: now)
  }
}

/// Sign-ins refused while another worked, left alone as long as a signed-out
/// provider is. Held in memory only.
private actor RefusedTokens {
  private var refusedAt: [String: Date] = [:]

  func resting(now: Date) -> Set<String> {
    refusedAt = refusedAt.filter { now.timeIntervalSince($0.value) * 1000 < PollerTuning.signedOutRetryMs }
    return Set(refusedAt.keys)
  }

  func add(_ tokens: [String], now: Date) { for token in tokens { refusedAt[token] = now } }
  func clear() { refusedAt = [:] }
}
