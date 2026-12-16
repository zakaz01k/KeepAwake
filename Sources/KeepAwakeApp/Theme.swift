import KeepAwakeCore
import SwiftUI

extension Color {
  init(hex: Int) {
    self.init(
      .sRGB, red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
      blue: Double(hex & 255) / 255)
  }
}
struct Theme: DynamicProperty {
  @Environment(\.colorScheme) var scheme
  @Environment(\.displayScale) var scale
  @Environment(\.accessibilityReduceTransparency) var opaque
  @Environment(\.colorSchemeContrast) var contrast
  @Environment(\.accessibilityReduceMotion) var reduced
  var dark: Bool { scheme == .dark }
  var strong: Bool { contrast == .increased }
  func pair(_ a: Int, _ b: Int) -> Color { Color(hex: dark ? a : b) }
  var panel: Color { pair(0x14171B, 0xF5F7F9) }
  var card: Color { pair(0x21252B, 0xFFFFFF) }
  var inset: Color { pair(0x191D22, 0xEDF1F5) }
  var raised: Color { pair(0x2B3037, 0xE9EDF2) }
  var pressed: Color { pair(0x343941, 0xE1E6EB) }
  var ink: Color { pair(0xF4F6F8, 0x171C21) }
  var secondary: Color { pair(0xC1C9D2, 0x404C58) }
  var detail: Color { strong ? ink : pair(0xAEB9C6, 0x4A5865) }
  var active: Color { pair(0x54E5AE, 0x006343) }
  var limited: Color { pair(0xFFD080, 0x7C4800) }
  var error: Color { pair(0xFF9397, 0xA02134) }
  var inactive: Color { pair(0xBEC9D7, 0x44505D) }
  var outline: Color { pair(0x929EAB, 0x62707F) }
  var rule: Color {
    strong ? outline : Color(hex: dark ? 0xffffff : 0x171c21).opacity(dark ? 0.09 : 0.12)
  }
  var highlight: Color { strong ? outline : .white.opacity(dark ? 0.15 : 0.8) }
  var pixel: CGFloat { 1 / scale }
  var line: some View { rule.frame(height: pixel) }
  @ViewBuilder var backdrop: some View {
    if opaque || strong {
      panel
    } else {
      panel.opacity(dark ? 0.94 : 0.96).background(.ultraThinMaterial)
    }
  }
  func tint(_ eye: Eye) -> Color {
    switch eye {
    case .inactive: inactive
    case .limited: limited
    case .error: error
    default: active
    }
  }
}
extension View {
  func card(_ t: Theme, _ color: Color? = nil, radius: CGFloat = 12) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return background(color ?? t.card, in: shape).overlay {
      shape.strokeBorder(t.rule, lineWidth: t.pixel).mask(Rectangle().padding(.top, t.pixel))
      shape.strokeBorder(t.highlight, lineWidth: t.pixel).mask(alignment: .top) {
        Rectangle().frame(height: t.pixel)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }
  func well(_ t: Theme) -> some View {
    font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(10).frame(
      maxWidth: .infinity, alignment: .leading
    ).card(t, t.inset, radius: 10)
  }
}
struct Busy: View { var body: some View { ProgressView().controlSize(.small).frame(width: 40) } }

// The CLT-only toolchain lacks the SwiftUI State macro plugin. Use the property wrapper directly.
typealias LocalState<Value> = SwiftUI.State<Value>
