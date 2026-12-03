import SwiftUI

extension Text {
    /// Latin line heights whatever the device's preferred languages. With a tall script in
    /// that list (Thai, Vietnamese, Arabic, Hindi, ...) TextKit gives every line the tall
    /// script's height: a caption line 17.3 pt instead of 14.3 on an iPhone, which pushed the
    /// score bar past its 84 pt cap, the HSI badge out of its 20 pt slot and the presence
    /// banner off its iPad spot (measured 2026-12-02 with `-AppleLanguages (en,th)`).
    ///
    /// Only for a fixed-size chrome whose text is the app's own English or ASCII names
    /// (usernames are ASCII), never free text such as chat. It must go on each `Text`: the
    /// View modifier on a stack or a Button does not reach the Texts inside it.
    func latinLines() -> Text {
        typesettingLanguage(.init(identifier: "en"))
    }
}
