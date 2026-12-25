import SwiftUI

/// New versions for iPhone. The website's files.json says which iPhone version is out; when it's newer than
/// this one, a message offers the install guide (the .ipa is installed again with Sideloadly or AltStore).
enum Update {
    static let page = URL(string: "https://zyrune-website.vercel.app/#iphone")!
    private static let list = URL(string: "https://zyrune-website.vercel.app/files.json")!

    /// The newer version's number, or nil.
    static func check() async -> String? {
        var r = URLRequest(url: list, timeoutInterval: 15)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, answer) = try? await URLSession.shared.data(for: r),
              ((answer as? HTTPURLResponse)?.statusCode ?? 0) == 200,
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let files = o["files"] as? [String: Any], let phone = files["iphone"] as? [String: Any],
              let fresh = phone["version"] as? String else { return nil }
        let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return newer(fresh, than: mine) ? fresh : nil
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let (p, q) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if p != q { return p > q }
        }
        return false
    }
}
