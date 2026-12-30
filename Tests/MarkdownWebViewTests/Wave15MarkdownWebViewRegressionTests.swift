import Foundation
import WebKit
import XCTest
@testable import MarkdownWebView

@MainActor
final class Wave15MarkdownWebViewRegressionTests: XCTestCase {
    private func evaluateString(_ webView: WKWebView, js: String) -> String? {
        let done = expectation(description: "evaluateJS")
        var result: String?
        webView.evaluateJavaScript(js) { value, _ in
            result = value as? String
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return result
    }

    private func waitBriefly(seconds: TimeInterval = 0.2) {
        let done = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            done.fulfill()
        }
        wait(for: [done], timeout: seconds + 2)
    }

    // MW-1a: Dynamic customStylesheet updates apply without recreating the WebView, and nil restores default.
    func testDynamicCustomStylesheetUpdatesAndRestoresDefault() {
        let initialRendered = expectation(description: "initial render")
        var didFulfillInitial = false
        let view = MarkdownWebView(
            "# Title",
            customStylesheet: "#markdown-rendered { font-size: 14px; }"
        ).onRendered { _ in
            if !didFulfillInitial {
                didFulfillInitial = true
                initialRendered.fulfill()
            }
        }
        let coordinator = MarkdownWebView.Coordinator(parent: view)
        defer {
            #if os(macOS)
            MarkdownWebView.dismantleNSView(coordinator.platformView, coordinator: coordinator)
            #elseif os(iOS)
            MarkdownWebView.dismantleUIView(coordinator.platformView, coordinator: coordinator)
            #endif
        }

        wait(for: [initialRendered], timeout: 10)

        coordinator.parent = MarkdownWebView(
            "# Title",
            customStylesheet: "#markdown-rendered { font-size: 22px; }"
        )
        coordinator.applyParentUpdates()
        waitBriefly()

        let updated = evaluateString(
            coordinator.platformView,
            js: "document.getElementById('markdown-custom-stylesheet')?.textContent"
        )
        XCTAssertEqual(updated, "#markdown-rendered { font-size: 22px; }")

        coordinator.parent = MarkdownWebView("# Title", customStylesheet: nil)
        coordinator.applyParentUpdates()
        waitBriefly()

        let restored = evaluateString(
            coordinator.platformView,
            js: "document.getElementById('markdown-custom-stylesheet')?.textContent"
        )
        XCTAssertEqual(restored, coordinator.defaultStylesheet)
    }

    // MW-1b: WebContent process termination reloads template and re-renders content.
    func testWebContentProcessTerminationReloadsAndRerenders() {
        var renderCount = 0
        let firstRender = expectation(description: "first render")
        let recoveredRender = expectation(description: "recovered render")
        let view = MarkdownWebView(
            "# Recover Me",
            customStylesheet: "#markdown-rendered { color: red; }"
        ).onRendered { _ in
            renderCount += 1
            if renderCount == 1 {
                firstRender.fulfill()
            } else if renderCount == 2 {
                recoveredRender.fulfill()
            }
        }
        let coordinator = MarkdownWebView.Coordinator(parent: view)
        defer {
            #if os(macOS)
            MarkdownWebView.dismantleNSView(coordinator.platformView, coordinator: coordinator)
            #elseif os(iOS)
            MarkdownWebView.dismantleUIView(coordinator.platformView, coordinator: coordinator)
            #endif
        }

        wait(for: [firstRender], timeout: 10)
        coordinator.webViewWebContentProcessDidTerminate(coordinator.platformView)
        wait(for: [recoveredRender], timeout: 10)

        let css = evaluateString(
            coordinator.platformView,
            js: "document.getElementById('markdown-custom-stylesheet')?.textContent"
        )
        XCTAssertEqual(css?.trimmingCharacters(in: .whitespacesAndNewlines), "#markdown-rendered { color: red; }")
    }
}
