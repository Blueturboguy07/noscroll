// "Report a Bug" for iPhone, iPad and Mac (Swift 5.9, iOS 15, macOS 12).
// No UIViewRepresentable and no UIViewControllerRepresentable here: with Xcode 26 they make the app need SwiftUICore,
// and an app that needs SwiftUICore closes at its start on iOS 16, iOS 17, macOS 13 and macOS 14.
import SwiftUI
import Combine
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import PhotosUI
#endif

@MainActor enum PublikReport {
    // ---- Change these lines for the app ----
    static let appName = Publik.appName
    static let appSlug = "noscroll"
    /// The publik install key (`pk_...`) of this person, or nil. The app sets it at its start.
    static var installKey: () async -> String? = { nil }
    // ---- End of the lines to change ----

    static var address = URL(string: "https://publikhq.com/api/report")!
    fileprivate static let draft = ReportDraft()
    fileprivate static let target = ReportTarget()
    fileprivate static var pages: [String] = [], messages: [String] = []

    /// The name of the page that the person sees now, for the line "Pages: a > b > c".
    nonisolated static func page(_ name: String) { Task { @MainActor in keep(name, in: &pages, most: 8) } }
    /// An error text that the person saw, for the line "Messages: ...".
    nonisolated static func message(_ text: String) { Task { @MainActor in keep(text, in: &messages, most: 5) } }

    private static func keep(_ text: String, in list: inout [String], most: Int) {
        let text = cut(clean(text), 160)
        if !text.isEmpty, list.last != text { list = (list + [text]).suffix(most) }
    }

    /// Takes keys, names of files and folders, IP addresses, and the end of web addresses out of an error text.
    nonisolated static func clean(_ text: String) -> String {
        [("(?i)bearer\\s+\\S+|(?<![A-Za-z0-9])(?:pk_|pat_|pbt_|sk-)[\\w-]+", "[key]"),
         ("\\S+@[^\\s@]+\\.\\w+", "[mail]"),
         ("(https?://[^\\s?#\"”»]+)[?#][^\\s\"”»]*", "$1"),
         ("(?i)(?:\\bfile:/{1,3}|\\\\\\\\(?=\\w)|(?<![\\w/.])(?:(?:~|[a-z]:)[/\\\\]|/(?:Users|home|root|data|mnt|media|Volumes|private|var|tmp)/))(?:(?!: )[^\\n\"”»])*", "[path]"),
         ("(?i)\\[?(?<![\\w:])(?=[a-f:]*\\d)(?=[0-9a-f:]*::|(?:[0-9a-f]{1,4}:){6})[0-9a-f:]*(?:[0-9a-f]|::)(?:\\.\\d+)*(?:%\\w+(?:\\.\\d+)?)?(?:\\](?::\\d+)?)?(?!\\w)", "[ip]"),
         ("(?<![\\d.])(?:\\d{1,3}\\.){3}\\d{1,3}(?!\\d)(?::\\d+)?", "[ip]"),
         ("“[^”\\n]*”|„[^“”\\n]*[“”]|«[^»\\n]*»", "“...”"),
         // "Couldn't open Anna Miller: denied": all up to ": " is a name, also with no ending. The error behind it often has the name again.
         ("(?i)\\b((?:could(?: not|n['’]t)|can(?:not|['’]t)|failed to|unable to) (?:open|place|read|write) )(?!propert|a named|the ['\"]|\"?\\[path\\]\"?:)(.+?)(?=:\\s)(?:: \\2(?=:\\s|$))*", "$1[file]"),
         // A word with any ending, and the words before it. Not a version, a host, a type of error or a call in code.
         ("(?i)((?:^|\\n|:\\s|(?<!\\w)'|\"|[\"'`][^\\w\\s\"'`]* |https?://\\S+ )(?:(?:could(?: not|n['’]t)|can(?:not|['’]t)|failed to|unable to) \\w+ )?)[^:\"'`\\n]*(?:(?:(?<=\\w)'(?=\\w)|:(?=[^\\s/]))[^:\"'`\\n]*){0,40}[^\\s:\"'`](?<!\\b(?:java|kotlin|android)x?\\.[\\w.$]{0,80})\\.(?!(?:com|org|net|io)\\b|\\w*(?:error|exception)\\b)(?:[a-z][a-z\\d]+|7z|3ds|3mf|3gp|3fr)(?![a-z\\d_@/\\\\(-]|\\.\\w|:\\d|\\)? is (?:not (?:a (?:function|constructor)|defined|iterable|an object)|undefined|null))", "$1[file]"),
         ("(?i)((?<!\\w)'|\")?(?:(?<=['\"])[^'\"\\n]*|[^\\s\"'`<>(]+)\\.(?:pdf|docx?|xlsx?|pptx?|txt|md|csv|rtf|png|jpe?g|gif|webp|heic|svg|psd|mp3|wav|m4a|flac|midi?|mp4|mov|mkv|webm|zip|srt|epub)\\b", "$1[file]"),
         ("\\s+", " ")]
            .reduce(String(text.prefix(1000))) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
            .trimmingCharacters(in: .whitespaces)
    }

    /// publik counts in UTF-16 units.
    nonisolated static func cut(_ text: String, _ most: Int) -> String {
        String(text.utf16.prefix(most)) ?? String(text.utf16.prefix(most - 1)) ?? ""
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// The lines "Also sent". The page shows them, and they go with the report.
    static var details: String {
        #if os(macOS)
        let system = "macOS", platformModel = "hw.model"
        let size = NSApp?.orderedWindows.first { $0.isVisible && !($0 is ReportWindow) }?.frame.size
        #else
        let system = UIDevice.current.systemName, platformModel = "hw.machine"
        let size = scene?.windows.first?.bounds.size
        #endif
        var model = [CChar](repeating: 0, count: 64), length = 63
        sysctlbyname(platformModel, &model, &length, nil, 0)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let number = "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        let place = size.map { "\(Int($0.width)) x \(Int($0.height))" } ?? "no window"
        var lines = ["\(appName) \(version) on \(system) \(number), \(model.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }), \(place)"]
        if !pages.isEmpty { lines.append("Pages: " + pages.joined(separator: " > ")) }
        if !messages.isEmpty { lines.append("Messages: " + messages.joined(separator: " | ")) }
        return cut(lines.joined(separator: "\n"), 950)
    }

    /// Sends one report. The answer is nil, or a sentence that says what went wrong.
    static func post(text: String, details: String, email: String, pictures: [Data], key: String?) async -> String? {
        let edge = "publik-\(UUID().uuidString)"
        var body = Data(), request = URLRequest(url: address)
        func part(_ name: String, _ value: Data, _ more: String = "") {
            body += Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(name)\"\(more)\r\n\r\n".utf8) + value + Data("\r\n".utf8)
        }
        #if os(macOS)
        let platform = "macos"
        #else
        let platform = "ios"
        #endif
        let words = cut(text.trimmingCharacters(in: .whitespacesAndNewlines), ReportDraft.most)
        var fields = [("appSlug", appSlug), ("surface", "in_app"), ("appVersion", version), ("platform", platform), ("description", words + "\n\n" + details)]
        if !email.isEmpty { fields.append(("email", email)) }
        for (name, value) in fields { part(name, Data(value.utf8)) }
        for (i, jpeg) in pictures.enumerated() { part("screenshots", jpeg, "; filename=\"screenshot-\(i + 1).jpg\"\r\nContent-Type: image/jpeg") }
        body += Data("--\(edge)--\r\n".utf8)

        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("multipart/form-data; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let setup = URLSessionConfiguration.ephemeral
        setup.httpCookieStorage = nil
        setup.timeoutIntervalForResource = 60
        let session = URLSession(configuration: setup)
        defer { session.finishTasksAndInvalidate() }
        let answer = (try? await session.data(for: request)).flatMap { try? JSONSerialization.jsonObject(with: $0.0) as? [String: Any] }
        if answer?["ok"] as? Bool == true { return nil }
        if let error = answer?["error"] as? String, error.contains(" ") { return error }
        return String(localized: "publik is not reachable. Check your connection.")
    }

    // MARK: The step "Found a bug? Have an idea?"

    /// The words of the step. An app whose button is not at the top right names the place in `text`: `PublikReport.step.text = "..."` at its start.
    @MainActor struct StepWords {
        var title = String(localized: "Found a bug? Have an idea?")
        var text = String(localized: "Press this button at the top right at any time. Tell us what is broken, what you miss, or what you think of \(PublikReport.appName).")
        var answer = String(localized: "Leave your email, and we will respond to you within 24 hours.")
        var send = String(localized: "Send Feedback"), ok = String(localized: "Got It")
    }
    static var step = StepWords()
    private static let stepKey = "publik-feedback-step"
    private static var stepClosed = false

    /// True until a person closes the step: one time for each install. If the settings cannot be written, one time for each start.
    static var stepDue: Bool { !stepClosed && !UserDefaults.standard.bool(forKey: stepKey) }
    static func stepSeen() {
        stepClosed = true
        UserDefaults.standard.set(true, forKey: stepKey)
    }

    /// Waits until `open` finds the page quiet. The page comes to rest first.
    fileprivate static func waitForStep(_ open: () -> Bool?) async {
        while stepDue {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled || open() != false { return }
        }
    }

    // MARK: Pictures

    struct Picture: Identifiable, @unchecked Sendable {
        let id = UUID()
        let image: CGImage, jpeg: Data
    }

    /// A JPEG, at most 1600 px long, on white, with no place, date or name of the photo.
    nonisolated static func shrink(_ data: Data) -> Picture? {
        let how = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, how),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height), out = NSMutableData()
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(all)
        c.draw(image, in: all)
        guard let flat = c.makeImage(), let file = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? Picture(image: flat, jpeg: out as Data) : nil
    }

    /// Pictures from the photo picker or from drag and drop.
    @discardableResult fileprivate static func add(_ items: [NSItemProvider]) -> Bool {
        for item in items {
            if item.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in take(data) }
            } else {
                _ = item.loadObject(ofClass: URL.self) { url, _ in take(url.flatMap { $0.isFileURL ? try? Data(contentsOf: $0) : nil }) }
            }
        }
        return !items.isEmpty
    }

    nonisolated private static func take(_ data: Data?) {
        let picture = data.flatMap(shrink)
        Task { @MainActor in
            if let picture, draft.pictures.count < 3 { draft.pictures.append(picture) }
            if picture == nil { draft.error = String(localized: "This picture does not open.") }
        }
    }

    // MARK: Mac

    #if os(macOS)
    fileprivate static var window: NSWindow?
    /// Runs before the page opens: a menu bar app closes its panel here.
    static var willPresent: () -> Void = {}

    /// Shows the page: a sheet on the front window, or a window of its own (menu bar app, small window, no window).
    static func present() {
        willPresent()
        NSApp.activate(ignoringOtherApps: true)
        if let window, window.isVisible {
            let front = window.sheetParent ?? window
            front.orderFrontRegardless() // macOS 14 can refuse to activate a menu bar app
            return front.makeKeyAndOrderFront(nil)
        }
        close()
        let parent = NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.titled) && $0.attachedSheet == nil && $0.frame.width >= 480 }
        let page = makeWindow(sheet: parent != nil)
        page.appearance = parent?.effectiveAppearance
        window = page
        if let parent { parent.beginSheet(page) } else { front(page) }
    }

    /// Shows a window of its own in the middle of the screen.
    private static func front(_ page: NSWindow) {
        // The new window is 1 x 28 until SwiftUI lays it out. Without the real size it is not in the center.
        if let view = page.contentView { page.setContentSize(view.fittingSize) }
        page.center()
        page.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        page.orderFrontRegardless()
        page.makeKeyAndOrderFront(nil)
    }

    static func makeWindow(sheet: Bool) -> NSWindow {
        let page = ReportWindow(contentViewController: NSHostingController(rootView: ReportView(header: sheet)))
        page.styleMask = sheet ? [.titled] : [.titled, .closable]
        page.title = String(localized: "Report a Bug")
        page.isReleasedWhenClosed = false
        return page
    }

    static func close() {
        if let window { window.sheetParent?.endSheet(window) }
        window?.close()
        window = nil
    }

    private static var stepPage: NSWindow?, clicks: Any?

    /// The step for an AppKit app, one time: call it when the app has shown its first main window. It waits until the window has no sheet.
    /// A menu bar app gives nil when its panel opens: the step is a window of its own. A SwiftUI app uses `.publikFeedbackStep()`.
    static func showStepOnce(in window: NSWindow?) {
        let none = window == nil
        Task { [weak window] in await waitForStep { none || window != nil ? openStep(on: window) : nil } }
    }

    /// The front window of a SwiftUI app, or nil for a menu bar app.
    fileprivate static func openStep() -> Bool {
        openStep(on: NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.titled) && !($0 is ReportWindow) })
    }
    private static func openStep(on parent: NSWindow?) -> Bool {
        if stepPage != nil || window?.isVisible == true || NSApp.modalWindow != nil { return false }
        if let parent, !parent.isVisible || parent.attachedSheet != nil { return false }
        let page = ReportWindow(contentViewController: NSHostingController(rootView: FeedbackStep { closeStep(send: $0) }))
        page.styleMask = [.titled]
        page.title = step.title
        page.titleVisibility = .hidden
        page.isReleasedWhenClosed = false
        page.appearance = parent?.effectiveAppearance
        page.escape = { closeStep(send: false) }
        stepPage = page
        guard let parent, parent.frame.width >= 480 else { front(page); return true }
        parent.beginSheet(page)
        // A click on the window behind the card closes it.
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak parent] event in
            guard let parent, event.window === parent else { return event }
            DispatchQueue.main.async { closeStep(send: false) }
            return nil
        }
        return true
    }
    private static func closeStep(send: Bool) {
        stepSeen()
        if let clicks { NSEvent.removeMonitor(clicks) }
        if let stepPage { stepPage.sheetParent?.endSheet(stepPage); stepPage.close() }
        (stepPage, clicks) = (nil, nil)
        if send { present() }
    }

    fileprivate static func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        let done = { (answer: NSApplication.ModalResponse) in
            for url in panel.urls.prefix(3) where answer == .OK { take(try? Data(contentsOf: url)) }
        }
        if let window, window.isVisible { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    /// For the menu of a menu bar app, or a Dock menu that the app has already.
    static func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Report a Bug"), action: #selector(ReportTarget.open), keyEquivalent: "")
        item.target = target
        return item
    }
    static func dockMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(menuItem())
        return menu
    }
    /// For an AppKit app, in `applicationDidFinishLaunching`. A SwiftUI app uses `PublikReportCommands`.
    static func addToHelpMenu() {
        if NSApp.helpMenu == nil, let bar = NSApp.mainMenu {
            let place = bar.addItem(withTitle: "Help", action: nil, keyEquivalent: "")
            place.submenu = NSMenu(title: String(localized: "Help"))
            NSApp.helpMenu = place.submenu
        }
        NSApp.helpMenu?.addItem(menuItem())
    }
    /// Puts the button at the top right of an AppKit view.
    static func addButton(to view: NSView) { pin(NSHostingView(rootView: BugButton()), to: view, right: 16, top: 12) }
    /// The button for the title bar of an AppKit window (the view of an NSToolbarItem).
    static func barButton() -> NSView { NSHostingView(rootView: BugButton(bar: true)) }

    // MARK: iPhone and iPad

    #else
    fileprivate static weak var controller: ReportPage?
    static let shortcutType = "publik.report-a-bug"

    private static var scene: UIWindowScene? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return all.first { $0.activationState == .foregroundActive } ?? all.first { $0.activationState == .foregroundInactive }
    }
    /// The controller that the person sees now, or nil while the app starts or a page opens or closes.
    private static var top: UIViewController? {
        var top = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top, top.viewIfLoaded?.window != nil, !top.isBeingPresented, !top.isBeingDismissed else { return nil }
        return top
    }

    /// Shows the page: the full screen on iPhone, a sheet on iPad. While the app starts, it waits up to 10 seconds for a window.
    static func present() { present(tries: 40) }
    private static func present(tries: Int) {
        if controller?.presentingViewController != nil { return }
        guard let top else {
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { present(tries: tries - 1) } }
            return
        }
        let page = ReportPage(rootView: ReportView())
        page.modalPresentationStyle = top.traitCollection.userInterfaceIdiom == .pad ? .formSheet : .fullScreen
        page.overrideUserInterfaceStyle = top.traitCollection.userInterfaceStyle
        controller = page
        top.present(page, animated: true)
    }

    static func close() { controller?.presentingViewController?.dismiss(animated: true) }

    private static weak var stepPage: StepPage?

    /// The step for a UIKit app, one time: call it in `viewDidLoad` of the first main page. It waits until the page is in front and nothing lies over it.
    /// A SwiftUI app uses `.publikFeedbackStep()`.
    static func showStepOnce(in page: UIViewController) {
        Task { [weak page] in await waitForStep { page.map { openStep(on: $0) } } }
    }

    fileprivate static func openStep() -> Bool { scene?.keyWindow?.rootViewController.map { openStep(on: $0) } ?? false }
    private static func openStep(on page: UIViewController) -> Bool {
        guard stepPage == nil, page.viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
              page.presentedViewController == nil, !page.isBeingPresented, !page.isBeingDismissed else { return false }
        let step = StepPage(rootView: FeedbackStep { closeStep(send: $0) })
        step.modalPresentationStyle = page.traitCollection.userInterfaceIdiom == .pad ? .formSheet : .fullScreen
        step.overrideUserInterfaceStyle = page.traitCollection.userInterfaceStyle
        stepPage = step
        page.present(step, animated: true)
        return true
    }
    fileprivate static func closeStep(send: Bool) {
        stepSeen()
        stepPage?.presentingViewController?.dismiss(animated: true) { if send { present() } }
    }
    /// For a link or a widget that opens another page: an open step goes away first, not seen, and `then` runs. `ready: false` until then, so the step comes again later.
    /// The page of the report goes away too. Its text stays.
    static func stepAside(then: @escaping () -> Void) {
        guard let page = stepPage as UIViewController? ?? controller, let parent = page.presentingViewController else { return then() }
        if page.isBeingPresented || page.isBeingDismissed { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { stepAside(then: then) } }
        stepPage?.aside = true
        parent.dismiss(animated: false, completion: then)
    }

    /// The picker runs outside of the app, so it needs no photo permission.
    fileprivate static func pick() {
        var setup = PHPickerConfiguration()
        setup.filter = .images
        setup.selectionLimit = 3 - draft.pictures.count
        let picker = PHPickerViewController(configuration: setup)
        picker.delegate = target
        top?.present(picker, animated: true)
    }

    /// The long press on the icon. True when the item is the item of the bug report.
    @discardableResult static func handle(_ item: UIApplicationShortcutItem?) -> Bool {
        guard item?.type == shortcutType else { return false }
        present()
        return true
    }

    /// Puts the button at the top right of a UIKit page.
    static func addButton(to page: UIViewController) {
        let button = UIHostingController(rootView: BugButton())
        page.addChild(button)
        button.view.backgroundColor = .clear
        pin(button.view, to: page.view, right: 12, top: 4)
        button.didMove(toParent: page)
    }
    #endif

    #if os(macOS)
    private typealias Box = NSView
    #else
    private typealias Box = UIView
    #endif
    private static func pin(_ button: Box, to view: Box, right: CGFloat, top: CGFloat) {
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([button.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -right),
                                     button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: top)])
    }
}

// MARK: The icon of the app

@MainActor private final class ReportTarget: NSObject {
    @objc func open() { PublikReport.present() }
}

/// "Report a Bug" in the Help menu of a SwiftUI app: `.commands { PublikReportCommands() }`.
struct PublikReportCommands: Commands {
    @MainActor var body: some Commands { CommandGroup(after: .help) { Button("Report a Bug") { PublikReport.present() } } }
}

#if os(macOS)
/// For a SwiftUI app with no app delegate: `@NSApplicationDelegateAdaptor(PublikReportAppDelegate.self) private var publikReport`.
final class PublikReportAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { PublikReport.dockMenu() }
}

/// The text field keeps Escape and Tab for itself, but the page must work with the keyboard only.
/// It also takes a dropped picture as the path of the file, so it gives up drag and drop, and the page gets the picture.
private final class ReportWindow: NSWindow {
    var escape: () -> Void = { PublikReport.close() }

    override func sendEvent(_ event: NSEvent) {
        let text = firstResponder as? NSTextView
        if text?.isFieldEditor == false { text?.unregisterDraggedTypes() }
        if event.type == .keyDown, text?.hasMarkedText() != true {
            if event.keyCode == 53 { return escape() }
            if event.keyCode == 48, text?.isFieldEditor == false { return event.modifierFlags.contains(.shift) ? selectPreviousKeyView(nil) : selectNextKeyView(nil) }
        }
        super.sendEvent(event)
    }
}
#else
/// The page with the keys of a hardware keyboard: Escape closes, Command-Return sends, Return presses Done.
/// It gets them only while it, or a field in it, has the keyboard. So it takes the keyboard when no field has it.
private final class ReportPage: UIHostingController<ReportView> {
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        for end in [UITextView.textDidEndEditingNotification, UITextField.textDidEndEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(takeKeyboard), name: end, object: nil)
        }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        takeKeyboard()
    }

    /// Takes the keyboard when no field has it. It waits one turn, because the next field gets the keyboard after the last one lost it.
    @objc func takeKeyboard() {
        DispatchQueue.main.async { [self] in
            if presentedViewController == nil, !isBeingDismissed, focus(in: view) == nil { becomeFirstResponder() }
        }
    }
    private func focus(in view: UIView) -> UIView? {
        view.isFirstResponder ? view : view.subviews.lazy.compactMap { self.focus(in: $0) }.first
    }

    override var keyCommands: [UIKeyCommand]? {
        if (focus(in: view) as? UITextInput)?.markedTextRange != nil { return nil } // Japanese, Chinese: the keys belong to the word
        var keys = [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closePage)),
                    UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(sendReport))]
        if PublikReport.draft.state == .sent { keys.append(UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(closePage))) }
        keys.forEach { $0.wantsPriorityOverSystemBehavior = true } // before the text field and the focus system
        return keys
    }
    @objc private func closePage() { dismiss(animated: true) } // with the photo picker open, this closes only the picker
    @objc private func sendReport() { PublikReport.draft.send() }
}

/// The step with the keys of a hardware keyboard: Escape and Return do the same as "Got It".
private final class StepPage: UIHostingController<FeedbackStep> {
    var aside = false
    override var canBecomeFirstResponder: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed, !aside { PublikReport.stepSeen() } // iPad: a touch outside of the card, or a swipe down
    }
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand.inputEscape, "\r"].map {
            let key = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(ok))
            key.wantsPriorityOverSystemBehavior = true
            return key
        }
    }
    @objc private func ok() { PublikReport.closeStep(send: false) }
}

extension ReportTarget: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { PublikReport.controller?.takeKeyboard() }
        PublikReport.add(results.map(\.itemProvider))
    }
}

/// For a SwiftUI app with no app delegate: `@UIApplicationDelegateAdaptor(PublikReportAppDelegate.self) private var publikReport`.
final class PublikReportAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        PublikReport.handle(options.shortcutItem)
        let setup = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { setup.delegateClass = PublikReportSceneDelegate.self }
        return setup
    }
}
final class PublikReportSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(PublikReport.handle(item))
    }
}
#endif

// MARK: The report

/// The text stays here when the page closes, until it is sent.
@MainActor private final class ReportDraft: ObservableObject {
    enum State { case writing, sending, sent }
    nonisolated static let least = 10, most = 4000
    @Published var text = ""
    @Published var email = ""
    @Published var pictures: [PublikReport.Picture] = []
    @Published var state = State.writing
    @Published var error: String?
    @Published var details = ""
    @Published var key: String?

    var ready: Bool { state == .writing && text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count >= Self.least }

    func open() {
        if state == .sent { state = .writing }
        details = PublikReport.details
        Task { key = await PublikReport.installKey()?.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func send() {
        guard ready else { return }
        (state, error) = (.sending, nil)
        Task {
            error = await PublikReport.post(text: text, details: details, email: email.trimmingCharacters(in: .whitespaces), pictures: pictures.map(\.jpeg), key: key)
            if error == nil { (text, pictures, state) = ("", [], .sent) } else { state = .writing }
            say(error ?? String(localized: "Report sent"))
        }
    }

    /// For the screen reader.
    private func say(_ words: String) {
        #if os(macOS)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        #else
        UIAccessibility.post(notification: .announcement, argument: words)
        #endif
    }
}

// MARK: The views

/// The look of the page and of the step. An app with its own design changes it here.
private enum Look {
    #if os(macOS)
    static let paper = Color(.windowBackgroundColor), field = Color(.textBackgroundColor)
    #else
    static let paper = Theme.paper, field = Theme.paperRaised
    #endif
    /// The step only: the same as on the app's own first pages.
    static let title = Theme.display(30), text = Theme.body(17), strong = Theme.body(17, .bold)
    static let button = Theme.display(18, .bold), buttonHeight: CGFloat = 58
}

/// The round button. In a navigation bar or a toolbar: `BugButton(bar: true)`.
struct BugButton: View {
    #if os(macOS)
    static let plain = Color(.controlBackgroundColor)
    private let touch: CGFloat = 0
    #else
    static let plain = Theme.paperRaised
    private let touch: CGFloat = 44
    #endif
    var bar = false
    var ink = Theme.ink, surface = BugButton.plain

    /// The bars of iOS 26 and macOS 26 draw a round glass under each button. A second circle in it looks wrong.
    private var circle: Double {
        #if compiler(>=6.2)
        if bar, #available(iOS 26, macOS 26, *) { return 0 }
        #endif
        return 1
    }

    var body: some View {
        let size: CGFloat = bar ? 32 : 36
        Button { PublikReport.present() } label: {
            Image(systemName: "ladybug").font(.system(size: 17)).foregroundColor(ink)
                .frame(width: size, height: size)
                .background(Circle().fill(surface).opacity(circle)).overlay(Circle().strokeBorder(ink.opacity(0.15 * circle)))
                .frame(minWidth: touch, minHeight: touch).contentShape(Rectangle())
                .fixedSize() // a tight column (a menu bar panel) must not squeeze it to the height of a text line
        }
        .buttonStyle(.plain).accessibilityLabel("Report a Bug")
        #if os(macOS)
        .help("Report a Bug")
        #endif
    }
}

extension View {
    /// Puts the button at the top right, under the safe area. `show: false` hides it, for example while a video fills the screen.
    func publikBugButton(show: Bool = true, ink: Color = Theme.ink, surface: Color = BugButton.plain) -> some View {
        overlay(alignment: .topTrailing) {
            #if os(macOS)
            if show { BugButton(ink: ink, surface: surface).padding(.trailing, 16).padding(.top, 12) }
            #else
            if show { BugButton(ink: ink, surface: surface).padding(.trailing, 12).padding(.top, 4) } // the round part is 4 px smaller on each side
            #endif
        }
    }
}

/// The page. `PublikReport.present()` shows it. An app that shows it in a sheet of its own gives `close`.
@MainActor struct ReportView: View {
    @ObservedObject private var draft = PublikReport.draft
    private let header: Bool, close: () -> Void
    private let shape = RoundedRectangle(cornerRadius: 12)
    private let paper = Look.paper, field = Look.field
    #if os(macOS)
    private let inset: CGFloat = 0
    #else
    private let inset: CGFloat = 8
    #endif

    init(header: Bool = true, close: (() -> Void)? = nil) {
        self.header = header
        self.close = close ?? { PublikReport.close() }
    }

    var body: some View {
        VStack(spacing: 0) {
            if header {
                Text("Report a Bug").font(.headline).frame(maxWidth: .infinity, minHeight: 52).accessibilityAddTraits(.isHeader)
                    .overlay(alignment: .leading) {
                        Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).frame(width: 52, height: 52).contentShape(Rectangle()) }
                            .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
                    }
            }
            if draft.state == .sent { sent } else { ScrollView { form.disabled(draft.state == .sending) } }
            Divider()
            footer
        }
        .background(paper).tint(.primary)
        .onAppear { draft.open() }
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { PublikReport.add($0) }
        .accessibilityAction(.escape, close)
        #if os(macOS)
        .frame(width: 480, height: 640)
        #endif
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What went wrong, or what is your idea?").font(.headline)
            TextEditor(text: Binding(get: { draft.text }, set: { draft.text = PublikReport.cut($0, ReportDraft.most) }))
                .font(.body).noBackground().frame(height: 132).accessibilityLabel("What went wrong, or what is your idea?")
                .overlay(alignment: .topLeading) {
                    if draft.text.isEmpty {
                        Text("What did you do? What happened? What do you want to see?").font(.body).foregroundColor(.secondary)
                            .padding(.leading, 5).padding(.top, inset).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 12 - inset)
                .background(field).clipShape(shape).overlay(shape.strokeBorder(Color.primary.opacity(0.25)))

            Text("Screenshots (optional)").font(.headline).padding(.top, 12)
            HStack(spacing: 20) {
                ForEach(Array(draft.pictures.enumerated()), id: \.element.id) { i, picture in
                    Image(decorative: picture.image, scale: 1).resizable().scaledToFill().frame(width: 72, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).allowsHitTesting(false)
                        .overlay(alignment: .topTrailing) {
                            Button { draft.pictures.removeAll { $0.id == picture.id } } label: {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                                    .background(Circle().fill(paper)).overlay(Circle().strokeBorder(Color.primary.opacity(0.25)))
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).offset(x: 18, y: -18).accessibilityLabel("Remove Screenshot \(i + 1)")
                        }
                }
                if draft.pictures.count < 3 {
                    Button { PublikReport.pick() } label: {
                        Image(systemName: "plus").font(.system(size: 18)).foregroundColor(.secondary).frame(width: 72, height: 96)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.35), style: StrokeStyle(dash: [4]))).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Add Screenshot")
                    #if os(macOS)
                    Text("Or drag a picture here.").font(.callout).foregroundColor(.secondary)
                    #endif
                }
            }

            Text("Email (optional)").font(.headline).padding(.top, 12)
            TextField("Email (optional)", text: $draft.email, prompt: Text("We will respond to you within 24 hours").foregroundColor(.secondary))
                .textFieldStyle(.plain).font(.body).disableAutocorrection(true).onSubmit { draft.send() }
                .accessibilityLabel("Email (optional)") // with a prompt, iOS gives the screen reader only the prompt
                #if !os(macOS)
                .keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).submitLabel(.send)
                #endif
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(field).clipShape(shape).overlay(shape.strokeBorder(Color.primary.opacity(0.25)))

            VStack(alignment: .leading, spacing: 4) {
                Text("Also sent:")
                Text(verbatim: draft.details).textSelection(.enabled)
                if draft.key != nil { Text("Your publik key. With it we can answer to your publik account.") }
            }
            .font(.footnote).foregroundColor(.secondary).padding(.top, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }

    private var sent: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 52, weight: .light)).padding(.bottom, 8).accessibilityHidden(true)
            Text("Report sent").font(.title2.weight(.semibold))
            Text("Thank you. It is now with the people who build \(PublikReport.appName).").foregroundColor(.secondary).multilineTextAlignment(.center)
            if !draft.email.trimmingCharacters(in: .whitespaces).isEmpty { Text("We will respond to you within 24 hours.").foregroundColor(.secondary).multilineTextAlignment(.center) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = draft.error { Label { Text(verbatim: error) + Text(" ") + Text("Your text stays here.") } icon: { Image(systemName: "exclamationmark.triangle") }.font(.callout) }
            if draft.state == .sent {
                Button("Done", action: close).buttonStyle(BigButton(paper: paper)).keyboardShortcut(.defaultAction)
            } else {
                Button(draft.state == .sending ? "Sending..." : "Send Report") { draft.send() }
                    .buttonStyle(BigButton(paper: paper)).keyboardShortcut(.return, modifiers: .command).disabled(!draft.ready).opacity(draft.ready ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// The step "Found a bug? Have an idea?". An app with its own first pages shows it as the last one, only while `PublikReport.stepDue` is true:
/// `FeedbackStep(ok: "Continue") { send in goHome(); if send { PublikReport.present() } }`. All other apps use `.publikFeedbackStep()`.
@MainActor struct FeedbackStep: View {
    private let words = PublikReport.step, ok: String, close: (_ send: Bool) -> Void

    init(ok: String? = nil, close: @escaping (_ send: Bool) -> Void) {
        self.ok = ok ?? PublikReport.step.ok
        self.close = { PublikReport.stepSeen(); close($0) }
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 24) {
            text
            HStack(spacing: 12) { buttons }
        }
        .padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true).background(Look.paper)
        #else
        VStack(spacing: 0) {
            GeometryReader { page in
                ScrollView { text.padding(24).frame(maxWidth: .infinity, minHeight: page.size.height) } // it scrolls only when the text is very large
            }
            VStack(spacing: 10) { buttons }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Look.paper)
        .accessibilityAction(.escape) { close(false) }
        #endif
    }

    private var text: some View {
        VStack(spacing: 14) {
            Image(systemName: "ladybug").font(.system(size: 27)).foregroundColor(.primary).frame(width: 56, height: 56)
                .background(Circle().fill(BugButton.plain)).overlay(Circle().strokeBorder(Color.primary.opacity(0.15))).accessibilityHidden(true)
            Text(verbatim: words.title).font(Look.title).accessibilityAddTraits(.isHeader)
            Text(verbatim: words.text).font(Look.text)
            Text(verbatim: words.answer).font(Look.strong)
        }
        .foregroundColor(.primary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var buttons: some View {
        Button(words.send) { close(true) }.buttonStyle(BigButton(paper: Look.paper, second: true, font: Look.button, height: Look.buttonHeight))
        Button(ok) { close(false) }.buttonStyle(BigButton(paper: Look.paper, font: Look.button, height: Look.buttonHeight)).keyboardShortcut(.defaultAction)
    }
}

extension View {
    /// Shows the step "Found a bug? Have an idea?" one time for each install. Put it on the first main page after the sign-in.
    /// `ready` is false while a task runs or a page of the app is about to open. A sheet, an alert or a full-screen page: the step waits by itself.
    func publikFeedbackStep(ready: Bool = true) -> some View {
        task(id: ready) { if ready { await PublikReport.waitForStep { PublikReport.openStep() } } }
    }
}

private extension View {
    /// The text editor has a background of its own. It shows as a second box when `field` has another color.
    @ViewBuilder func noBackground() -> some View {
        if #available(iOS 16, macOS 13, *) { scrollContentBackground(.hidden) } else { self }
    }
}

private struct BigButton: ButtonStyle {
    let paper: Color
    var second = false, font = Font.body.weight(.semibold), height: CGFloat = 46
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(font).foregroundColor(second ? .primary : paper).frame(maxWidth: .infinity, minHeight: height)
            .background(Capsule().fill(second ? paper : Color.primary)).overlay(Capsule().strokeBorder(Color.primary.opacity(second ? 0.35 : 0)))
            .contentShape(Capsule()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}
