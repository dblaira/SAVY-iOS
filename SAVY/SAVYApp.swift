import SwiftUI
import UIKit

enum SavyRuntime {
    static var isTesting: Bool {
        ProcessInfo.processInfo.arguments.contains("SAVY_UI_TEST_UNLOCKED")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || NSClassFromString("XCTest.XCTestCase") != nil
    }
}

final class SavyAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !SavyRuntime.isTesting {
            application.registerForRemoteNotifications()
            // The Watch sends recordings here to have their words written out (watch capture kit).
            WatchCapturePhoneLink.shared.activate()
        }
        return true
    }
}

@main
struct SAVYApp: App {
    @UIApplicationDelegateAdaptor(SavyAppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = "light"

    init() {
        SavyTypography.performAudit()
        NotificationScheduler.configurePresentation()
    }

    var body: some Scene {
        let scheme: ColorScheme = appearance == "dark" ? .dark : .light
        WindowGroup {
            RootView(
                initialSection: ProcessInfo.processInfo.arguments.contains("SAVY_UI_TEST_OPEN_REMINDERS")
                    ? .reminders
                    : .now
            )
                .preferredColorScheme(scheme)
                .environment(\.colorScheme, scheme)
                .onAppear {
                    Self.applyWindowStyle(appearance)
                    #if targetEnvironment(macCatalyst)
                    SavyMacWindow.configure()
                    #endif
                }
                .onChange(of: appearance) { _, newValue in
                    Self.applyWindowStyle(newValue)
                }
        }
    }

    @MainActor
    private static func applyWindowStyle(_ appearance: String) {
        let style: UIUserInterfaceStyle = appearance == "dark" ? .dark : .light
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
        #if targetEnvironment(macCatalyst)
        if let appClass = NSClassFromString("NSApplication") as? NSObject.Type,
           let appearanceClass = NSClassFromString("NSAppearance") as? NSObject.Type {
            let sharedApp = appClass.perform(NSSelectorFromString("sharedApplication"))?.takeUnretainedValue()
            let appearanceName = appearance == "dark" ? "NSAppearanceNameDarkAqua" : "NSAppearanceNameAqua"
            let nsAppearance = appearanceClass.perform(
                NSSelectorFromString("appearanceNamed:"),
                with: appearanceName as NSString
            )?.takeUnretainedValue()
            if let sharedApp = sharedApp as? NSObject, let nsAppearance {
                sharedApp.perform(NSSelectorFromString("setAppearance:"), with: nsAppearance)
            }
        }
        #endif
    }
}
