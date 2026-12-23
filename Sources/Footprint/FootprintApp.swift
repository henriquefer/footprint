import FootprintCore
import SwiftUI

@main
struct FootprintApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Footprint", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 540)
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Disk") {
                Button("Scan") { model.scanCurrentScreen() }
                    .keyboardShortcut("r")
                Button("Stop") { model.stopCurrentScreen() }
                    .keyboardShortcut(".")
                Divider()
                Button("Enclosing Folder") { model.currentDisk?.openParent() }
                    .keyboardShortcut(.upArrow)
                    .disabled(model.currentDisk?.canOpenParent != true)
            }
            CommandGroup(before: .toolbar) {
                ForEach(Array(model.screens.prefix(9).enumerated()), id: \.element) { index, screen in
                    Button(model.title(of: screen)) { model.screen = screen }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
            }
        }
    }
}
