import CapsuleCore
import CoreGraphics
import Foundation

/// One filled piece of a provider's mark, in its 24×24 artboard.
public struct IconShape {
  public let path: CGPath
  /// How strongly this piece is filled, so a one-colour mark can still tell
  /// its faces apart.
  public let opacity: Double
  public let evenOdd: Bool
}

/// The providers' marks, as the Electron dock draws them. Mirrors `icons.tsx`.
public enum ProviderIcons {
  public static let artboard = 24.0

  public static func shapes(_ id: ProviderId) -> [IconShape] {
    switch id {
    case .claude: return claude
    case .codex: return [IconShape(path: svgPath(openAIMark), opacity: 1, evenOdd: false)]
    case .grok: return [IconShape(path: svgPath(grokMark), opacity: 1, evenOdd: true)]
    case .cursor:
      return [
        IconShape(path: svgPath("M12 2.2 21 7.1 12 12 3 7.1Z"), opacity: 0.55, evenOdd: false),
        IconShape(path: svgPath("M3 7.1 12 12v9.8L3 16.9Z"), opacity: 0.8, evenOdd: false),
        IconShape(path: svgPath("M21 7.1 12 12v9.8l9-4.9Z"), opacity: 1, evenOdd: false),
      ]
    // Simple marks of Capsule's own for the providers added later, not the
    // providers' logos: an arch rising, a D, a route, a notched disc, a prompt.
    case .antigravity: return [IconShape(path: svgPath("M12 2.5 22 21h-4.6L12 10.6 6.6 21H2Z"), opacity: 1, evenOdd: false)]
    case .devin:
      return [
        IconShape(path: svgPath("M4 3h7.5a9 9 0 0 1 0 18H4ZM8 7v10h3.5a5 5 0 0 0 0-10Z"), opacity: 1, evenOdd: true)
      ]
    case .openrouter:
      return [
        IconShape(path: svgPath("M2 9.2h6.3l4.9-6.2H22v4h-7.2l-4.9 6.2H2Z"), opacity: 1, evenOdd: false),
        IconShape(path: svgPath("M2 16.2h20V21H2Z"), opacity: 0.7, evenOdd: false),
      ]
    case .deepseek: return [IconShape(path: svgPath("M12 3a9 9 0 1 0 9 9h-4.2A4.8 4.8 0 1 1 12 7.2Z"), opacity: 1, evenOdd: false)]
    case .opencodeGo:
      return [
        IconShape(path: svgPath("M3 4 12.5 12 3 20v-5L6.6 12 3 9Z"), opacity: 1, evenOdd: false),
        IconShape(path: svgPath("M12.5 16.4H21V20h-8.5Z"), opacity: 0.7, evenOdd: false),
      ]
    }
  }

  /// Anthropic's sunburst: tapered spokes radiating from a dense core, short
  /// spokes alternating with long ones.
  static var claude: [IconShape] {
    let rays = 12
    let inner = 1.1
    let outer = 10.4
    let rootHalf = 1.05
    let tipHalf = 0.62
    let shortRatio = 0.86
    let path = CGMutablePath()
    for index in 0..<rays {
      let angle = Double(index) * 2 * .pi / Double(rays) - .pi / 2
      let reach = outer * (index % 2 == 0 ? 1 : shortRatio)
      let (c, s) = (cos(angle), sin(angle))
      func point(_ radius: Double, _ half: Double, _ sign: Double) -> CGPoint {
        CGPoint(x: 12 + c * radius - s * half * sign, y: 12 + s * radius + c * half * sign)
      }
      path.move(to: point(inner, rootHalf, 1))
      path.addLine(to: point(reach, tipHalf, 1))
      path.addLine(to: point(reach, tipHalf, -1))
      path.addLine(to: point(inner, rootHalf, -1))
      path.closeSubpath()
    }
    path.addEllipse(in: CGRect(x: 12 - 1.85, y: 12 - 1.85, width: 3.7, height: 3.7))
    return [IconShape(path: path, opacity: 1, evenOdd: false)]
  }

  static let openAIMark =
    "M22.2819 9.8211a5.9847 5.9847 0 0 0-.5157-4.9108 6.0462 6.0462 0 0 0-6.5098-2.9A6.0651 6.0651 0 0 0 4.9807 4.1818a5.9847 5.9847 0 0 0-3.9977 2.9 6.0462 6.0462 0 0 0 .7427 7.0966 5.98 5.98 0 0 0 .511 4.9107 6.051 6.051 0 0 0 6.5146 2.9001A5.9847 5.9847 0 0 0 13.2599 24a6.0557 6.0557 0 0 0 5.7718-4.2058 5.9894 5.9894 0 0 0 3.9977-2.9001 6.0557 6.0557 0 0 0-.7475-7.0729zm-9.022 12.6081a4.4755 4.4755 0 0 1-2.8764-1.0408l.1419-.0804 4.7783-2.7582a.7948.7948 0 0 0 .3927-.6813v-6.7369l2.02 1.1686a.071.071 0 0 1 .038.052v5.5826a4.504 4.504 0 0 1-4.4945 4.494zm-9.6607-4.1254a4.4708 4.4708 0 0 1-.5346-3.0137l.142.0852 4.783 2.7582a.7712.7712 0 0 0 .7806 0l5.8428-3.3685v2.3324a.0804.0804 0 0 1-.0332.0615L9.74 19.9502a4.4992 4.4992 0 0 1-6.1408-1.6464zM2.3408 7.8956a4.485 4.485 0 0 1 2.3655-1.9728V11.6a.7664.7664 0 0 0 .3879.6765l5.8144 3.3543-2.0201 1.1685a.0757.0757 0 0 1-.071 0l-4.8303-2.7865A4.504 4.504 0 0 1 2.3408 7.872zm16.5963 3.8558L13.1038 8.364 15.1192 7.2a.0757.0757 0 0 1 .071 0l4.8303 2.7913a4.4944 4.4944 0 0 1-.6765 8.1042v-5.6772a.79.79 0 0 0-.407-.667zm2.0107-3.0231l-.142-.0852-4.7735-2.7818a.7759.7759 0 0 0-.7854 0L9.409 9.2297V6.8974a.0662.0662 0 0 1 .0284-.0615l4.8303-2.7866a4.4992 4.4992 0 0 1 6.6802 4.66zM8.3065 12.863l-2.02-1.1638a.0804.0804 0 0 1-.038-.0567V6.0742a4.4992 4.4992 0 0 1 7.3757-3.4537l-.142.0805L8.704 5.459a.7948.7948 0 0 0-.3927.6813zm1.0976-2.3654l2.602-1.4998 2.6069 1.4998v2.9994l-2.5974 1.4997-2.6067-1.4997Z"

  static let grokMark =
    "M9.27 15.29l7.978-5.897c.391-.29.95-.177 1.137.272.98 2.369.542 5.215-1.41 7.169-1.951 1.954-4.667 2.382-7.149 1.406l-2.711 1.257c3.889 2.661 8.611 2.003 11.562-.953 2.341-2.344 3.066-5.539 2.388-8.42l.006.007c-.983-4.232.242-5.924 2.75-9.383.06-.082.12-.164.179-.248l-3.301 3.305v-.01L9.267 15.292M7.623 16.723c-2.792-2.67-2.31-6.801.071-9.184 1.761-1.763 4.647-2.483 7.166-1.425l2.705-1.25a7.808 7.808 0 00-1.829-1A8.975 8.975 0 005.984 5.83c-2.533 2.536-3.33 6.436-1.962 9.764 1.022 2.487-.653 4.246-2.34 6.022-.599.63-1.199 1.259-1.682 1.925l7.62-6.815"

}
