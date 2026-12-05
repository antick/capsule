import Foundation

/// Where Capsule shows itself: the edge dock alone, the menu bar alone, or
/// both. With the dock alone there is no menu-bar item at all; the dock's
/// right-click, or opening the app again, reaches Settings.
public enum Presence: String, Sendable, Codable, CaseIterable {
  case dock, menuBar = "menu-bar", both

  public var showsDock: Bool { self != .menuBar }
  public var showsMenuBarItem: Bool { self != .dock }
}

/// What the menu-bar item draws.
public enum MenuBarStyle: String, Sendable, Codable, CaseIterable {
  /// Capsule's own mark.
  case icon
  /// The figures the user chose: per provider, its mark with up to two
  /// figures stacked beside it.
  case figures
}

/// How each ring on the dock reads.
public enum DockRings: String, Sendable, Codable, CaseIterable {
  /// One ring: the card's top window.
  case single
  /// Two rings: the short window outside, the week inside.
  case sessionAndWeek = "session-and-week"
}

/// What each dock meter is drawn as.
public enum MeterStyle: String, Sendable, Codable, CaseIterable {
  /// A ring that fills as the window is used.
  case rings
  /// A tile that drains as the window is used: full while plenty is left.
  case gauges
}

/// How a pinned metric is drawn.
public enum PinStyle: String, Sendable, Codable, CaseIterable {
  case text, bars
}

/// One metric on a meter's card: a meter and one of its windows.
public struct MetricKey: Hashable, Sendable, Codable {
  public var meter: String
  public var bucket: String

  public init(meter: String, bucket: String) {
    self.meter = meter
    self.bucket = bucket
  }

  public init(_ meter: MeterId, _ bucket: String) { self.init(meter: meter.rawValue, bucket: bucket) }

  /// `claude/current-session`, as settings store it.
  public var rawValue: String { "\(meter)/\(bucket)" }

  public init?(rawValue: String) {
    guard let slash = rawValue.lastIndex(of: "/") else { return nil }
    let meter = String(rawValue[..<slash])
    let bucket = String(rawValue[rawValue.index(after: slash)...])
    guard !meter.isEmpty, !bucket.isEmpty else { return nil }
    self.init(meter: meter, bucket: bucket)
  }
}

extension Presence: SettingDefault { public static let settingDefault = Presence.dock }
extension MenuBarStyle: SettingDefault { public static let settingDefault = MenuBarStyle.icon }
extension DockRings: SettingDefault { public static let settingDefault = DockRings.single }
extension MeterStyle: SettingDefault { public static let settingDefault = MeterStyle.rings }
extension PinStyle: SettingDefault { public static let settingDefault = PinStyle.text }

public enum MenuBarLimits {
  /// Figures stacked beside one mark: as many as fit the bar's height, one
  /// above the other.
  public static let valuesPerMeter = 2
}

/// One figure in the menu bar: the share shown, and the share used that its
/// colour follows.
public struct MenuBarValue: Equatable, Sendable {
  /// Already flipped to "left" when the user reads it so.
  public var percent: Double?
  public var used: Double?

  public init(percent: Double?, used: Double?) {
    self.percent = percent
    self.used = used
  }
}

/// One provider's mark in the menu bar with up to two figures beside it,
/// stacked: its session above its week, as one item.
public struct MenuBarEntry: Equatable, Sendable {
  public var provider: ProviderId
  public var values: [MenuBarValue]

  public init(provider: ProviderId, values: [MenuBarValue]) {
    self.provider = provider
    self.values = values
  }
}

/// A meter's short window and its weekly one, where it has them: the pair
/// the menu bar shows for a provider. One alone when that is all there is.
public func sessionAndWeek(_ snapshot: UsageSnapshot) -> [UsageBucket] {
  let length = { (bucket: UsageBucket) in WindowLengths.seconds(snapshot.providerId, bucket) }
  let session = snapshot.buckets.first { length($0).map { $0 <= WindowLengths.day } ?? false }
  let week = snapshot.buckets.first { length($0).map { $0 >= WindowLengths.week } ?? false }
  let pair = [session, week].compactMap { $0 }
  return pair.isEmpty ? Array(snapshot.buckets.prefix(1)) : pair
}

/// The colour a window takes on a card: the session's for a day or less,
/// the week's for anything longer, as the two rings are drawn.
public func meterRole(_ provider: ProviderId, _ bucket: UsageBucket) -> MeterRole {
  (WindowLengths.seconds(provider, bucket) ?? 0) > WindowLengths.day ? .week : .session
}

/// What the menu-bar item shows for these readings, in the dock's order.
/// Within a meter its figures read shortest window first, whatever order
/// they were chosen in. Empty means Capsule's own mark.
public func menuBarEntries(_ settings: CapsuleSettings, _ snapshots: [UsageSnapshot]) -> [MenuBarEntry] {
  guard settings.menuBarStyle == .figures else { return [] }
  func value(_ used: Double?) -> MenuBarValue {
    let rounded = used.map(jsRound)
    return MenuBarValue(percent: rounded.map { settings.usageDisplay == .remaining ? 100 - $0 : $0 }, used: rounded)
  }
  let chosen = Set(settings.pinnedMetrics)
  return snapshots.compactMap { snapshot in
    let picked = snapshot.buckets.filter { chosen.contains(MetricKey(snapshot.meterId, $0.id)) }
      .sorted { (WindowLengths.seconds(snapshot.providerId, $0) ?? .infinity) < (WindowLengths.seconds(snapshot.providerId, $1) ?? .infinity) }
      .prefix(MenuBarLimits.valuesPerMeter)
    guard !picked.isEmpty else { return nil }
    return MenuBarEntry(provider: snapshot.providerId, values: picked.map { value($0.percentUsed) })
  }
}

extension CapsuleSettings {
  /// Chooses or drops one figure. A meter already showing two drops its
  /// oldest choice to make room, so a click always does what it says.
  public mutating func toggleFigure(_ key: MetricKey, _ on: Bool) {
    pinnedMetrics.removeAll { $0 == key }
    guard on else { return }
    let mine = pinnedMetrics.filter { $0.meter == key.meter }
    if mine.count >= MenuBarLimits.valuesPerMeter, let oldest = mine.first {
      pinnedMetrics.removeAll { $0 == oldest }
    }
    pinnedMetrics.append(key)
  }

  /// Figures to start from when none are chosen: the busiest meter's
  /// session and week.
  public mutating func seedFigures(_ snapshots: [UsageSnapshot]) {
    guard pinnedMetrics.isEmpty,
      let busiest = snapshots.filter({ $0.primaryPercent != nil }).max(by: { $0.primaryPercent! < $1.primaryPercent! })
        ?? snapshots.first
    else { return }
    pinnedMetrics = sessionAndWeek(busiest).map { MetricKey(busiest.meterId, $0.id) }
  }
}

/// The week's ring on the dock, in shares of the session ring's stroke.
public enum DualRing {
  public static let strokeShare = 0.6
  public static let gapShare = 0.2
  /// Between the session's figure and the week's under a meter. Thin spaces
  /// keep the pair inside the rail.
  public static let captionSeparator = "\u{2009}·\u{2009}"
  /// The smallest the pair's text shrinks to, in shares of its usual size,
  /// when it would still run past the rail.
  public static let captionMinFontShare = 0.75
}

/// The figures under a meter. One reads as before, "85%". A pair carries one
/// percent sign, on its last figure, as "100 · 85%" does: with a sign on
/// each, "100% · 100%" is wider than the rail and is cut at both ends.
public func meterCaption(_ figures: [Double?]) -> String {
  let last = figures.lastIndex { $0 != nil }
  return figures.enumerated().map { index, figure in
    guard let figure else { return Copy.noReading }
    let number = jsString(.number(figure))
    return figures.count == 1 || index == last ? number + Copy.percentSuffix : number
  }
  .joined(separator: figures.count == 1 ? "" : DualRing.captionSeparator)
}

/// A gauge tile on the dock, in shares of the meter's size.
public enum Gauge {
  /// The tile's corner radius.
  public static let cornerShare = 0.3
  /// Between the session's column and the week's.
  public static let gapShare = 0.05
  /// The light across the tile's top half.
  public static let sheenAlpha = 0.18
  /// The fill is a tint of the meter's colour, so the mark reads over it
  /// on any theme; a solid band marks the level.
  public static let fillAlpha = 0.32
  /// The level band's depth, in shares of the tile's height.
  public static let levelShare = 0.09
  /// The halo that keeps the mark legible over the fill.
  public static let iconHaloAlpha = 0.45
  public static let iconHaloRadius = 1.5
  /// The outline of a tile with no reading, in shares of the ring's stroke,
  /// so it never passes for a window used up.
  public static let outlineShare = 0.5
}

/// Sizes of the menu-bar item's picture, in points.
public enum MenuBarMetrics {
  public static let height = 18.0
  public static let iconSize = 14.0
  public static let iconGap = 3.0
  public static let entryGap = 8.0
  public static let fontSize = 12.0
  /// Two figures stacked in the bar's height.
  public static let stackedFontSize = 8.5
  public static let stackedBarHeight = 4.0
  public static let stackedGap = 2.0
  public static let barWidth = 22.0
  public static let barHeight = 5.0
  public static let trackAlpha = 0.25
}

/// Sizes of the panel the menu-bar item opens, in points.
public enum MenuBarPanelMetrics {
  public static let padding = 12.0
  public static let cardGap = 8.0
  public static let maxHeight = 620.0
  public static let cornerRadius = 12.0
  /// The card's tint over the panel, a share of the text colour.
  public static let cardTint = 0.06
}
