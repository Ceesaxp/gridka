import AppKit
import XCTest
@testable import Gridka

final class SettingsManagerTests: XCTestCase {
    private let clickableWebLinksKey = "GridkaClickableWebLinks"
    private let allowCredentialedWebLinksKey = "GridkaAllowCredentialedWebLinks"
    private let uppercaseColumnHeadersKey = "GridkaUppercaseColumnHeaders"
    private let useMonospacedFontKey = "GridkaUseMonospacedFont"
    private var managedKeys: [String] {
        [clickableWebLinksKey, allowCredentialedWebLinksKey, uppercaseColumnHeadersKey, useMonospacedFontKey]
    }
    private var previousValues: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in managedKeys {
            previousValues[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in managedKeys {
            if let previousValue = previousValues[key] {
                UserDefaults.standard.set(previousValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    func testClickableWebLinksDefaultToDisabled() {
        XCTAssertFalse(SettingsManager.shared.clickableWebLinks)
    }

    func testClickableWebLinksCanBeEnabled() {
        SettingsManager.shared.clickableWebLinks = true
        XCTAssertTrue(SettingsManager.shared.clickableWebLinks)
    }

    func testClickableWebLinksCanBeDisabledAgain() {
        SettingsManager.shared.clickableWebLinks = true
        SettingsManager.shared.clickableWebLinks = false
        XCTAssertFalse(SettingsManager.shared.clickableWebLinks)
    }

    func testCredentialedWebLinksDefaultToDisabled() {
        XCTAssertFalse(SettingsManager.shared.allowCredentialedWebLinks)
    }

    func testCredentialedWebLinksCanBeEnabled() {
        SettingsManager.shared.allowCredentialedWebLinks = true
        XCTAssertTrue(SettingsManager.shared.allowCredentialedWebLinks)
    }

    func testUppercaseColumnHeadersDefaultToEnabled() {
        XCTAssertTrue(SettingsManager.shared.uppercaseColumnHeaders)
    }

    func testUppercaseColumnHeadersCanBeDisabled() {
        SettingsManager.shared.uppercaseColumnHeaders = false
        XCTAssertFalse(SettingsManager.shared.uppercaseColumnHeaders)
        SettingsManager.shared.uppercaseColumnHeaders = true
        XCTAssertTrue(SettingsManager.shared.uppercaseColumnHeaders)
    }

    func testUseMonospacedFontDefaultsToDisabled() {
        XCTAssertFalse(SettingsManager.shared.useMonospacedFont)
    }

    func testUseMonospacedFontCanBeEnabled() {
        SettingsManager.shared.useMonospacedFont = true
        XCTAssertTrue(SettingsManager.shared.useMonospacedFont)
        SettingsManager.shared.useMonospacedFont = false
        XCTAssertFalse(SettingsManager.shared.useMonospacedFont)
    }

    func testChangingUppercaseColumnHeadersPostsSettingsChangedNotification() {
        let posted = expectation(forNotification: SettingsManager.settingsChangedNotification, object: nil)
        SettingsManager.shared.uppercaseColumnHeaders = false
        wait(for: [posted], timeout: 1)
    }

    func testChangingUseMonospacedFontPostsSettingsChangedNotification() {
        let posted = expectation(forNotification: SettingsManager.settingsChangedNotification, object: nil)
        SettingsManager.shared.useMonospacedFont = true
        wait(for: [posted], timeout: 1)
    }
}

final class ColumnDisplayHelperTests: XCTestCase {

    func testHeaderTitleIsUppercasedWhenUppercaseEnabled() {
        XCTAssertEqual(TableViewController.headerDisplayTitle(for: "firstName", uppercase: true), "FIRSTNAME")
    }

    func testHeaderTitleKeepsOriginalCaseWhenUppercaseDisabled() {
        XCTAssertEqual(TableViewController.headerDisplayTitle(for: "firstName", uppercase: false), "firstName")
    }

    func testMonospacedCellFontIsFixedPitch() {
        let font = TableViewController.cellFont(monospaced: true)
        XCTAssertTrue(font.isFixedPitch, "Expected a fixed-pitch font, got \(font.fontName)")
        XCTAssertEqual(font.pointSize, NSFont.smallSystemFontSize)
    }

    func testDefaultCellFontIsMonospacedDigitSystemFont() {
        let expected = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        XCTAssertEqual(TableViewController.cellFont(monospaced: false), expected)
    }
}
