import CapsuleCore
import CapsuleHUD
import SwiftUI

/// How much the provider's agents have got through, from their own logs.
/// The logs are one tool's on this Mac, so the heading names that tool: use
/// in the provider's other apps, or in the cloud, never reaches them.
struct TokenSection: View {
  let tokens: TokenUsage
  let m: HudMetrics
  let theme: HudTheme

  var body: some View {
    let source = Copy.tokenSource(tokens.providerId)
    VStack(alignment: .leading, spacing: m.cardBucketGap) {
      HStack(alignment: .firstTextBaseline, spacing: m.cardResetGap) {
        Text(tokens.todayCost == nil ? Copy.tokenUsage : Copy.tokensAndSpend).lineLimit(1)
        Spacer(minLength: 0)
        if let source {
          Text(source).font(.system(size: m.cardResetSize)).foregroundStyle(color(theme.textMuted)).lineLimit(1)
        }
      }
      .frame(height: m.cardTextLine)
      .help(source.map(Copy.tokenSourceHint) ?? "")
      row(Copy.tokensToday, tokens.todayTokens, tokens.todayCost)
      row(Copy.tokensMonth, tokens.monthTokens, tokens.monthCost)
    }
    .font(.system(size: m.cardLabelSize))
    .padding(.top, m.cardSectionGap)
  }

  /// Tokens, and beside them the spend they come to at list price.
  private func row(_ label: String, _ value: Double, _ cost: Double?) -> some View {
    let spend = cost.map { (tokens.costPartial == true ? Copy.atLeast : "") + formatMoney($0) }
    return HStack(spacing: m.cardResetGap) {
      Text(label).foregroundStyle(color(theme.textMuted))
      Spacer(minLength: 0)
      Text([formatCompactCount(value), spend].compactMap { $0 }.joined(separator: Copy.paceSeparator)).monospacedDigit()
    }
    .help(cost == nil ? "" : Copy.spendHint)
    .lineLimit(1)
    .frame(height: m.cardTextLine)
  }
}
