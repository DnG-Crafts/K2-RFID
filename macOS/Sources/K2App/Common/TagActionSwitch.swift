import SwiftUI

/// Which side of the tag switch is selected.
enum TagAction: String, CaseIterable, Identifiable, Hashable {
    case read
    case write

    var id: String { rawValue }
    var title: String { self == .read ? "Read" : "Write" }
    var symbol: String { self == .read ? "tray.and.arrow.down" : "tray.and.arrow.up" }
}

/// A two-position sliding switch that selects — and performs — the tag action.
///
/// The Windows app used a pair of buttons plus its own custom `SwitchCheckBox` elsewhere; this
/// merges the two ideas into one control, which is what the user asked for. The thumb physically
/// slides between sides so the current mode is legible at a glance rather than inferred from
/// which button looks emphasised.
///
/// Safety: sliding to **Write** never writes. It runs the same `prepareWrite` path the button did,
/// which opens the confirmation sheet — a slide is far too easy a gesture to let it commit bytes
/// to a tag (DECISIONS D-006).
struct TagActionSwitch: View {
    @Binding var selection: TagAction
    var canRead: Bool
    var canWrite: Bool
    var onSelect: (TagAction) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var thumb

    private let height: CGFloat = 30
    private let segmentWidth: CGFloat = 92

    private func isAvailable(_ action: TagAction) -> Bool {
        action == .read ? canRead : canWrite
    }

    /// The whole control is dead only when neither side can act.
    private var anyAvailable: Bool { canRead || canWrite }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TagAction.allCases) { action in
                segment(action)
            }
        }
        .padding(3)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.surfaceRecessed)
                .overlay(Capsule(style: .continuous).strokeBorder(Theme.separator, lineWidth: Theme.hairline))
        )
        .opacity(anyAvailable ? 1 : 0.5)
        .animation(.snappy(duration: 0.22), value: selection)
        // One accessibility element, not two buttons: VoiceOver should hear a switch with a
        // value, and be able to flick between sides.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tag action")
        .accessibilityValue(selection.title)
        .accessibilityHint(anyAvailable
                           ? "Slide to read the tag, or to prepare a write"
                           : "Place a supported tag on the reader first")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            let next: TagAction = direction == .increment ? .write : .read
            guard next != selection, isAvailable(next) else { return }
            choose(next)
        }
        // Arrow keys move the switch when it has focus.
        .onMoveCommand { direction in
            switch direction {
            case .left where selection != .read && canRead: choose(.read)
            case .right where selection != .write && canWrite: choose(.write)
            default: break
            }
        }
        .focusable(anyAvailable)
    }

    private func segment(_ action: TagAction) -> some View {
        let selected = selection == action
        let available = isAvailable(action)

        return Button {
            choose(action)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: action.symbol)
                    .imageScale(.small)
                Text(action.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
            }
            .frame(width: segmentWidth, height: height)
            .foregroundStyle(foreground(selected: selected, available: available))
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(action == .write ? Theme.accent : Theme.surface)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        // The thumb is one view moved between sides, so it slides rather
                        // than cross-fading.
                        .matchedGeometryEffect(id: "thumb", in: thumb)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .help(help(for: action, available: available))
    }

    private func foreground(selected: Bool, available: Bool) -> Color {
        guard available else { return Theme.tertiaryLabel }
        if selected { return selection == .write ? .white : Theme.label }
        return Theme.secondaryLabel
    }

    private func help(for action: TagAction, available: Bool) -> String {
        guard available else { return "Place a supported tag on the reader first" }
        return action == .read
            ? "Read the spool record from the tag (⌘R)"
            : "Review and confirm a write to the tag (⇧⌘W)"
    }

    private func choose(_ action: TagAction) {
        selection = action
        onSelect(action)
    }
}
