#if os(macOS)
import SwiftUI
import AppKit

/// Choose Avatar on the Mac (2026-12-06; owner: "'Choose avatar' still has non-native macOS
/// design"): a plain Mac sheet in place of the iOS sheet's navigation bar, felt and xmark, as the
/// admin sheets (AdminResetLinkSheet+macOS, AdminSheets+macOS). A bold title and a line of
/// secondary text, the 82 stock pictures in a grid with the system's selection highlight, then
/// Cancel (Escape, Cmd-.) and Choose, the default button (Return), at the bottom right. Fixed
/// width; no navigation bar or grouped list.
///
/// A click selects (the system highlight, the accent colour while the grid has focus, grey
/// otherwise), a double click chooses at once; the arrow keys move the selection (the grid takes
/// keyboard focus when the sheet opens, with the system focus ring) and Return chooses. The sheet
/// opens with my current stock picture selected and scrolled to (none with a custom picture), and
/// Choose stays off until another picture is selected. Choosing sends `updateProfilePic` through
/// `ProfileState.chooseStockPic`, as the iOS tap does, and closes; the Account pane shows the
/// outcome. Identifiers: the iOS sheet's `avatarPicker`, `avatarPicker.<n>` (selected = the
/// `isSelected` trait) and `avatarPicker.close` (Cancel), plus `avatarPicker.choose`.
struct AvatarPickerMacSheet: View {
    /// My stock picture when that is what shows (nil with a custom picture).
    let current: Int?

    @EnvironmentObject var profileState: ProfileState
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Int?
    @FocusState private var gridFocused: Bool

    init(current: Int?) {
        self.current = current
        _selection = State(initialValue: current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AvatarPickerMac.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("avatarPicker.title")
            Text(AvatarPickerMac.note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            grid
                .padding(.top, 14)

            HStack(spacing: 8) {
                Spacer(minLength: 16)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("avatarPicker.close")
                Button("Choose", action: choose)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!AvatarPickerMac.canChoose(selection, current: current))
                    .accessibilityIdentifier("avatarPicker.choose")
            }
            .padding(.top, 20)
        }
        .padding(20)
        .frame(width: AvatarPickerMac.width)
        .fixedSize(horizontal: false, vertical: true)
        // a container: an identifier on a plain stack would replace its buttons' own
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("avatarPicker")
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(AvatarPickerMac.cell), spacing: AvatarPickerMac.spacing),
                                         count: AvatarPickerMac.columns),
                          spacing: AvatarPickerMac.spacing) {
                    ForEach(1...ProfilePicture.stockCount, id: \.self) { n in
                        cell(n).id(n)
                    }
                }
                .padding(AvatarPickerMac.inset)
            }
            .frame(height: AvatarPickerMac.gridHeight)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            .focusable()
            .focused($gridFocused)
            .onMoveCommand { direction in
                let next = AvatarPickerMac.moved(selection, direction.step)
                selection = next
                withAnimation(nil) { proxy.scrollTo(next) }
            }
            .onAppear {
                gridFocused = true
                // after the grid's first layout (a lazy grid knows no offscreen cell before it)
                DispatchQueue.main.async { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
        }
    }

    private func cell(_ n: Int) -> some View {
        let selected = n == selection
        return Button {
            selection = n
            gridFocused = true
        } label: {
            ProfileAvatarView(pictureKey: String(n), placeholder: String(n))
                .frame(width: AvatarPickerMac.picture, height: AvatarPickerMac.picture)
                .frame(width: AvatarPickerMac.cell, height: AvatarPickerMac.cell)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(selected ? AvatarPickerMac.highlight(focused: gridFocused) : Color.clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // a double click chooses (its first click has selected)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            selection = n
            choose()
        })
        .help(n == current ? AvatarPickerMac.currentHelp : "")
        .accessibilityLabel("Avatar \(n)")
        .accessibilityValue(n == current ? AvatarPickerMac.currentValue : "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("avatarPicker.\(n)")
    }

    private func choose() {
        guard let selection, AvatarPickerMac.canChoose(selection, current: current) else { return }
        profileState.chooseStockPic(selection)
        dismiss()
    }
}

/// The Mac picker's words, sizes and keyboard rule (pure, tested in MacAvatarPickerTests).
enum AvatarPickerMac {
    static let title = "Choose Avatar"
    static let note = "Other players see this picture beside your name."
    static let currentHelp = "Your current picture"
    static let currentValue = "Current picture"

    static let columns = 7
    static let picture: CGFloat = 52
    static let cell: CGFloat = 64
    static let spacing: CGFloat = 8
    static let inset: CGFloat = 10
    /// Four and a half rows: the half row says the grid scrolls.
    static let gridHeight: CGFloat = inset + 4.5 * (cell + spacing)
    /// The grid's width plus the sheet's 20 pt margins.
    static let width: CGFloat = CGFloat(columns) * cell + CGFloat(columns - 1) * spacing + 2 * inset + 40

    /// The system's selection colours: the accent while the grid has focus, grey otherwise.
    static func highlight(focused: Bool) -> Color {
        Color(nsColor: focused ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
    }

    /// Choose needs a selection that is not already my picture.
    static func canChoose(_ selection: Int?, current: Int?) -> Bool {
        guard let selection else { return false }
        return selection != current && (1...ProfilePicture.stockCount).contains(selection)
    }

    enum Step: Equatable { case left, right, up, down }

    /// The selection after an arrow key: along the row, or a row up or down where there is one;
    /// with nothing selected, the first picture.
    static func moved(_ from: Int?, _ step: Step?, count: Int = ProfilePicture.stockCount) -> Int {
        guard let from, (1...count).contains(from) else { return 1 }
        switch step {
        case .left: return max(1, from - 1)
        case .right: return min(count, from + 1)
        case .up: return from - columns >= 1 ? from - columns : from
        case .down: return from + columns <= count ? from + columns : from
        case nil: return from
        }
    }
}

private extension MoveCommandDirection {
    var step: AvatarPickerMac.Step? {
        switch self {
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        @unknown default: return nil
        }
    }
}
#endif
