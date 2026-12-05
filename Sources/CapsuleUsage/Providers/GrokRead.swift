import CapsuleCore
import CryptoKit
import Foundation

public struct GrokUsageProvider: UsageProvider {
  public let id = ProviderId.grok
  private let renewal = GrokRenewal()
  public init() {}

  public func fetchSnapshot(_ host: UsageHost, now: Date) async throws -> UsageSnapshot {
    let path = credentialPath(host, env: UsageEndpoints.Grok.homeEnv, UsageEndpoints.Grok.authPath)
    guard var auth = await readAuth(host, path, now: now) else {
      return unauthenticatedSnapshot(id, fetchedAt: now)
    }
    // The CLI's sign-in lasts hours and renews only while the CLI runs. A
    // lapsed one is not a sign-out: ask the CLI to renew it, the way it does
    // itself, and never send a token xAI will refuse.
    if auth.expired, await renewal.shouldAsk(about: auth.token, host), await askCLIToRenew(host),
      let renewed = await readAuth(host, path, now: now)
    {
      auth = renewed
    }
    if auth.expired { return expiredSnapshot(id, fetchedAt: now) }
    var headers = usageHeaders([
      "Authorization": "Bearer \(auth.token)",
      "X-XAI-Token-Auth": UsageEndpoints.Grok.tokenAuthValue,
    ])
    if let user = auth.userId { headers[UsageEndpoints.Grok.userIdHeader] = user }
    let response = try await host.send(HTTPRequest(url: UsageEndpoints.Grok.billingURL, headers: headers))
    if response.status == 401 || response.status == 403 { return unauthenticatedSnapshot(id, fetchedAt: now) }
    // Told to wait: say so, so the poller backs off rather than knocking
    // again next minute.
    if response.status == 429 { throw rateLimited(response, now: now) }
    guard response.ok else { throw UsageReadError.http(id, response.status) }
    return mapGrokCredits(try decode(GrokBillingPayload.self, response, id), fetchedAt: now)
  }
}

private func readAuth(_ host: UsageHost, _ path: String, now: Date) async -> GrokAuth? {
  guard let raw = await host.readFile(path) else { return nil }
  return grokAuthFromFile(raw, now: now)
}

/// Runs the Grok CLI from its own folder with its model-listing command,
/// which makes it renew its own sign-in. Capsule never handles the refresh
/// token or writes the CLI's files; the CLI does both, under its own locks.
private func askCLIToRenew(_ host: UsageHost) async -> Bool {
  let home = host.environment(UsageEndpoints.Grok.homeEnv).flatMap { $0.isEmpty ? nil : $0 }
    ?? joinPath(host.homeDir, [UsageEndpoints.Grok.homeFolder])
  return await host.runCommand(
    joinPath(home, UsageEndpoints.Grok.binaryInHome), UsageEndpoints.Grok.renewArguments,
    timeout: UsageEndpoints.Grok.renewTimeoutSeconds
  )
}

/// Asks the CLI once per lapsed token, never again for the same one, even
/// after a relaunch. A CLI that could not renew it, perhaps because the
/// sign-in has truly ended, may fall back to its browser sign-in; asking again
/// on a timer or at every launch could open that again and again. A new
/// token, written when the user runs the CLI, is asked about afresh.
///
/// Only a digest of the token is kept, in memory and across launches.
actor GrokRenewal {
  private var lastDigest: String?

  func shouldAsk(about token: String, _ host: UsageHost) async -> Bool {
    let digest = grokTokenDigest(token)
    guard digest != lastDigest else { return false }
    // Claimed before any wait, so two reads at once cannot both ask.
    lastDigest = digest
    if await host.loadMark(UsageEndpoints.Grok.renewalMark) == digest { return false }
    await host.saveMark(UsageEndpoints.Grok.renewalMark, digest)
    return true
  }
}

/// A token's SHA-256, in hex: enough to recognise it again, useless as a
/// credential.
func grokTokenDigest(_ token: String) -> String {
  SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// No reading this time. The poller keeps the previous numbers and marks them
/// stale, so the meter does not drop to "not signed in" between CLI runs.
private func expiredSnapshot(_ id: ProviderId, fetchedAt: Date) -> UsageSnapshot {
  UsageSnapshot(
    providerId: id, displayName: ProviderLabels.label(id), iconId: id,
    primaryPercent: nil, buckets: [], status: .error, fetchedAt: isoString(fetchedAt)
  )
}
