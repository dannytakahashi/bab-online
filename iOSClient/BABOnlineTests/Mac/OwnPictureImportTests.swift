#if os(macOS)
import XCTest
import UniformTypeIdentifiers
@testable import BAB_Online

/// My picture from a file on the Mac (plan §3.7; Views/Settings/OwnPictureImport+macOS.swift):
/// the file panel's read and a drop's bytes (image data first, else the image file a file URL
/// names), and a failed read reaching the Account tab's notice. Bytes only: decoding and the
/// crop are the iOS photo picker's path (ProfilePicture), tested there.
@MainActor
final class OwnPictureImportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("own-picture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    func testTheFilePanelsURLGivesItsBytes() async throws {
        let url = try file("me.png")
        let read = await OwnPictureFile.read(url)
        XCTAssertEqual(read, bytes)
        let missing = await OwnPictureFile.read(folder.appendingPathComponent("gone.png"))
        XCTAssertNil(missing, "an unreadable file is nil (the notice says the upload failed)")
    }

    func testADropOfImageDataGivesThatData() async {
        let provider = NSItemProvider(item: bytes as NSData, typeIdentifier: UTType.png.identifier)
        let loaded = await OwnPictureFile.load(provider)
        XCTAssertEqual(loaded, bytes)
    }

    /// Finder's drag offers only a file URL: the file's bytes, for an image extension in any case.
    func testADropOfAnImageFileURLGivesTheFilesBytes() async throws {
        for name in ["me.png", "me.PNG", "me.heic", "me.jpeg"] {
            let url = try file(name)
            let provider = NSItemProvider(object: url as NSURL)
            XCTAssertFalse(provider.hasItemConformingToTypeIdentifier(UTType.image.identifier), "\(name): a URL only")
            let loaded = await OwnPictureFile.load(provider)
            XCTAssertEqual(loaded, bytes, name)
        }
    }

    func testADropOfAFileThatIsNoImageGivesNothing() async throws {
        for name in ["notes.txt", "noextension"] {
            let url = try file(name)
            let loaded = await OwnPictureFile.load(NSItemProvider(object: url as NSURL))
            XCTAssertNil(loaded, name)
        }
    }

    func testUnreadableBytesSayTheUploadFailed() async {
        let profile = ProfileState()
        await OwnProfileHost.upload(nil, to: profile)
        XCTAssertEqual(profile.pictureNotice?.success, false)
        XCTAssertEqual(profile.pictureNotice?.message, ProfilePicture.Failure.unreadable.message)
    }

    func testTheDropTakesFilesAndImages() {
        XCTAssertEqual(OwnPictureFile.dropTypes, [.fileURL, .image])
    }
}
#endif
