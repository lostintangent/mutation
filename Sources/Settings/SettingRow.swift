import AppKit
import SwiftUI

/// A setting's row, in the list under the gear and in the palette: its symbol, its name and its value. A choice shows
/// the one in use and a chevron, a switch shows the system's mini switch, Font Size sits between − and +, and the
/// hotkey shows a field that records the next hotkey typed. In the palette the symbol is medium and the name regular,
/// as the palette's other rows are.
struct SettingRow: View {
    let setting: Setting
    /// The name, which the palette draws with the letters typed in bold.
    var title: AttributedString?
    var inPalette = false
    /// Whether the row is the list's selected row, whose fill its value reads on.
    var isSelected = false
    // The row reads its value in these, so a change to it, from this row or anywhere else, draws the row again.
    var settings = TerminalSettings()

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: setting.symbol)
                .font(.system(size: 13, weight: inPalette ? .medium : .regular))
                .frame(width: 16, height: 16)
                .foregroundStyle(.secondary)
            Text(title ?? AttributedString(setting.title))
                .font(.system(size: 13, weight: inPalette ? .regular : .medium))
                .lineLimit(1)
                .layoutPriority(1)
            // In the list the stack's spacing on each side is gap enough, which leaves the longest title its room.
            Spacer(minLength: inPalette ? 12 : 0)
            value
        }
        .help(setting.tooltip.map { Text($0) } ?? Text(verbatim: ""))
    }

    @ViewBuilder private var value: some View {
        switch setting.control {
        case .choice:
            HStack(spacing: 6) {
                Text(setting.value(in: settings))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.glassSecondary(onFill: isSelected))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        case .toggle(let saved):
            Toggle(setting.title, isOn: .constant(settings[keyPath: saved]))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .allowsHitTesting(false)
        case .size:
            HStack(spacing: 6) {
                step("minus", by: -1)
                Text(setting.value(in: settings))
                    .monospacedDigit()
                    .foregroundStyle(.glassSecondary(onFill: isSelected))
                    .frame(minWidth: 18)
                step("plus", by: 1)
            }
        case .hotkey:
            HotkeyField(text: setting.value(in: settings))
        }
    }

    private func step(_ symbol: String, by points: Double) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(.primary.opacity(0.10), in: Circle())
            .contentShape(Circle())
            .onTapGesture { Setting.stepFontSize(by: points) }
    }
}

/// The hotkey's value in a field, in an accent ring while it records.
private struct HotkeyField: View {
    let text: String

    var body: some View {
        let isRecording = HotkeyListener.shared.isRecording
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isRecording ? AnyShapeStyle(.primary) : AnyShapeStyle(.glassSecondary(onFill: true)))
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background {
                if isRecording {
                    shape.fill(Color.accentColor.opacity(0.18))
                        .overlay(shape.stroke(Color.accentColor.opacity(0.75), lineWidth: 3).padding(-1.5))
                } else {
                    shape.fill(.primary.opacity(0.10))
                }
            }
            // Recording ends with the row, so the hotkey works again once the list or the palette closes.
            .onDisappear { HotkeyListener.shared.stopRecording() }
    }
}

extension View {
    /// Reads a setting's row to VoiceOver as one element, its name and its value, which a switch reads as on or off and
    /// Font Size steps as an adjustable value.
    func accessibility(of setting: Setting) -> some View {
        modifier(SettingAccessibility(setting: setting))
    }
}

private struct SettingAccessibility: ViewModifier {
    let setting: Setting
    // VoiceOver reads the value in these, so it hears a change as the row draws it.
    var settings = TerminalSettings()

    func body(content: Content) -> some View {
        let element = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(setting.title)
            .accessibilityValue(setting.value(in: settings))
        switch setting.control {
        case .toggle: element.accessibilityAddTraits(.isToggle)
        case .size:
            element.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: Setting.stepFontSize(by: 1)
                case .decrement: Setting.stepFontSize(by: -1)
                @unknown default: break
                }
            }
        case .choice, .hotkey: element
        }
    }
}
