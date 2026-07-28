import Foundation

/// Locates K2Core's resource bundle without SwiftPM's generated `Bundle.module`.
///
/// `Bundle.module` is unusable for a shipped app, for two independent reasons:
///
/// 1. **It bakes in an absolute build path.** The generated accessor falls back to a literal
///    like `/Users/<whoever>/Documents/.../.build/release/K2RFID_K2Core.bundle`. On the machine
///    that built the app that path exists, so the app silently loads resources out of the
///    developer's source tree and appears to work. On anyone else's Mac it does not exist. A
///    shipped binary must never reach into a build directory.
///
/// 2. **It calls `fatalError` when the bundle is missing**, so a missing resource aborts the
///    process instead of surfacing as an error. `ColorTableError.resourceMissing` and
///    `MaterialDatabaseError` already exist to report exactly this — `Bundle.module` traps before
///    either can be returned, which made those cases unreachable.
///
/// This resolver searches the locations a bundle can legitimately occupy, in order, and returns
/// `nil` rather than trapping. Callers keep their own descriptive errors.
public enum K2CoreResources {

    /// SwiftPM names a target's resource bundle `<package>_<target>.bundle`.
    static let bundleName = "K2RFID_K2Core.bundle"

    /// Anchors `Bundle(for:)` to this module rather than the main executable.
    private final class BundleToken {}

    /// The resource bundle, or `nil` if it is genuinely absent.
    public static let bundle: Bundle? = locate()

    private static func locate() -> Bundle? {
        var candidates: [URL] = []

        // 1. Alongside this module's own resources. Correct when K2Core is a framework, and when
        //    resources were copied next to a test binary.
        let selfBundle = Bundle(for: BundleToken.self)
        if let resources = selfBundle.resourceURL {
            candidates.append(resources.appendingPathComponent(bundleName))
        }
        candidates.append(selfBundle.bundleURL.appendingPathComponent(bundleName))

        // 2. `Contents/Resources` of the running app — where `make-app.sh` installs it, and the
        //    conventional home for an app's resources. SwiftPM's own accessor omits this, which
        //    is why the shipped app could not find it.
        if let mainResources = Bundle.main.resourceURL {
            candidates.append(mainResources.appendingPathComponent(bundleName))
        }

        // 3. The app bundle root, which is where SwiftPM's accessor looks.
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))

        // 4. Next to the executable. This covers `swift run` and `swift test` during development
        //    WITHOUT hardcoding anything: the bundle sits beside the binary in .build. It is
        //    relative to whatever is actually running, so it cannot point into someone else's
        //    source tree.
        let executableDirectory = Bundle.main.executableURL?.deletingLastPathComponent()
        if let executableDirectory {
            candidates.append(executableDirectory.appendingPathComponent(bundleName))
        }

        for url in candidates {
            if let bundle = Bundle(url: url) { return bundle }
        }
        return nil
    }

    /// Where the resolver looked, for diagnostics. Useful in an error message, since "resource
    /// missing" is otherwise impossible to act on.
    public static var searchedDescription: String {
        bundleName + " not found in the app bundle"
    }

    /// Finds a resource, or `nil`. Never traps.
    public static func url(forResource name: String, withExtension ext: String) -> URL? {
        bundle?.url(forResource: name, withExtension: ext)
    }
}
