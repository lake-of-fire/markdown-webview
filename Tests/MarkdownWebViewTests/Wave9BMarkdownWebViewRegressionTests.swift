import Foundation
import WebKit
import XCTest
@testable import MarkdownWebView

final class Wave9BMarkdownWebViewRegressionTests: XCTestCase {
    // M1: Link activation allowlists http/https/mailto; non-link allows only initial main-frame about:blank.
    func testNavigationPolicyRestrictsSchemesAndNonLinkNavigations() {
        for safe in ["https://example.com/doc", "http://example.com", "mailto:hi@example.com", "HTTPS://EXAMPLE.COM"] {
            let url = URL(string: safe)!
            let result = MarkdownWebView.Coordinator.navigationPolicy(
                for: .linkActivated,
                url: url,
                isMainFrame: true,
                hasCustomLinkHandler: false
            )
            XCTAssertEqual(result.policy, .cancel)
            XCTAssertEqual(result.externalURLToOpen, url, "Expected safe URL allowed: \(safe)")
        }

        for unsafe in ["smb://server/share", "ssh://host", "vnc://host", "tel:+1234567890", "shortcuts://run-shortcut?name=x", "file:///etc/passwd", "javascript:alert(1)", "about:blank#heading"] {
            let url = URL(string: unsafe)!
            let result = MarkdownWebView.Coordinator.navigationPolicy(
                for: .linkActivated,
                url: url,
                isMainFrame: true,
                hasCustomLinkHandler: false
            )
            XCTAssertEqual(result.policy, .cancel)
            XCTAssertNil(result.externalURLToOpen, "Expected unsafe URL blocked: \(unsafe)")
        }

        // Custom link handler suppresses default OS open.
        let handled = MarkdownWebView.Coordinator.navigationPolicy(
            for: .linkActivated,
            url: URL(string: "https://example.com")!,
            isMainFrame: true,
            hasCustomLinkHandler: true
        )
        XCTAssertEqual(handled.policy, .cancel)
        XCTAssertNil(handled.externalURLToOpen)

        // Only initial main-frame about:blank .other load is allowed.
        XCTAssertEqual(
            MarkdownWebView.Coordinator.navigationPolicy(for: .other, url: URL(string: "about:blank"), isMainFrame: true, hasCustomLinkHandler: false).policy,
            .allow
        )
        XCTAssertEqual(
            MarkdownWebView.Coordinator.navigationPolicy(for: .other, url: URL(string: "about:blank"), isMainFrame: false, hasCustomLinkHandler: false).policy,
            .cancel
        )
        XCTAssertEqual(
            MarkdownWebView.Coordinator.navigationPolicy(for: .other, url: URL(string: "https://example.com"), isMainFrame: true, hasCustomLinkHandler: false).policy,
            .cancel
        )
        XCTAssertEqual(
            MarkdownWebView.Coordinator.navigationPolicy(for: .formSubmitted, url: URL(string: "https://example.com"), isMainFrame: true, hasCustomLinkHandler: false).policy,
            .cancel
        )
    }

    // M2: Stylesheet sanitization prevents </style> breakout regardless of tag casing.
    func testSanitizeStylesheetEscapesClosingTags() {
        let input = ".x::after { content: '</style><script>alert(1)</script></STYLE>'; }"
        let sanitized = MarkdownWebView.Coordinator.sanitizeStylesheetForHTML(input)
        XCTAssertFalse(sanitized.lowercased().contains("</style>"))
        XCTAssertFalse(sanitized.lowercased().contains("</script>"))
        XCTAssertTrue(sanitized.contains("<\\/style>"))
        XCTAssertTrue(sanitized.contains("<\\/STYLE>"))
    }
}
