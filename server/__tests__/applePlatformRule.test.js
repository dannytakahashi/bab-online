/**
 * scripts/check-apple-platform.js: no UIKit or AppKit in a shared Swift file of the Apple app,
 * and no iOS-only API in code macOS compiles (iOSClient/CLAUDE.md, "iOS project": the platform
 * rules). The checkout passes (the app and both test folders), and the rule's cases hold.
 */

const fs = require('fs');
const os = require('os');
const path = require('path');
const { checkSource, checkApp, checkTests, onMacOS } = require('../../scripts/check-apple-platform');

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
            '@UIApplicationDelegateAdaptor(AppDelegate.self) var d',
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
            expect(flagged('let a = UIColorish()\nlet b = myUIImage\n// UIColor\nlet s = "UIDevice.current"\nXCUIDevice.shared.press(.home)\n')).toEqual([]);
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
