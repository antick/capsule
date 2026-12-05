import AppKit
import CapsuleCore
import Testing

@testable import CapsuleDock

@MainActor
@Suite("A meter's figures fit the rail")
struct MeterCaptionFitTests {
  private func drawn(_ text: String, _ font: NSFont) -> Double {
    (text as NSString).size(withAttributes: [.font: font]).width
  }

  /// "100% · 100%" was wider than the rail and was cut at both ends.
  @Test func theWidestPairFitsAtEveryDockSize() {
    for scale in stride(from: HudScale.min, through: HudScale.max, by: HudScale.step) {
      let m = hudMetrics(scale)
      let text = meterCaption([100, 100])
      let font = fittedDigitFont(
        text, size: m.percentFontSize, width: meterCaptionWidth(m), minShare: DualRing.captionMinFontShare)
      #expect(drawn(text, font) <= meterCaptionWidth(m))
      #expect(font.pointSize > m.percentFontSize * DualRing.captionMinFontShare)
    }
  }

  @Test func oneFigureKeepsItsUsualSize() {
    let m = hudMetrics()
    let font = fittedDigitFont(
      meterCaption([100]), size: m.percentFontSize, width: meterCaptionWidth(m),
      minShare: DualRing.captionMinFontShare)
    #expect(abs(font.pointSize - m.percentFontSize) < 0.01)
  }
}
