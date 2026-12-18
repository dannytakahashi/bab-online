#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

// My picture from a file on the Mac (plan §3.7, Account): Upload Photo opens a file panel for an
// image (`.fileImporter`; the sandbox's user-selected read-only access), and an image file or
// image data dropped on the hero (the avatar and my name) uploads the same way. Both go through
// OwnProfileHost.upload, the iOS photo picker's path (decode, crop, encode, send).

/// Upload Photo's request for the file panel (a class: one per Account list, compared by
/// identity in the environment).
@MainActor
final class OwnPictureImportRequest: ObservableObject {
    @Published var showsImporter = false

    func open() { showsImporter = true }
}

extension EnvironmentValues {
    /// Opens Upload Photo's file panel (set by OwnProfileHost on the Account list).
    @Entry var importOwnPicture: OwnPictureImportRequest? = nil
}

/// The file panel, on the Account list (OwnProfileHost), so a row scrolled away keeps it.
struct OwnPictureImporter: ViewModifier {
    @EnvironmentObject var profileState: ProfileState
    @StateObject private var request = OwnPictureImportRequest()

    func body(content: Content) -> some View {
        content
            .environment(\.importOwnPicture, request)
            .fileImporter(isPresented: $request.showsImporter, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else {
                    // a cancel is no failure; a panel error is
                    if case .failure = result { profileState.uploadFailed() }
                    return
                }
                Task { @MainActor in
                    await OwnProfileHost.upload(await OwnPictureFile.read(url), to: profileState)
                }
            }
    }
}

/// An image dropped on the hero: a file URL (Finder) or image data (a browser, Photos).
struct OwnPictureDrop: ViewModifier {
    let enabled: Bool
    @EnvironmentObject var profileState: ProfileState
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Space.s2)
                    // the system accent, as the rest of the Settings window (no felt green here)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .opacity(targeted && enabled ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onDrop(of: OwnPictureFile.dropTypes, isTargeted: $targeted) { providers in
                guard enabled, let provider = providers.first else { return false }
                Task { @MainActor in
                    await OwnProfileHost.upload(await OwnPictureFile.load(provider), to: profileState)
                }
                return true
            }
    }
}

/// Reading an imported or dropped image's bytes, off the main thread.
enum OwnPictureFile {
    static let dropTypes: [UTType] = [.fileURL, .image]

    /// The file's bytes (a file panel's URL is security scoped in the sandbox).
    static func read(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try? Data(contentsOf: url)
        }.value
    }

    /// A dropped item's image bytes: its image data, else the image file it names.
    static func load(_ provider: NSItemProvider) async -> Data? {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            if let data = await data(provider, type: .image) { return data }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
              let raw = await data(provider, type: .fileURL),
              let url = URL(dataRepresentation: raw, relativeTo: nil),
              (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false) else { return nil }
        return await read(url)
    }

    private static func data(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in done.resume(returning: data) }
        }
    }
}
#endif
