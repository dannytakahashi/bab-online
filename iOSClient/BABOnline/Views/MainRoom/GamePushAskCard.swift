import SwiftUI

/// The main room's one-time question about game notifications (`GamePushAsk`): at the top of the
/// game list, above the lobbies or the empty room. iOS: a card in the room's colours, its two
/// buttons in the Same room hint's look; the Mac: a native bar with system buttons, a divider
/// under it. Turn On asks the system (the Settings switch's path); Not Now hides it for good.
struct GamePushAskCard: View {
    @ObservedObject var ask: GamePushAsk

    var body: some View {
        #if os(macOS)
        HStack(spacing: Theme.Space.s3) {
            Image(systemName: "bell.badge")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(GamePushAskCopy.title)
                    .font(.headline)
                Text(GamePushAskCopy.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(GamePushAskCopy.spoken)
            .accessibilityIdentifier("mainRoom.pushAsk.text")
            Spacer(minLength: Theme.Space.s3)
            Button(GamePushAskCopy.notNow) { ask.notNow() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("mainRoom.pushAsk.notNow")
            Button(GamePushAskCopy.turnOn) { Task { @MainActor in await ask.turnOn() } }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("mainRoom.pushAsk.turnOn")
        }
        .padding(.horizontal, Theme.Space.s4)
        .padding(.vertical, Theme.Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mainRoom.pushAsk")
        #else
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            HStack(alignment: .top, spacing: Theme.Space.s3) {
                Image(systemName: "bell.badge.fill")
                    .font(.title3)
                    .foregroundColor(Theme.gold)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.s1) {
                    Text(GamePushAskCopy.title)
                        .font(.callout.bold())
                        .foregroundColor(Theme.textPrimary)
                    Text(GamePushAskCopy.detail)
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(GamePushAskCopy.spoken)
                .accessibilityIdentifier("mainRoom.pushAsk.text")
            }
            HStack(spacing: Theme.Space.s2) {
                Spacer(minLength: 0)
                button(GamePushAskCopy.notNow, primary: false) { ask.notNow() }
                    .accessibilityIdentifier("mainRoom.pushAsk.notNow")
                button(GamePushAskCopy.turnOn, primary: true) { Task { @MainActor in await ask.turnOn() } }
                    .accessibilityIdentifier("mainRoom.pushAsk.turnOn")
            }
        }
        .padding(.horizontal, Theme.Space.s4)
        .padding(.vertical, Theme.Space.s3)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.gold.opacity(0.6), lineWidth: 1))
        .padding(.horizontal, Theme.Space.s3)
        .padding(.vertical, Theme.Space.s3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mainRoom.pushAsk")
        #endif
    }

    #if os(iOS)
    private func button(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(primary ? .bold : .regular))
                .padding(.horizontal, Theme.Space.s2)
                .frame(minHeight: Theme.hitTarget)
        }
        .buttonStyle(.bordered)
        .tint(primary ? Theme.gold : Theme.textSecondary)
    }
    #endif
}
