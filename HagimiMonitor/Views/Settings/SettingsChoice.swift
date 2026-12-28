import SwiftUI

/// 同组短选项共用等宽分段，保留键盘导航和系统选择器的辅助功能语义。
struct SettingsChoice<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let items: [Value]
    let title: (Value) -> String
    var width: CGFloat = 238
    var symbol: ((Value) -> String)?
    @Namespace private var indicator
    @FocusState private var isFocused: Bool
    @State private var hovered: Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let selected = selection == item
                Button {
                    isFocused = true
                    if !selected { selection = item }
                } label: {
                    Group {
                        if let symbol {
                            Image(systemName: symbol(item))
                                .font(.body.weight(.medium))
                                .help(title(item))
                        } else {
                            Text(title(item))
                                .font(.callout.weight(selected ? .semibold : .medium))
                                .multilineTextAlignment(.center)
                        }
                    }
                    .foregroundStyle(Color.primary.opacity(selected || hovered == item || contrast == .increased ? 1 : 0.76))
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .contentShape(Rectangle())
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(scheme == .dark ? Color.white.opacity(0.19) : Color.white)
                                .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                                .overlay {
                                    if contrast == .increased {
                                        RoundedRectangle(cornerRadius: 7).strokeBorder(.primary)
                                    }
                                }
                                .matchedGeometryEffect(id: "selection", in: indicator)
                        } else if hovered == item {
                            RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.06))
                        }
                    }
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { inside in
                    if inside { hovered = item }
                    else if hovered == item { hovered = nil }
                }
            }
        }
        .padding(3)
        .frame(width: width)
        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection)
        .focusable(interactions: .edit)
        .focused($isFocused)
        .focusEffectDisabled()
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .onKeyPress(.leftArrow) { move(direction == .leftToRight ? -1 : 1) }
        .onKeyPress(.rightArrow) { move(direction == .leftToRight ? 1 : -1) }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(items, id: \.self) { item in Text(title(item)).tag(item) }
            }
            .compatibleTabPickerStyle()
        }
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        guard let index = items.firstIndex(of: selection) else { return .ignored }
        if items.indices.contains(index + offset) { selection = items[index + offset] }
        return .handled
    }
}
