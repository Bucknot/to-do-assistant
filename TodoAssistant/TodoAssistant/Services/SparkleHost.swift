// SparkleHost wraps SPUStandardUpdaterController so it can be passed as an
// @EnvironmentObject to MenuBarView for the "Check for Updates..." action.
//
// NOTE: Sparkle is an SPM package dependency; it is only available when built
// via Xcode / xcodebuild (which resolves SPM packages automatically).
// The raw swiftc build in build.sh does NOT link Sparkle — all Sparkle usage
// is guarded with #if canImport(Sparkle) so that build continues to work.
//
// Dependency: Phase 1 network.client entitlement is required for Sparkle to
// fetch appcast.xml and download updates over HTTPS.

#if canImport(Sparkle)
import Sparkle
import Foundation

@MainActor
final class SparkleHost: ObservableObject {
    private(set) var updaterController: SPUStandardUpdaterController?

    /// Call once from applicationDidFinishLaunching.
    func start() {
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }
}
#endif
