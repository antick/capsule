import CapsuleCore
import Testing

@Suite("The figures under a meter")
struct MeterCaptionTests {
  @Test func oneFigureReadsAsBefore() {
    #expect(meterCaption([85]) == "85%")
    #expect(meterCaption([nil]) == Copy.noReading)
  }

  @Test func aPairCarriesOneSignOnItsLastFigure() {
    let gap = DualRing.captionSeparator
    #expect(meterCaption([100, 85]) == "100\(gap)85%")
    #expect(meterCaption([nil, 40]) == "\(Copy.noReading)\(gap)40%")
    // With no week figure, the sign stays on the session's.
    #expect(meterCaption([12, nil]) == "12%\(gap)\(Copy.noReading)")
  }

  @Test func theCaptionStaysInsideTheRailAndClearOfTheNextMeter() {
    for scale in stride(from: HudScale.min, through: HudScale.max, by: HudScale.step) {
      let m = hudMetrics(scale)
      let width = meterCaptionWidth(m)
      #expect(width <= m.railWidth - m.railPaddingX)
      #expect(width <= m.meterSize + m.itemGap)
      #expect(width >= m.meterSize)
    }
  }
}
