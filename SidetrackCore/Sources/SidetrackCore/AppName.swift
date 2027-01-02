import Foundation

/// The app's name as riders see it. It is set once, as `APP_DISPLAY_NAME` in `Sidetrack/project.yml`;
/// the Info.plists and every text in the app and widgets follow it. Some stored identifiers keep the
/// old name, Aura: bundle ids, the iCloud container, the app group, `aura://` links. See docs/NAMING.md.
public enum AppName {
    /// The fallback is only reached outside an app bundle, as in the package tests.
    public static let display = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName")
        as? String ?? "Sidetrack"
}
