import Foundation

/// Canonical user-facing copy reused across screens, so the same claim is never
/// reworded in two places (and unable to drift apart).
enum Copy {
    /// Aura's free / independent / unaffiliated identity note.
    static let independenceNote = "CubeAura is a free, independent community tool for the AirCube, with no locked features. It is not affiliated with StuckAtPrototype, the maker of the AirCube."

    /// What a tip funds.
    static let tipFundingNote = "Tips support development costs for CubeAura."

    /// Caption for the device's on-flash aggregate history (min / average / max).
    static let deviceAggregateCaption = "Min, average, and max stored on the device flash."

    /// Copyright line shown in the About section; mirrors Info.plist's
    /// NSHumanReadableCopyright (keep both in sync).
    static let copyright = "Copyright © 2026 Ryleigh Newman"

    /// Terms of Use for the auto-renewable subscription. Apple's standard EULA is
    /// a valid, hosted default that apps may point at (App Store guideline 3.1.2).
    static let termsOfUseURL =
        URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// Privacy Policy, hosted on the project's GitHub Pages site (source lives in
    /// `Store/privacy.html`, served from the ryleighnewman.github.io repo at
    /// /cubeaura/privacy). CubeAura collects no data, so the page is short. This
    /// URL is also entered in App Store Connect at submission.
    static let privacyPolicyURL =
        URL(string: "https://ryleighnewman.github.io/cubeaura/privacy")!
}
