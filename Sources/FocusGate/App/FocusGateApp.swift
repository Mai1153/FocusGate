import SwiftUI
import AppKit

@main
struct FocusGateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("FocusGate", id: WindowOpener.mainWindowID) {
            MainView()
                .environmentObject(store)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 960, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// Lets non-SwiftUI code (app delegate, notifications) open the main window.
final class WindowOpener {
    static let shared = WindowOpener()
    static let mainWindowID = "main"

    var openMain: (() -> Void)?
    private var pending = false

    func register(_ open: @escaping () -> Void) {
        openMain = open
        if pending {
            pending = false
            DispatchQueue.main.async { self.open() }
        }
    }

    func open() {
        NSApp.activate()
        if let openMain {
            openMain()
        } else {
            pending = true
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var store: AppStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: store.hasActiveSession ? "hourglass" : (store.isQuitBlocked ? "lock.shield.fill" : "shield.lefthalf.filled"))
            .onAppear {
                WindowOpener.shared.register {
                    openWindow(id: WindowOpener.mainWindowID)
                    NSApp.activate()
                }
            }
    }
}
