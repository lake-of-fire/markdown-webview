import SwiftUI
import WebKit

#if os(macOS)
    typealias PlatformViewRepresentable = NSViewRepresentable
#elseif os(iOS)
    typealias PlatformViewRepresentable = UIViewRepresentable
#endif

#if !os(visionOS)
    @available(macOS 11.0, iOS 14.0, *)
    public struct MarkdownWebView: PlatformViewRepresentable {
        let markdownContent: String
        let customStylesheet: String?
        let linkActivationHandler: ((URL) -> Void)?
        let renderedContentHandler: ((String) -> Void)?

        public init(_ markdownContent: String, customStylesheet: String? = nil) {
            self.markdownContent = markdownContent
            self.customStylesheet = customStylesheet
            linkActivationHandler = nil
            renderedContentHandler = nil
        }

        init(_ markdownContent: String, customStylesheet: String?, linkActivationHandler: ((URL) -> Void)?, renderedContentHandler: ((String) -> Void)?) {
            self.markdownContent = markdownContent
            self.customStylesheet = customStylesheet
            self.linkActivationHandler = linkActivationHandler
            self.renderedContentHandler = renderedContentHandler
        }

        public func makeCoordinator() -> Coordinator { .init(parent: self) }

        #if os(macOS)
            public func makeNSView(context: Context) -> CustomWebView { context.coordinator.platformView }
        #elseif os(iOS)
            public func makeUIView(context: Context) -> CustomWebView { context.coordinator.platformView }
        #endif

        func updatePlatformView(_ platformView: CustomWebView, context: Context) {
            context.coordinator.parent = self
            guard !platformView.isLoading else { return } /// This function might be called when the page is still loading, at which time `window.proxy` is not available yet.
            context.coordinator.applyParentUpdates()
        }

        #if os(macOS)
            public func updateNSView(_ nsView: CustomWebView, context: Context) { updatePlatformView(nsView, context: context) }

            public static func dismantleNSView(_ nsView: CustomWebView, coordinator: Coordinator) {
                coordinator.dismantle()
            }
        #elseif os(iOS)
            public func updateUIView(_ uiView: CustomWebView, context: Context) { updatePlatformView(uiView, context: context) }

            public static func dismantleUIView(_ uiView: CustomWebView, coordinator: Coordinator) {
                coordinator.dismantle()
            }
        #endif

        public func onLinkActivation(_ linkActivationHandler: @escaping (URL) -> Void) -> Self {
            .init(markdownContent, customStylesheet: customStylesheet, linkActivationHandler: linkActivationHandler, renderedContentHandler: renderedContentHandler)
        }

        public func onRendered(_ renderedContentHandler: @escaping (String) -> Void) -> Self {
            .init(markdownContent, customStylesheet: customStylesheet, linkActivationHandler: linkActivationHandler, renderedContentHandler: renderedContentHandler)
        }

        public class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
            var parent: MarkdownWebView
            let platformView: CustomWebView
            private let templateString: String?
            private let script: String?
            let defaultStylesheet: String

            init(parent: MarkdownWebView) {
                self.parent = parent
                platformView = .init()
                #if os(macOS)
                    let defaultStylesheetFileName = "default-macOS"
                #elseif os(iOS)
                    let defaultStylesheetFileName = "default-iOS"
                #endif
                if let templateFileURL = Bundle.module.url(forResource: "template", withExtension: ""),
                   let template = try? String(contentsOf: templateFileURL),
                   let scriptFileURL = Bundle.module.url(forResource: "script", withExtension: ""),
                   let loadedScript = try? String(contentsOf: scriptFileURL),
                   let defaultStylesheetFileURL = Bundle.module.url(forResource: defaultStylesheetFileName, withExtension: ""),
                   let loadedStylesheet = try? String(contentsOf: defaultStylesheetFileURL) {
                    templateString = template
                    script = loadedScript
                    defaultStylesheet = loadedStylesheet
                } else {
                    templateString = nil
                    script = nil
                    defaultStylesheet = ""
                    print("Failed to load resources.")
                }
                super.init()

                platformView.navigationDelegate = self

                #if DEBUG && os(iOS)
                    if #available(iOS 16.4, *) {
                        self.platformView.isInspectable = true
                    }
                #endif

                /// So that the `View` adjusts its height automatically.
                platformView.setContentHuggingPriority(.required, for: .vertical)

                /// Disables scrolling.
                #if os(iOS)
                    platformView.scrollView.isScrollEnabled = false
                #endif

                /// Set transparent background.
                #if os(macOS)
                    platformView.setValue(false, forKey: "drawsBackground")
                /// Equavalent to `.setValue(true, forKey: "drawsTransparentBackground")` on macOS 10.12 and before, which this library doesn't target.
                #elseif os(iOS)
                    platformView.isOpaque = false
                #endif

                /// Receive messages from the web view.
                platformView.configuration.userContentController = .init()
                platformView.configuration.userContentController.add(self, name: "sizeChangeHandler")
                platformView.configuration.userContentController.add(self, name: "renderedContentHandler")
                platformView.configuration.userContentController.add(self, name: "copyToPasteboard")

                loadTemplate()
            }

            func loadTemplate() {
                guard let templateString, let script else { return }
                let initialStylesheet = parent.customStylesheet ?? defaultStylesheet
                let sanitized = Self.sanitizeStylesheetForHTML(initialStylesheet)
                let htmlString = templateString
                    .replacingOccurrences(of: "PLACEHOLDER_SCRIPT", with: script)
                    .replacingOccurrences(of: "PLACEHOLDER_STYLESHEET", with: sanitized)
                platformView.resetAppliedState()
                platformView.markInitialStylesheetApplied(initialStylesheet)
                platformView.loadHTMLString(htmlString, baseURL: nil)
            }

            func applyParentUpdates() {
                platformView.updateStylesheet(parent.customStylesheet ?? defaultStylesheet)
                platformView.updateMarkdownContent(parent.markdownContent)
            }

            static func sanitizeStylesheetForHTML(_ css: String) -> String {
                css.replacingOccurrences(of: "</", with: "<\\/")
            }

            static func navigationPolicy(
                for navigationType: WKNavigationType,
                url: URL?,
                isMainFrame: Bool,
                hasCustomLinkHandler: Bool
            ) -> (policy: WKNavigationActionPolicy, externalURLToOpen: URL?) {
                if navigationType == .linkActivated {
                    guard let url else { return (.cancel, nil) }
                    if hasCustomLinkHandler {
                        return (.cancel, nil)
                    }
                    let allowedSchemes: Set<String> = ["http", "https", "mailto"]
                    if let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) {
                        return (.cancel, url)
                    }
                    return (.cancel, nil)
                }
                if navigationType == .other, isMainFrame, url?.absoluteString == "about:blank" {
                    return (.allow, nil)
                }
                return (.cancel, nil)
            }

            func dismantle() {
                platformView.stopLoading()
                platformView.navigationDelegate = nil
                let controller = platformView.configuration.userContentController
                controller.removeScriptMessageHandler(forName: "sizeChangeHandler")
                controller.removeScriptMessageHandler(forName: "renderedContentHandler")
                controller.removeScriptMessageHandler(forName: "copyToPasteboard")
            }

            /// Update the content on first finishing loading.
            public func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
                let customWebView = webView as! CustomWebView
                customWebView.updateStylesheet(parent.customStylesheet ?? defaultStylesheet)
                customWebView.updateMarkdownContent(parent.markdownContent, force: true)
            }

            public func webViewWebContentProcessDidTerminate(_: WKWebView) {
                loadTemplate()
            }

            public func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
                let decision = Self.navigationPolicy(
                    for: navigationAction.navigationType,
                    url: navigationAction.request.url,
                    isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                    hasCustomLinkHandler: parent.linkActivationHandler != nil
                )
                if navigationAction.navigationType == .linkActivated,
                   let url = navigationAction.request.url {
                    if let linkActivationHandler = parent.linkActivationHandler {
                        linkActivationHandler(url)
                    } else if let externalURL = decision.externalURLToOpen {
                        #if os(macOS)
                            NSWorkspace.shared.open(externalURL)
                        #elseif os(iOS)
                            DispatchQueue.main.async {
                                Task { await UIApplication.shared.open(externalURL) }
                            }
                        #endif
                    }
                }
                return decision.policy
            }

            public func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
                switch message.name {
                case "sizeChangeHandler":
                    guard let contentHeight = message.body as? CGFloat,
                          platformView.contentHeight != contentHeight
                    else { return }
                    platformView.contentHeight = contentHeight
                    platformView.invalidateIntrinsicContentSize()
                case "renderedContentHandler":
                    guard let renderedContentHandler = parent.renderedContentHandler,
                          let renderedContentBase64Encoded = message.body as? String,
                          let renderedContentBase64EncodedData: Data = .init(base64Encoded: renderedContentBase64Encoded),
                          let renderedContent = String(data: renderedContentBase64EncodedData, encoding: .utf8)
                    else { return }
                    renderedContentHandler(renderedContent)
                case "copyToPasteboard":
                    guard let code = message.body as? String else { return }
                    code.copyToPasteboard()
                default:
                    return
                }
            }
        }

        public class CustomWebView: WKWebView {
            var contentHeight: CGFloat = 0
            private var lastAppliedMarkdownContent: String?
            private var lastAppliedStylesheet: String?

            override public var intrinsicContentSize: CGSize {
                .init(width: super.intrinsicContentSize.width, height: contentHeight)
            }

            /// Disables scrolling.
            #if os(macOS)
                override public func scrollWheel(with event: NSEvent) {
                    super.scrollWheel(with: event)
                    nextResponder?.scrollWheel(with: event)
                }
            #endif

            /// Removes "Reload" from the context menu.
            #if os(macOS)
                override public func willOpenMenu(_ menu: NSMenu, with _: NSEvent) {
                    menu.items.removeAll { $0.identifier == .init("WKMenuItemIdentifierReload") }
                }
            #endif

            func resetAppliedState() {
                lastAppliedMarkdownContent = nil
                lastAppliedStylesheet = nil
            }

            func markInitialStylesheetApplied(_ stylesheet: String) {
                lastAppliedStylesheet = stylesheet
            }

            func updateStylesheet(_ stylesheet: String, force: Bool = false) {
                guard force || stylesheet != lastAppliedStylesheet else { return }
                lastAppliedStylesheet = stylesheet
                __callAsyncJavaScript(
                    "const el = document.getElementById('markdown-custom-stylesheet'); if (el) { el.textContent = stylesheet; }",
                    arguments: ["stylesheet": stylesheet],
                    inFrame: nil, in: .page, completionHandler: nil
                )
            }

            func updateMarkdownContent(_ markdownContent: String, force: Bool = false) {
                guard force || markdownContent != lastAppliedMarkdownContent else { return }
                guard let markdownContentBase64Encoded = markdownContent.data(using: .utf8)?.base64EncodedString() else { return }

                lastAppliedMarkdownContent = markdownContent
                // Use the Clang-imported Objective-C entry point so SDK 27 does
                // not bind an older deployment target to libswiftWebKit.
                __callAsyncJavaScript(
                    "window.updateWithMarkdownContentBase64Encoded(markdownContent)",
                    arguments: ["markdownContent": markdownContentBase64Encoded],
                    inFrame: nil, in: .page, completionHandler: nil
                )
            }

            #if os(macOS)
                override public func keyDown(with event: NSEvent) {
                    nextResponder?.keyDown(with: event)
                }

                override public func keyUp(with event: NSEvent) {
                    nextResponder?.keyUp(with: event)
                }

                override public func flagsChanged(with event: NSEvent) {
                    nextResponder?.flagsChanged(with: event)
                }

            #elseif os(iOS)
                override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                    super.pressesBegan(presses, with: event)
                    next?.pressesBegan(presses, with: event)
                }

                override public func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                    super.pressesEnded(presses, with: event)
                    next?.pressesEnded(presses, with: event)
                }

                override public func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
                    super.pressesChanged(presses, with: event)
                    next?.pressesChanged(presses, with: event)
                }
            #endif
        }
    }
#endif

extension String {
    func copyToPasteboard() {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self, forType: .string)
        #else
            UIPasteboard.general.string = self
        #endif
    }
}
