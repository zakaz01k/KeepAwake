import KeepAwakeCore
import SwiftUI

enum Eye: CaseIterable {
  case inactive, active, closedLid, limited, error
  var title: String {
    switch self {
    case .inactive: "Inactive"
    case .limited: "Limited"
    case .error: "Error"
    default: "Active"
    }
  }
  var symbol: String {
    switch self {
    case .inactive: "circle"
    case .limited: "exclamationmark.triangle.fill"
    case .error: "exclamationmark.octagon.fill"
    default: "checkmark.circle.fill"
    }
  }
}
struct KeepAwakeLogoMark: View {
  @Environment(\.displayScale) var scale
  var body: some View {
    Canvas { c, size in
      c.scaleBy(x: size.width / 1024, y: size.height / 1024)
      let tile = Path(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 185,
        style: .continuous)
      c.fill(
        tile,
        with: .linearGradient(
          Gradient(colors: [Color(hex: 0x2B3139), Color(hex: 0x14181D)]),
          startPoint: .init(x: 512, y: 100), endPoint: .init(x: 512, y: 924)))
      if scale > 1 { c.stroke(tile, with: .color(.white.opacity(0.1)), lineWidth: 4) }
      var p = Path()
      p.move(to: .init(x: 214, y: 512))
      for (a, b, x, y, u, v) in [
        (512, 322, 300, 376, 407, 322), (810, 512, 617, 322, 724, 376),
        (512, 702, 724, 648, 617, 702), (214, 512, 407, 702, 300, 648),
      ] {
        p.addCurve(to: .init(x: a, y: b), control1: .init(x: x, y: y), control2: .init(x: u, y: v))
      }
      p.closeSubpath()
      let color = GraphicsContext.Shading.color(Color(hex: 0x54E5AE))
      c.stroke(p, with: color, style: .init(lineWidth: scale > 1 ? 52 : 64, lineJoin: .round))
      c.fill(Path(ellipseIn: .init(x: 415, y: 415, width: 194, height: 194)), with: color)
      if scale > 1 {
        c.fill(
          Path(ellipseIn: .init(x: 473, y: 473, width: 78, height: 78)),
          with: .color(Color(hex: 0x20252B)))
      }
    }.frame(width: 32, height: 32).accessibilityHidden(true)
  }
}
@MainActor enum MenuBarIconRenderer {
  static func image(_ eye: Eye, _ solid: Bool) -> NSImage {
    let image = NSImage(size: .init(width: 18, height: 18))
    for n in [18, 36] {
      guard
        let c = CGContext(
          data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { continue }
      let scale = CGFloat(n) / 18
      c.translateBy(x: 0, y: 18 * scale)
      c.scaleBy(x: scale, y: -scale)
      c.setLineCap(.round)
      c.setLineJoin(.round)
      let width: CGFloat = n == 18 ? 1 : 1.5
      func line(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ w: CGFloat) {
        c.setLineWidth(w)
        c.move(to: .init(x: x, y: y))
        c.addLine(to: .init(x: a, y: b))
        c.strokePath()
      }
      func dot(_ y: CGFloat, _ r: CGFloat) {
        c.fillEllipse(in: .init(x: 9 - r, y: y - r, width: 2 * r, height: 2 * r))
      }
      c.saveGState()
      if eye == .closedLid { c.translateBy(x: 0, y: -1) }
      c.move(to: .init(x: 1.5, y: 9))
      c.addQuadCurve(to: .init(x: 16.5, y: 9), control: .init(x: 9, y: -1))
      c.addQuadCurve(to: .init(x: 1.5, y: 9), control: .init(x: 9, y: 19))
      c.closePath()
      c.setLineWidth(width)
      c.drawPath(using: solid ? .fillStroke : .stroke)
      if solid { c.setBlendMode(.clear) }
      switch eye {
      case .active, .closedLid: dot(9, 2.5)
      case .limited: dot(9, 1)
      case .error:
        line(9, 6, 9, 9, 1.5)
        dot(11.5, 0.9)
      case .inactive:
        c.setBlendMode(.clear)
        line(3, 15, 15, 3, width + 2)
      }
      c.restoreGState()
      if eye == .inactive { line(3, 15, 15, 3, width) }
      if eye == .limited { line(7, 16, 11, 16, 1.5) }
      if eye == .closedLid { line(4, 16, 14, 16, 1.5) }
      if let cg = c.makeImage() {
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = image.size
        image.addRepresentation(rep)
      }
    }
    image.isTemplate = true
    return image
  }
}
struct IconStrip: View {
  let solid: Bool
  var body: some View {
    HStack(spacing: 16) {
      ForEach(Eye.allCases, id: \.self) { eye in
        Image(nsImage: MenuBarIconRenderer.image(eye, solid)).renderingMode(.template)
          .accessibilityLabel(eye.title)
      }
    }
  }
}
