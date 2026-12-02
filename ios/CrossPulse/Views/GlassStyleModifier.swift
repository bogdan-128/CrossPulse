import SwiftUI

struct CrossPulseCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var tintColor: Color?

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tintColor?.opacity(0.08) ?? Color(.secondarySystemGroupedBackground))
                )
                .glassEffect(
                    .regular,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tintColor?.opacity(0.06) ?? Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                )
        }
    }
}

extension View {
    func crossPulseCard(cornerRadius: CGFloat = 22, tint: Color? = nil) -> some View {
        modifier(CrossPulseCardModifier(cornerRadius: cornerRadius, tintColor: tint))
    }
}
