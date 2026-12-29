import Foundation

/// Which tab is his, and the address that takes it to a client. The browser
/// itself is not started: nothing here touches a real one.
@main struct JarvisWindowTests {
    static func main() {
        var failed = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "  ✓ \(name)" : "  ✗ \(name)")
            if !ok { failed += 1 }
        }
        func tab(_ id: String, _ url: String, type: String = "page") -> [String: Any] {
            ["id": id, "type": type, "url": url, "webSocketDebuggerUrl": "ws://127.0.0.1:9223/devtools/page/\(id)"]
        }
        let far = URL(string: "https://jarvis.example.net:8420")!
        func his(_ tabs: [String: Any]..., at base: URL? = nil) -> String? { JarvisWindow.page(of: base ?? far, in: tabs)?.id }

        check("he runs here", ["http://127.0.0.1:8420", "http://localhost:8420", "http://[::1]:8420"].allSatisfy { JarvisWindow.isHere(URL(string: $0)!) })
        check("he runs elsewhere", !JarvisWindow.isHere(far) && !JarvisWindow.isHere(URL(string: "http://192.168.0.9:8420")!))

        check("his tab is found", his(tab("a", "https://mail.example.com/"), tab("b", "https://jarvis.example.net:8420/")) == "b")
        check("the one used last comes first", his(tab("a", "https://jarvis.example.net:8420/"), tab("b", "https://jarvis.example.net:8420/")) == "a")
        check("already at a client, it is still his", his(tab("a", "https://jarvis.example.net:8420/#cliente=1")) == "a")
        check("the same machine at another door is not him", his(tab("a", "http://jarvis.example.net:8787/"), tab("b", "https://jarvis.example.net/")) == nil)
        check("nor is another page of his", his(tab("a", "https://jarvis.example.net:8420/manual.html")) == nil)
        check("nor a frame or a worker", his(tab("a", "https://jarvis.example.net:8420/", type: "worker")) == nil)
        check("nor a site that only looks like him", his(tab("a", "https://jarvis.example.net.evil.example:8420/"), tab("b", "https://evil.example/?u=https://jarvis.example.net:8420/")) == nil)
        check("a door that goes without saying", his(tab("a", "https://jarvis.example.net/"), at: URL(string: "https://jarvis.example.net:443")!) == "a")
        check("no tabs, no page", his() == nil)

        check("the address of a client", JarvisWindow.address(far, at: "cliente=ab-1").absoluteString == "https://jarvis.example.net:8420/#cliente=ab-1")
        check("and of the page alone", JarvisWindow.address(far, at: "").absoluteString == "https://jarvis.example.net:8420/")
        check("what is sent to the page stays a text", JarvisWindow.quoted("a\"; alert(1); \"") == "\"a\\\"; alert(1); \\\"\"")

        print(failed == 0 ? "\nJarvis's window: all good" : "\n\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
