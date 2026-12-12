import SwiftUI

/// The pill under my own seat while a bot plays it (GameContainerView's bottom pill slot, which
/// TableLayout keeps clear of my hand, my seat's row and the bid band: `TableChrome.bottomBar`):
/// "A bot is playing for you." and the "Take back control" button (State/Table/TakeBack.swift).
/// On one line where it fits, else the button under the line (large text, a narrow pane). The
/// button is the app's primary button on iOS (a 44 pt tap target inside the pill) and the
/// system's prominent push button on the Mac; while its tap waits it is disabled with a spinner
/// (`held`: a paused table holds it to the resume, which VoiceOver hears as the button's value).
/// `showsButton` false (under the results): the line alone.
struct TakeBackPill: View {
    let showsButton: Bool
    let waiting: Bool
    var held = false
    let action: () -> Void

    var body: some View {
        Group {
            if showsButton {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.s3) { caption; button }
                    VStack(spacing: Theme.Space.s1) { caption; button }
                }
                .padding(.vertical, Self.verticalPadding)
            } else {
                caption.padding(.vertical, Theme.Space.s2)
            }
        }
        .padding(.horizontal, Theme.Space.s4)
        .background(Theme.surface.opacity(0.95))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.success, lineWidth: 1))
        .cornerRadius(Theme.Radius.md)
        // the pill is fixed-size chrome over the felt: its words stop growing at xxxLarge
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("takeBack.pill")
    }

    /// iOS: the button's 44 pt target fills the pill's height; the Mac's push button is shorter.
    private static var verticalPadding: CGFloat {
        #if os(macOS)
        return Theme.Space.s2
        #else
        return Theme.Space.s1
        #endif
    }

    /// VoiceOver's value while the tap waits (none otherwise).
    private var waitingValue: String {
        guard waiting else { return "" }
        return held ? TakeBackRules.heldValue : TakeBackRules.waitingValue
    }

    private var caption: some View {
        Text(TakeBackRules.caption).latinLines()
            .font(.caption.bold())
            .foregroundColor(Theme.success)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
    }

    @ViewBuilder
    private var button: some View {
        #if os(macOS)
        // the system's own push button (Mac must look native); Tab reaches it with keyboard
        // navigation on, and Game > Take Back Control is the menu's way (BABCommands)
        HStack(spacing: Theme.Space.s2) {
            ProgressView()
                .controlSize(.small)
                .opacity(waiting ? 1 : 0)
                .accessibilityHidden(true)
            Button(action: action) {
                Text(TakeBackRules.buttonTitle).latinLines()
            }
            .buttonStyle(.borderedProminent)
            .disabled(waiting)
            .accessibilityIdentifier("takeBack")
            .accessibilityValue(waitingValue)
        }
        #else
        Button(action: action) {
            Text(TakeBackRules.buttonTitle).latinLines()
                .font(.caption.bold())
                .lineLimit(1)
                // the words keep their room while the spinner shows (the button keeps its size)
                .opacity(waiting ? 0 : 1)
                .overlay {
                    if waiting {
                        ProgressView()
                            .tint(Theme.buttonDisabledForeground)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundColor(waiting ? Theme.buttonDisabledForeground : Theme.buttonForeground)
                .padding(.horizontal, Theme.Space.s3)
                .padding(.vertical, Theme.Space.s2)
                .background(waiting ? Theme.buttonDisabled : Theme.buttonBackground)
                .clipShape(Capsule())
                .frame(minHeight: Theme.hitTarget)
                .contentShape(Rectangle())
        }
        .bareButtonStyle()
        .disabled(waiting)
        .accessibilityIdentifier("takeBack")
        .accessibilityLabel(TakeBackRules.buttonTitle)
        .accessibilityValue(waitingValue)
        .accessibilityShowsLargeContentViewer()
        #endif
    }
}
