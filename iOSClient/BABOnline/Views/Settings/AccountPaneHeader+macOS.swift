#if os(macOS)
import SwiftUI

/// Settings > Account's header on the Mac: my picture and name (`profile.hero`, an image dropped
/// on it uploads), with standard buttons Choose Photo… (a file panel) and Choose Avatar… (the
/// native picker sheet, AvatarPickerMacSheet), then the picture change's progress or outcome.
///
/// Its own view, not a property of AccountPane (2026-12-06; owner: "Upload photo doesn't seem to
/// work in the macOS client"): the file panel's request (`importOwnPicture`) is set by
/// OwnProfileHost's OwnPictureImporter on AccountPane's Form, and an `@Environment` property of
/// AccountPane reads the environment above that Form, where it is nil, so the button's
/// `importOwnPicture?.open()` did nothing. Here, inside the Form, it reads the request.
/// `MacAccountPaneTests.testTheFilePanelsRequestIsReadBelowItsModifier` keeps it so.
struct AccountPaneHeader: View {
    @Binding var showsAvatarPicker: Bool

    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var socketService: SocketService
    @EnvironmentObject var profileState: ProfileState
    /// Choose Photo's file panel (OwnProfileHost's OwnPictureImporter, on the Form above).
    @Environment(\.importOwnPicture) private var importOwnPicture

    var body: some View {
        Section {
            HStack(spacing: Theme.Space.s4) {
                hero
                Spacer(minLength: Theme.Space.s2)
                // one column of equal-width buttons (each fills the widest one's width)
                VStack(alignment: .trailing, spacing: Theme.Space.s2) {
                    photoButton
                    Button { showsAvatarPicker = true } label: {
                        Text(AccountPaneCopy.chooseAvatar).frame(maxWidth: .infinity)
                    }
                    .disabled(!canChangePicture)
                    .accessibilityIdentifier("profile.chooseAvatar")
                }
                .fixedSize()
            }
            .padding(.vertical, Theme.Space.s1)
            if profileState.pictureBusy {
                HStack(spacing: Theme.Space.s2) {
                    ProgressView().controlSize(.small)
                    Text(AccountPaneCopy.saving)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile.pictureBusy")
            } else if let notice = profileState.pictureNotice {
                Label {
                    Text(notice.message)
                } icon: {
                    Image(systemName: notice.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(notice.success ? Color.green : Color.red)
                }
                .foregroundStyle(notice.success ? Color.secondary : Color.red)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(notice.message)
                .accessibilityIdentifier("profile.pictureNotice")
            }
        }
    }

    /// The picture and name, one element (`profile.hero`); the buttons stay outside it.
    private var hero: some View {
        HStack(spacing: Theme.Space.s3) {
            ProfileAvatarView(pictureKey: isMine ? profileState.ownPictureKey : nil,
                              uploaded: isMine ? profileState.ownUploaded : nil,
                              placeholder: String(authState.username.prefix(1)).uppercased())
                .frame(width: AccountPaneLayout.pictureSize, height: AccountPaneLayout.pictureSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Signed in as")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(authState.username)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Your profile picture is what other players see")
        .accessibilityIdentifier("profile.hero")
        // an image dropped on the picture uploads as Choose Photo's (OwnPictureImport+macOS)
        .modifier(OwnPictureDrop(enabled: canChangePicture))
        .help("Drop an image here to make it your picture")
    }

    /// Choose Photo: the file panel (DEBUG `-uiPickPhoto`: the sample, through the same crop
    /// and send, for the tests that are not about the panel).
    @ViewBuilder
    private var photoButton: some View {
        #if DEBUG
        if UIFixture.picksSamplePhoto {
            Button { profileState.upload(imageData: UIFixture.samplePhotoData()) } label: {
                Text(AccountPaneCopy.choosePhoto).frame(maxWidth: .infinity)
            }
                .disabled(!canChangePicture)
                .accessibilityIdentifier("profile.uploadPhoto")
        } else {
            panelButton
        }
        #else
        panelButton
        #endif
    }

    private var panelButton: some View {
        Button { importOwnPicture?.open() } label: {
            Text(AccountPaneCopy.choosePhoto).frame(maxWidth: .infinity)
        }
            .disabled(!canChangePicture || importOwnPicture == nil)
            .help(AccountPaneCopy.choosePhotoHelp)
            .accessibilityIdentifier("profile.uploadPhoto")
    }

    /// A picture change needs the connection (fixture mode has none and answers by itself).
    private var canChangePicture: Bool {
        #if DEBUG
        if UIFixture.isActive { return !profileState.pictureBusy }
        #endif
        return !profileState.pictureBusy && socketService.isConnected
    }

    private var isMine: Bool { profileState.ownUsername == authState.username }
}
#endif
