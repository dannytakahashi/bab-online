/**
 * scripts/check-apple-platform.js: no UIKit or AppKit in a shared Swift file of the Apple app,
 * and no iOS-only API in code macOS compiles (iOSClient/CLAUDE.md, "iOS project": the platform
 * rules). The checkout passes (the app and both test folders), and the rule's cases hold.
 */

const fs = require('fs');
const os = require('os');
const path = require('path');
const { checkSource, checkApp, checkTests, onMacOS, onPlatform, stripCommentsAndStrings } = require('../../scripts/check-apple-platform');

describe('Apple platform rule', () => {
    test('the checkout has no UIKit or AppKit outside its platform files', () => {
        expect(checkApp()).toEqual([]);
    });

    test('the unit and UI tests have no iOS-only API in code macOS compiles', () => {
        expect(checkTests()).toEqual([]);
    });

    test('UIKit and UIApplication only in a whole-file #if os(iOS) file', () => {
        expect(checkSource('Views/Foo.swift', 'import SwiftUI\nimport UIKit\n')).toEqual([
            { line: 2, what: 'import UIKit', os: 'iOS' },
        ]);
        expect(checkSource('State/Foo.swift', 'let s = UIApplication.shared\n')).toEqual([
            { line: 1, what: 'UIApplication', os: 'iOS' },
        ]);
        expect(checkSource('Views/Foo+iOS.swift', '// iOS only\n\n#if os(iOS)\nimport UIKit\nlet s = UIApplication.shared\n#endif\n')).toEqual([]);
        // an in-file block is not a whole-file iOS file
        expect(checkSource('Views/Foo.swift', 'import SwiftUI\n#if os(iOS)\nimport UIKit\n#endif\n')).toHaveLength(1);
        // a macOS file may not use UIKit either
        expect(checkSource('Views/Foo+macOS.swift', '#if os(macOS)\nimport UIKit\n#endif\n')).toHaveLength(1);
    });

    test('AppKit and NSApp only in a whole-file #if os(macOS) file', () => {
        expect(checkSource('App/Foo.swift', 'import AppKit\nlet w = NSApp.keyWindow\n')).toEqual([
            { line: 1, what: 'import AppKit', os: 'macOS' },
            { line: 2, what: 'NSApp', os: 'macOS' },
        ]);
        expect(checkSource('App/Foo+macOS.swift', '#if os(macOS)\nimport AppKit\nlet w = NSApp.keyWindow\n#endif\n')).toEqual([]);
        expect(checkSource('App/Foo.swift', 'let a = NSApplication.shared\n')).toEqual([
            { line: 1, what: 'NSApplication', os: 'macOS' },
        ]);
        expect(checkSource('App/Foo.swift', 'let a = NSApplicationMain\n')).toEqual([]);
    });

    test('a scoped import is an import of the module', () => {
        expect(checkSource('Views/Foo.swift', 'import class UIKit.UIImage\n')).toEqual([
            { line: 1, what: 'import UIKit', os: 'iOS' },
        ]);
        expect(checkSource('Views/Foo.swift', '@preconcurrency import struct AppKit.NSEdgeInsets\n')).toEqual([
            { line: 1, what: 'import AppKit', os: 'macOS' },
        ]);
    });

    test('Platform/ may hold both halves', () => {
        expect(checkSource('Platform/PlatformTypes.swift', 'import SwiftUI\n#if os(iOS)\nimport UIKit\n#endif\nlet w = NSApp\n')).toEqual([]);
    });

    test('comments, strings and longer names are not uses', () => {
        const source = [
            'import SwiftUI',
            '/// Set from UIApplication\'s notifications (not import UIKit)',
            '/* NSApp.keyWindow /* nested */ import AppKit */',
            'let s = "UIApplication.shared"',
            'let t = """',
            'import UIKit',
            '"""',
            'let n = myUIApplication',
        ].join('\n');
        expect(checkSource('BABOnlineApp.swift', source)).toEqual([]);
    });

    describe('iOS-only API outside a branch that excludes macOS', () => {
        const flagged = (source, rel = 'Views/Foo.swift', options) => checkSource(rel, source, options).map((p) => p.what);

        test.each([
            ['textInputAutocapitalization', '.textInputAutocapitalization(.never)'],
            ['navigationBarDrawer', '.searchable(text: $t, placement: .navigationBarDrawer(displayMode: .always))'],
            ['navigationBarTitleDisplayMode', '.navigationBarTitleDisplayMode(.inline)'],
            ['topBarLeading', 'ToolbarItem(placement: .topBarLeading) { b }'],
            ['topBarTrailing', 'ToolbarItem(placement: .topBarTrailing) { b }'],
            ['navigationBarLeading', 'ToolbarItem(placement: .navigationBarLeading) { b }'],
            ['navigationBarTrailing', 'ToolbarItem(placement: .navigationBarTrailing) { b }'],
            ['keyboardType', '.keyboardType(.numberPad)'],
            ['fullScreenCover', '.fullScreenCover(isPresented: $p) { v }'],
            ['insetGrouped', '.listStyle(.insetGrouped)'],
            ['insetGrouped', '.listStyle(InsetGroupedListStyle())'],
            ['statusBarHidden', '.statusBarHidden()'],
            ['UIColor', 'let c = UIColor.red'],
            ['UIImage', 'let i: UIImage? = nil'],
            ['UIFont', 'let f = UIFont.systemFont(ofSize: 12)'],
            ['UIScreen', 'let s = UIScreen.main.scale'],
            ['UIDevice', 'let pad = UIDevice.current.userInterfaceIdiom == .pad'],
            ['AVAudioSession', 'let s = AVAudioSession.sharedInstance()'],
            ['RTCAudioSession', 'let s = RTCAudioSession.sharedInstance()'],
            ['XCUIDevice.shared.orientation', 'XCUIDevice.shared.orientation = .landscapeLeft'],
        ])('%s: %s', (what, line) => {
            expect(checkSource('Views/Foo.swift', `import SwiftUI\n${line}\n`)).toEqual([
                { line: 2, what, os: 'iOS', block: true },
            ]);
        });

        test('longer names, comments and strings are not uses', () => {
            expect(flagged('let a = UIcolorish()\nlet b = myUIImage\n// UIColor\nlet s = "UIDevice.current"\nlet u: UInt8 = 0\nlet id = UUID()\n')).toEqual([]);
        });

        test('Platform/ may hold them in the app', () => {
            expect(flagged('import SwiftUI\nlet c = UIColor.red\n.textInputAutocapitalization(.never)\n', 'Platform/View+Platform.swift')).toEqual([]);
        });

        test('a whole-file or in-file #if os(iOS) block is skipped, and only that block', () => {
            expect(flagged('#if os(iOS)\nimport UIKit\nlet c = UIColor.red\n#endif\n', 'Views/Foo+iOS.swift')).toEqual([]);
            const source = [
                'import SwiftUI',
                'let a = 1',
                '#if os(iOS)',
                'let c = UIColor.red',
                '    .keyboardType(.numberPad)',
                '#endif',
                'let d = UIDevice.current',
            ].join('\n');
            expect(checkSource('Views/Foo.swift', source)).toEqual([{ line: 7, what: 'UIDevice', os: 'iOS', block: true }]);
        });

        test('#else and #elseif branches: only those that exclude macOS are skipped', () => {
            // the #else of os(iOS) is the macOS branch
            expect(checkSource('Views/Foo.swift', '#if os(iOS)\nlet a = UIColor.red\n#else\nlet b = UIColor.red\n#endif\n').map((p) => p.line)).toEqual([4]);
            // the #else of os(macOS) is never macOS
            expect(flagged('#if os(macOS)\nlet a = NSColor.red\n#else\nlet b = UIColor.red\n#endif\n')).toEqual([]);
            // an #elseif os(iOS) after os(macOS), then an #else that macOS never reaches
            expect(flagged('#if os(macOS)\nlet a = 1\n#elseif os(iOS)\nlet b = UIColor.red\n#else\nlet c = UIImage()\n#endif\n')).toEqual([]);
            // an #elseif after another platform may hold on macOS
            expect(checkSource('Views/Foo.swift', '#if os(watchOS)\nlet a = UIColor.red\n#elseif DEBUG\nlet b = UIColor.red\n#else\nlet c = UIColor.red\n#endif\n').map((p) => p.line)).toEqual([4, 6]);
        });

        test('nesting: any enclosing branch that excludes macOS skips', () => {
            expect(flagged('#if DEBUG\n#if os(iOS)\nlet a = UIColor.red\n#endif\n#endif\n')).toEqual([]);
            expect(flagged('#if os(iOS)\n#if DEBUG\nlet a = UIColor.red\n#else\nlet b = UIImage()\n#endif\nlet c = UIFont()\n#endif\n')).toEqual([]);
            expect(checkSource('Views/Foo.swift', '#if DEBUG\nlet a = UIColor.red\n#if os(iOS)\nlet b = UIColor.red\n#endif\nlet c = UIColor.red\n#endif\n').map((p) => p.line)).toEqual([2, 6]);
        });

        test('compound conditions count only when they exclude macOS', () => {
            const inBlock = (cond) => flagged(`#if ${cond}\nlet a = UIColor.red\n#endif\n`);
            expect(inBlock('os(iOS) || os(visionOS)')).toEqual([]);
            expect(inBlock('!os(macOS)')).toEqual([]);
            expect(inBlock('os(iOS) && DEBUG')).toEqual([]);
            expect(inBlock('canImport(UIKit)')).toEqual([]);
            expect(inBlock('targetEnvironment(simulator)')).toEqual([]);
            expect(inBlock('os(iOS) || os(macOS)')).toEqual(['UIColor']);
            expect(inBlock('DEBUG')).toEqual(['UIColor']);
            expect(inBlock('!os(iOS)')).toEqual(['UIColor']);
            expect(inBlock('os(iOS) || DEBUG')).toEqual(['UIColor']);
            expect(inBlock('!(os(iOS) || os(visionOS))')).toEqual(['UIColor']);
        });

        test('onMacOS is three-valued', () => {
            expect(onMacOS(' os(macOS)')).toBe(true);
            expect(onMacOS(' os(iOS)')).toBe(false);
            expect(onMacOS(' DEBUG')).toBe(null);
            expect(onMacOS(' DEBUG && os(iOS)')).toBe(false);
            expect(onMacOS(' DEBUG || os(macOS)')).toBe(true);
            expect(onMacOS(' !(DEBUG)')).toBe(null);
            expect(onMacOS(' canImport(AppKit) && !targetEnvironment(macCatalyst)')).toBe(true);
            expect(onMacOS(' swift(>=5.9)')).toBe(null);
        });

        test('the whole-file rules still want a whole file: import UIKit in an in-file block is flagged', () => {
            expect(flagged('import SwiftUI\n#if os(iOS)\nimport UIKit\nlet c = UIColor.red\n#endif\n')).toEqual(['import UIKit']);
        });

        test('with no Platform/ exemption (the tests) Platform/ is checked', () => {
            expect(flagged('let c = UIColor.red\n', 'Platform/Foo.swift', { platformExempt: false })).toEqual(['UIColor']);
        });
    });

    describe('the review gaps (each case passed before and is flagged now)', () => {
        const flagged = (source, rel = 'Views/Foo.swift', options) => checkSource(rel, source, options).map((p) => p.what);
        const lines = (source, rel = 'Views/Foo.swift') => checkSource(rel, source).map((p) => `${p.line} ${p.what}`);

        test('1. code inside a string interpolation is read', () => {
            expect(flagged('let s = "scale \\(UIScreen.main.scale)"\n')).toEqual(['UIScreen']);
            // nested parentheses and a nested string inside the interpolation
            expect(flagged('let s = "a \\(f((1), "x)") + UIDevice.current.name) b"\n')).toEqual(['UIDevice']);
            expect(flagged('let s = "a \\(g("in \\(h(")")) UIColor") + 1) \\(UIColor.red)"\n')).toEqual(['UIColor']);
            // an interpolation's own string is still a string
            expect(flagged('let s = "\\(name("UIColor.red"))"\n')).toEqual([]);
            // whole-file rules read interpolations too
            expect(flagged('let s = "\\(UIApplication.shared.applicationState)"\n')).toEqual(['UIApplication']);
            // multi-line strings, the interpolation on a later line keeps its line number
            expect(lines('let t = """\n  first UIColor\n  second \\(UIImage(named: "x") == nil)\n  """\nlet u = 1\n')).toEqual(['3 UIImage']);
            // a line continuation inside a """ string keeps the line count
            expect(lines('let t = """\n  a \\\n  b\n  """\nlet c = UIColor.red\n')).toEqual(['5 UIColor']);
        });

        test('1. stripping keeps the length and the line breaks', () => {
            const src = 'let s = "a \\(f("b")) c"\nlet t = #"raw \\(x)"#\n';
            const out = stripCommentsAndStrings(src);
            expect(out).toHaveLength(src.length);
            expect(out.split('\n')).toHaveLength(src.split('\n').length);
            expect(out).toContain('f(');
            expect(out).not.toContain('raw');
        });

        test('2. raw strings: no escapes, the closing quote needs as many #', () => {
            // `\"` does not end a raw string... and `"` alone does not either: before, the
            // string ended at the first quote and the rest of the line was read as code
            expect(flagged('let s = #"say "UIColor" here"#\n')).toEqual([]);
            expect(flagged('let s = #"a \\" UIColor"#\n')).toEqual([]);
            // before: `\"` was read as an escape, so the string swallowed the code after it
            expect(flagged('let s = #"back\\"#; let c = UIColor.red\n')).toEqual(['UIColor']);
            expect(flagged('let s = ##"a "# UIColor "##; let d = UIDevice.current\n')).toEqual(['UIDevice']);
            // \( in a raw string is text, \#( is code
            expect(flagged('let s = #"\\(UIColor.red)"#\n')).toEqual([]);
            expect(flagged('let s = #"\\#(UIColor.red)"#\n')).toEqual(['UIColor']);
            expect(flagged('let s = ##"\\#(UIColor.red) \\##(UIImage())"##\n')).toEqual(['UIImage']);
            // raw multi-line strings
            expect(lines('let t = #"""\n  a """ UIColor\n  \\#(UIFont.systemFont(ofSize: 1))\n  """#\nlet d = UIDevice.current\n')).toEqual(['3 UIFont', '5 UIDevice']);
            // #if and other # keywords are code, not raw strings
            expect(flagged('#if DEBUG\nlet c = UIColor.red\n#endif\n')).toEqual(['UIColor']);
        });

        test.each([
            ['UIHostingController', 'let h = UIHostingController(rootView: v)'],
            ['UIWindow', 'let w: UIWindow? = nil'],
            ['UIWindowScene', 'let s = scene as? UIWindowScene'],
            ['UIView', 'let v = UIView()'],
            ['UIGraphicsImageRenderer', 'let r = UIGraphicsImageRenderer(size: s)'],
            ['UIAccessibility', 'UIAccessibility.post(notification: .announcement, argument: m)'],
            ['UIAlertController', 'let a = UIAlertController(title: t, message: m, preferredStyle: .alert)'],
            ['UITraitCollection', 'let t = UITraitCollection.current'],
            ['UIApplicationDelegateAdaptor', '@UIApplicationDelegateAdaptor(AppDelegate.self) var d'],
            ['UIViewRepresentable', 'struct V: UIViewRepresentable {}'],
            ['AVAudioSessionRouteChangeReasonKey', 'let k = AVAudioSessionRouteChangeReasonKey'],
            ['RTCAudioSessionConfiguration', 'let c = RTCAudioSessionConfiguration()'],
        ])('3. any UIKit name: %s', (what, line) => {
            expect(checkSource('Views/Foo.swift', `import SwiftUI\n${line}\n`)).toEqual([{ line: 2, what, os: 'iOS', block: true }]);
        });

        test('3. this project\'s own UI names, the module and UIApplication (a whole-file rule) are not UIKit uses', () => {
            expect(flagged('enum UIFixture {}\nextension UIFixture { static let a = 1 }\nlet f = UIFixture.a\n', 'Debug/UIFixture.swift')).toEqual([]);
            expect(flagged('#if canImport(UIKit)\nlet a = 1\n#endif\n')).toEqual([]);
            expect(flagged('let s = UIApplication.shared\n')).toEqual(['UIApplication']);
        });

        test('3. a scoped import of an iOS-only type of another module', () => {
            expect(checkSource('Views/Foo.swift', 'import class AVFAudio.AVAudioSession\n')).toEqual([
                { line: 1, what: 'AVAudioSession', os: 'iOS', block: true },
            ]);
            expect(flagged('#if os(iOS)\nimport class AVFAudio.AVAudioSession\n#endif\n')).toEqual([]);
            expect(flagged('import AVFAudio\nimport WebRTC\n')).toEqual([]);
        });

        test('4. XCUIDevice: split across lines, through a variable, the Home button', () => {
            // a UI test (the folder scan's options): the app's own `orientation` is not the simulator's
            const uiTest = (source) => checkSource('FooUITests.swift', source, { platformExempt: false }).map((p) => `${p.line} ${p.what}`);
            expect(uiTest('XCUIDevice.shared\n    .orientation = .landscapeLeft\n')).toEqual(['1 XCUIDevice', '2 orientation =']);
            expect(uiTest('let d = XCUIDevice.shared\nd.orientation = .portrait\n')).toEqual(['1 XCUIDevice', '2 orientation =']);
            expect(uiTest('func f(_ d: Any) { device(d).orientation = .portrait }\n')).toEqual(['1 orientation =']);
            expect(lines('let d = XCUIDevice.shared\nd.orientation = .portrait\n')).toEqual(['1 XCUIDevice']);
            expect(flagged('XCUIDevice.shared.press(.home)\n')).toEqual(['XCUIDevice']);
            expect(flagged('let b: XCUIDevice.Button = .home\n')).toEqual(['XCUIDevice']);
            // a comparison is not a turn, and Fixture's seams are fine
            expect(flagged('if pose.orientation == .portrait {}\nFixture.pressHome()\nFixture.setOrientation(.portrait)\n')).toEqual([]);
            // Fixture's iOS half may use it
            expect(flagged('#if os(iOS)\nextension Fixture {\n    static func pressHome() { XCUIDevice.shared.press(.home) }\n}\n#endif\n', 'FixtureSupport.swift')).toEqual([]);
        });

        test('5. code after a leading #if os(iOS) block, or in its #else, is checked by the whole-file rules', () => {
            expect(lines('#if os(iOS)\nimport UIKit\n#endif\nlet s = UIApplication.shared\n', 'Views/Foo+iOS.swift')).toEqual(['4 UIApplication']);
            expect(lines('#if os(iOS)\nlet a = 1\n#endif\nimport UIKit\n', 'Views/Foo+iOS.swift')).toEqual(['4 import UIKit']);
            expect(lines('#if os(iOS)\nlet a = 1\n#else\nlet s = UIApplication.shared\n#endif\n', 'Views/Foo+iOS.swift')).toEqual(['4 UIApplication']);
            expect(lines('#if os(macOS)\nimport AppKit\n#endif\nlet w = NSApp.keyWindow\n', 'App/Foo+macOS.swift')).toEqual(['4 NSApp']);
            // nested blocks inside the leading one stay whole-file
            expect(flagged('#if os(iOS)\n#if DEBUG\nlet s = UIApplication.shared\n#endif\nimport UIKit\n#endif\n', 'Views/Foo+iOS.swift')).toEqual([]);
        });

        test('onPlatform reads conditions for iOS too', () => {
            expect(onPlatform(' os(iOS)', 'iOS')).toBe(true);
            expect(onPlatform(' os(macOS)', 'iOS')).toBe(false);
            expect(onPlatform(' canImport(UIKit)', 'iOS')).toBe(true);
            expect(onPlatform(' targetEnvironment(simulator)', 'iOS')).toBe(null);
        });
    });

    test('the test folders are scanned: UIDevice, XCUIDevice orientation and UIKit, outside iOS blocks', () => {
        const root = fs.mkdtempSync(path.join(os.tmpdir(), 'apple-platform-'));
        try {
            const unit = path.join(root, 'BABOnlineTests');
            const ui = path.join(root, 'BABOnlineUITests');
            fs.mkdirSync(path.join(unit, 'Support'), { recursive: true });
            fs.mkdirSync(path.join(ui, 'Platform'), { recursive: true });
            fs.writeFileSync(path.join(unit, 'FooTests.swift'), 'import XCTest\nimport UIKit\nlet c: UIColor? = nil\n');
            fs.writeFileSync(path.join(unit, 'Support', 'Fake.swift'), 'import XCTest\nlet ok = 1\n');
            fs.writeFileSync(path.join(unit, 'BarTests+iOS.swift'), '#if os(iOS)\nimport UIKit\nlet i = UIImage()\n#endif\n');
            fs.writeFileSync(path.join(ui, 'RotateUITests.swift'), [
                'import XCTest',
                'let pad = UIDevice.current.userInterfaceIdiom == .pad',
                'func turn() { XCUIDevice.shared.orientation = .landscapeLeft }',
                '#if os(iOS)',
                'let ok = UIDevice.current',
                '#endif',
            ].join('\n'));
            fs.writeFileSync(path.join(ui, 'Platform', 'Support.swift'), 'let d = UIDevice.current\n');
            const found = checkTests([unit, ui]).map(({ file, line, what }) => `${file}:${line} ${what}`);
            expect(found).toEqual([
                'BABOnlineTests/FooTests.swift:2 import UIKit',
                'BABOnlineTests/FooTests.swift:3 UIColor',
                'BABOnlineUITests/Platform/Support.swift:1 UIDevice',
                'BABOnlineUITests/RotateUITests.swift:2 UIDevice',
                'BABOnlineUITests/RotateUITests.swift:3 XCUIDevice.shared.orientation',
            ]);
        } finally {
            fs.rmSync(root, { recursive: true, force: true });
        }
    });
});

describe('review follow-ups (os(OSX), the app\'s own orientation, more macOS-unavailable SwiftUI)', () => {
    const { checkSource, onPlatform } = require('../../scripts/check-apple-platform');
    const whats = (src, opts) => checkSource('Views/Foo.swift', src, opts).map((p) => `${p.line}:${p.what}`);

    test('os(OSX) is macOS', () => {
        expect(onPlatform('os(OSX)', 'macOS')).toBe(true);
        expect(onPlatform('os(OSX)', 'iOS')).toBe(false);
        expect(whats('#if os(OSX)\nlet c = UIColor.red\n#endif\n')).toEqual(['2:UIColor']);
        expect(whats('#if !os(OSX)\nlet c = UIColor.red\n#endif\n')).toEqual([]);
    });

    test('an app property named orientation is not flagged; a UI test setting it is', () => {
        expect(whats('layout.orientation = .landscape\n')).toEqual([]);
        expect(whats('self.orientation = newValue\n')).toEqual([]);
        expect(checkSource('FooUITests.swift', 'device.orientation = .portrait\n', { platformExempt: false }).map((p) => p.what))
            .toEqual(['orientation =']);
    });

    test.each([
        ['.hoverEffect(.lift)', 'hoverEffect'],
        ['.navigationBarHidden(true)', 'navigationBarHidden'],
        ['.statusBar(hidden: true)', 'statusBar(hidden:)'],
        ['.tabViewStyle(.page)', 'tabViewStyle(.page)'],
        ['.listStyle(.grouped)', 'listStyle(.grouped)'],
        ['ToolbarItem(placement: .bottomBar) { x }', 'placement: .bottomBar'],
        ['EditButton()', 'EditButton'],
        ['.toolbar(.hidden, for: .navigationBar)', 'for: .navigationBar'],
        ['.pickerStyle(.wheel)', 'pickerStyle(.wheel)'],
    ])('%s is macOS-unavailable', (code, what) => {
        expect(whats(`${code}\n`)).toEqual([`1:${what}`]);
        expect(whats(`#if os(iOS)\n${code}\n#endif\n`)).toEqual([]);
    });

    test('lookalikes stay clean', () => {
        expect(whats('.listStyle(.plain)\n.pickerStyle(.menu)\n.tabViewStyle(.automatic)\nlet isHovered = true\n')).toEqual([]);
    });
});


describe('MacUIGuard: every UI test class asks first (macOS XCUITest drives the real cursor)', () => {
    const { checkUITestGuards, uiTestClasses, checkDir } = require('../../scripts/check-apple-platform');
    const lines = (src) => checkUITestGuards(src).map((p) => p.line);

    test('every class in the checkout\'s BABOnlineUITests calls it', () => {
        const classes = uiTestClasses();
        expect(classes.length).toBeGreaterThanOrEqual(66);
        const dir = path.join(__dirname, '..', '..', 'iOSClient', 'BABOnlineUITests');
        expect(checkDir(dir, { platformExempt: false }).filter((p) => p.guard)).toEqual([]);
    });

    test('setUpWithError must start with try MacUIGuard.require(…)', () => {
        const ok = 'final class A: XCTestCase {\n    override func setUpWithError() throws {\n        try MacUIGuard.require()\n        continueAfterFailure = false\n    }\n}\n';
        expect(lines(ok)).toEqual([]);
        expect(lines(ok.replace('require()', 'require(.tableInput)'))).toEqual([]);
        expect(lines(ok.replace('require()', 'require(self, .tableInput, for: ["testX"])'))).toEqual([]);
        // no setUpWithError, only setUp
        expect(lines('final class B: XCTestCase {\n    override func setUp() {\n        continueAfterFailure = false\n    }\n}\n')).toEqual([1]);
        // not the first statement
        expect(lines('class C: XCTestCase {\n    override func setUpWithError() throws {\n        continueAfterFailure = false\n        try MacUIGuard.require()\n    }\n}\n')).toEqual([1]);
        // commented out, or in a string
        expect(lines('final class D: XCTestCase {\n    override func setUpWithError() throws {\n        // try MacUIGuard.require()\n    }\n}\n')).toEqual([1]);
        // only inside an iOS-only branch: macOS never compiles it
        expect(lines('final class E: XCTestCase {\n    #if os(iOS)\n    override func setUpWithError() throws {\n        try MacUIGuard.require()\n    }\n    #endif\n}\n')).toEqual([1]);
        // in a nested type, not the class's own method
        expect(lines('final class F: XCTestCase {\n    struct G {\n        func setUpWithError() throws {\n            try MacUIGuard.require()\n        }\n    }\n}\n')).toEqual([1]);
        // two classes in one file, the second unguarded
        expect(lines(`${ok}final class H: XCTestCase {\n    func testX() {}\n}\n`)).toEqual([7]);
        // a helper that is not a test class is not checked
        expect(lines('enum Fixture {\n    static func launch() {}\n}\n')).toEqual([]);
    });

    test('attributes, a brace on a later line and subclasses of a test class are checked too', () => {
        const guarded = '    override func setUpWithError() throws {\n        try MacUIGuard.require()\n    }\n';
        // an attribute on the class's own line
        expect(lines('@MainActor final class A: XCTestCase {\n    func testX() {}\n}\n')).toEqual([1]);
        expect(lines(`@MainActor final class A: XCTestCase {\n${guarded}}\n`)).toEqual([]);
        expect(lines('@objc(Named) class N: XCTestCase {\n    func testX() {}\n}\n')).toEqual([1]);
        // the class's `{` (or the method's) on the next line
        expect(lines('final class D: XCTestCase\n{\n    func testX() {}\n}\n')).toEqual([1]);
        expect(lines('final class D: XCTestCase\n{\n    override func setUpWithError() throws\n    {\n        try MacUIGuard.require()\n    }\n}\n')).toEqual([]);
        // a subclass of a guarded base that overrides setUpWithError without the guard (and
        // without super), or declares tests of its own, must call it too
        const base = `class Base: XCTestCase {\n${guarded}}\n`;
        expect(lines(`${base}final class C: Base {\n    override func setUpWithError() throws {\n        continueAfterFailure = false\n    }\n}\n`)).toEqual([6]);
        expect(lines(`${base}final class C: Base {\n    func testY() {}\n}\n`)).toEqual([6]);
        expect(lines(`${base}final class C: Base {\n    override func setUpWithError() throws {\n        try MacUIGuard.require(.table)\n        try super.setUpWithError()\n    }\n    func testY() {}\n}\n`)).toEqual([]);
        // a generic test class; helpers and class members are not test classes
        expect(lines('class G<T>: XCTestCase {\n}\n')).toEqual([1]);
        expect(lines('final class Token {}\nfinal class Box: NSObject {\n    var x = 1\n}\nstruct S {\n    class var y: Int { 1 }\n}\n')).toEqual([]);
    });

    test('MacUIGuard keeps its in-process VM check', () => {
        const { checkMacUIGuardSource } = require('../../scripts/check-apple-platform');
        const file = path.join(__dirname, '..', '..', 'iOSClient', 'BABOnlineUITests', 'MacUIGuard.swift');
        const source = fs.readFileSync(file, 'utf8');
        expect(checkMacUIGuardSource(source)).toEqual([]);
        // the plan's own switch alone is not enough
        const planOnly = source.replace(/sysctlbyname/g, 'noSysctl').replace(/vmmPresent == 1/g, 'true');
        expect(checkMacUIGuardSource(planOnly).map((p) => p.what)).toEqual([
            'MacUIGuard must read sysctl kern.hv_vmm_present in the test process',
            'MacUIGuard.enabled must require vmmPresent == 1 (or the at-the-keyboard run)',
        ]);
        // a check left only in a comment does not count
        expect(checkMacUIGuardSource('// sysctlbyname("kern.hv_vmm_present") vmmPresent == 1 "BAB_MAC_UI_AT_KEYBOARD"\n')).toHaveLength(3);
        // the folder check runs it on MacUIGuard.swift
        const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-ui-guard-'));
        const ui = path.join(dir, 'BABOnlineUITests');
        fs.mkdirSync(ui);
        fs.writeFileSync(path.join(ui, 'MacUIGuard.swift'), planOnly);
        try {
            expect(checkDir(ui, { platformExempt: false }).filter((p) => p.guard).map((p) => p.file))
                .toEqual(['MacUIGuard.swift', 'MacUIGuard.swift']);
        } finally {
            fs.rmSync(dir, { recursive: true, force: true });
        }
    });

    test('a UI-test folder with an unguarded class fails the run', () => {
        const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-ui-guard-'));
        const ui = path.join(dir, 'BABOnlineUITests');
        fs.mkdirSync(ui);
        fs.writeFileSync(path.join(ui, 'NewUITests.swift'), 'import XCTest\nfinal class NewUITests: XCTestCase {\n    override func setUp() {}\n}\n');
        try {
            const problems = checkDir(ui, { platformExempt: false });
            expect(problems).toHaveLength(1);
            expect(problems[0]).toMatchObject({ file: 'NewUITests.swift', line: 2, guard: true });
            // the unit-test folder is not held to it
            const unit = path.join(dir, 'BABOnlineTests');
            fs.mkdirSync(unit);
            fs.copyFileSync(path.join(ui, 'NewUITests.swift'), path.join(unit, 'NewTests.swift'));
            expect(checkDir(unit, { platformExempt: false })).toEqual([]);
        } finally {
            fs.rmSync(dir, { recursive: true, force: true });
        }
    });
});
