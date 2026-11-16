import SwiftUI
import AppKit
import Combine
import FoundationModels
import UserNotifications
#if canImport(Sparkle)
import Sparkle
#endif

@main
struct TodoAssistantApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            #if canImport(Sparkle)
            MenuBarView()
                .environmentObject(appDelegate.panelController)
                .environmentObject(ProviderSettings.shared)
                .environmentObject(appDelegate.sparkleHost)
            #else
            MenuBarView()
                .environmentObject(appDelegate.panelController)
                .environmentObject(ProviderSettings.shared)
            #endif
        } label: {
            MenuBarExtraLabel()
        }
    }
}

private struct MenuBarExtraLabel: View {
    @ObservedObject private var settings = ProviderSettings.shared
    @ObservedObject private var ollamaManager = OllamaManager.shared

    private var ollamaBootInProgress: Bool {
        guard settings.selectedProvider == .ollama else { return false }
        switch ollamaManager.status {
        case .starting, .pulling:
            return true
        default:
            return false
        }
    }

    var body: some View {
        Image(systemName: ollamaBootInProgress ? "cpu" : "checkmark.circle")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(ollamaBootInProgress ? Color.orange : Color.primary)
            .accessibilityLabel(ollamaBootInProgress ? "Todo Assistant, Ollama starting" : "Todo Assistant")
    }
}

struct MenuBarView: View {
    @EnvironmentObject var panelController: PanelController
    @EnvironmentObject var settings: ProviderSettings
    #if canImport(Sparkle)
    // Accessed via AppDelegate; forwarded here for the Check for Updates action.
    @EnvironmentObject var sparkleHost: SparkleHost
    #endif

    var body: some View {
        Button("Show Assistant  \(settings.showPanelHotkey.displayString)") {
            panelController.togglePanel()
        }
        Button("Clear conversation") {
            panelController.clearChat()
        }
        Divider()
        Menu("Model: \(settings.selectedProvider.displayName)") {
            ForEach(ModelProviderKind.allCases) { kind in
                Button {
                    settings.selectedProvider = kind
                } label: {
                    if settings.selectedProvider == kind {
                        Text("\u{2713} \(kind.displayName)")
                    } else {
                        Text("  \(kind.displayName)")
                    }
                }
            }
        }
        Button("Settings...") {
            SettingsWindowController.shared.showSettings(settings: settings)
        }
        Divider()
        Button("Show Logs in Finder") {
            NSWorkspace.shared.selectFile(
                FileLogger.shared.logFileURL.path,
                inFileViewerRootedAtPath: FileLogger.logsDirectory.path
            )
        }
        Button("Show Crash Reports") {
            NSWorkspace.shared.open(FileLogger.crashReportsDirectory)
        }
        Button("Open Data Folder") {
            NSWorkspace.shared.open(FileLogger.dataDirectory)
        }
        #if canImport(Sparkle)
        Divider()
        Button("Check for Updates...") {
            sparkleHost.updaterController?.checkForUpdates(nil)
        }
        #endif
        Divider()
        Button("Quit Todo Assistant") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    lazy var panelController = PanelController()
    private var hotkeyManager: HotkeyManager?
    private var showPanelHotkeyObserver: NSObjectProtocol?
    private var apiServer: APIServer?

    #if canImport(Sparkle)
    let sparkleHost = SparkleHost()
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        AssistantNotifications.registerOnLaunch()

        // Register MetricKit crash reporter (payloads are delivered ~24h after crash).
        #if canImport(MetricKit)
        CrashReporter.register()
        #endif

        #if canImport(AppIntents)
        TodoShortcutsProvider.updateAppShortcutParameters()
        #endif

        Task {
            let tasks = (try? await TodoStore.shared.loadTasks()) ?? []
            await SpotlightIndexer.shared.indexTasks(tasks)
        }

        let settings = ProviderSettings.shared
        hotkeyManager = HotkeyManager { [weak self] in
            DispatchQueue.main.async {
                self?.panelController.togglePanel()
            }
        }
        hotkeyManager?.start(config: settings.showPanelHotkey)

        showPanelHotkeyObserver = NotificationCenter.default.addObserver(
            forName: .showPanelHotkeyDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hotkeyManager?.start(config: ProviderSettings.shared.showPanelHotkey)
            }
        }

        NotificationCenter.default.addObserver(
            forName: Notification.Name("TodoAssistant.showPanel"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.panelController.showPanel()
            }
        }

        if settings.ollamaAutoStart && settings.selectedProvider == .ollama {
            OllamaManager.shared.start()
        }

        #if canImport(Sparkle)
        sparkleHost.start()
        #endif

        apiServer = APIServer(storeVM: TodoStoreViewModel.shared)
        apiServer?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let showPanelHotkeyObserver {
            NotificationCenter.default.removeObserver(showPanelHotkeyObserver)
        }
        hotkeyManager?.stopListening()

        apiServer?.stop()

        if OllamaManager.shared.isManagedRunning {
            OllamaManager.shared.stop()
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let open = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == AssistantNotifications.openActionIdentifier
        if open {
            Task { @MainActor in
                guard let appDelegate = NSApplication.shared.delegate as? AppDelegate else { return }
                appDelegate.panelController.openPanelFromNotification()
            }
        }
        completionHandler()
    }
}
