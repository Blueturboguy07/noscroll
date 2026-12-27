# On the runner only: log lines in the app, to see which calls iOS makes.
import pathlib
f = pathlib.Path('ios/NoScroll/Publik/PublikReport.swift'); s = f.read_text()
def put(a, b):
    global s
    assert s.count(a) == 1, (s.count(a), a); s = s.replace(a, b)
put('        guard item?.type == shortcutType else { return false }\n', '        NSLog("BUGLOG handle %@", item?.type ?? "nil")\n        guard item?.type == shortcutType else { return false }\n')
start = '''        for x in application.openSessions {
            let c: AnyClass? = x.configuration.delegateClass; var n: UInt32 = 0; var names: [String] = []
            if let c, let l = class_copyMethodList(c, &n) { names = (0..<Int(n)).map { NSStringFromSelector(method_getName(l[$0])) }; free(l) }
            NSLog("BUGLOG launch: kept session, name=%@ class=%@ methods=%@", x.configuration.name ?? "nil", c.map { NSStringFromClass($0) } ?? "nil", names.joined(separator: " "))
        }
        NSLog("BUGLOG launch: sessions=%d report=%@ api=%@", application.openSessions.count, PublikReport.address.absoluteString, Publik.origin)
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: nil) { n in
            let d = (n.object as? UIScene)?.delegate
            NSLog("BUGLOG willConnect note: info=%@ delegate=%@ takes shortcut=%d", String(describing: n.userInfo), String(describing: d.map { type(of: $0) }), d?.responds(to: #selector(UIWindowSceneDelegate.windowScene(_:performActionFor:completionHandler:))) == true ? 1 : 0)
        }
'''
mark = '''final class PublikReportAppDelegate: NSObject, UIApplicationDelegate {
'''
i = s.index('#else\n/// The page with the keys'); head, tail = s[:i], s[i:]
if 'didFinishLaunchingWithOptions' in tail:
    j = tail.index('didFinishLaunchingWithOptions'); k = tail.index('{\n', j) + 2; tail = tail[:k] + start + tail[k:]
else:
    tail = tail.replace(mark, mark + '    func application(_ application: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {\n' + start + '        return true\n    }\n')
s = head + tail
put('        PublikReport.handle(options.shortcutItem)\n        let setup', '        NSLog("BUGLOG configurationForConnecting shortcut=%@", options.shortcutItem?.type ?? "nil")\n        PublikReport.handle(options.shortcutItem)\n        let setup')
put('focus(in: view) == nil { becomeFirstResponder() }', 'focus(in: view) == nil { let took = becomeFirstResponder(); NSLog("BUGLOG the page takes the keyboard: %d", took ? 1 : 0) }')
put('        return keys\n', '        NSLog("BUGLOG keyCommands %d, focus %@", keys.count, focus(in: view).map { String(describing: type(of: $0)) } ?? "none, page \\(isFirstResponder)")\n        return keys\n')
put('@objc private func closePage() { dismiss', '@objc private func closePage() { NSLog("BUGLOG key: close"); dismiss')
put('@objc private func sendReport() { PublikReport', '@objc private func sendReport() { NSLog("BUGLOG key: send"); PublikReport')
put('    @objc private func closePage() {', '''    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for k in presses.compactMap(\\.key) { NSLog("BUGLOG press: code %ld flags %ld", k.keyCode.rawValue, k.modifierFlags.rawValue) }
        super.pressesBegan(presses, with: event)
    }
    @objc private func closePage() {''')
put('            error = await PublikReport.post(', '            NSLog("BUGLOG send: start"); defer { NSLog("BUGLOG send: end, %@", error ?? "sent") }\n            error = await PublikReport.post(')
f.write_text(s)
