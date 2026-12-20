import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct MediaPicker: NSViewRepresentable {
    var onPick: (URL) -> Void
    var allowedTypes: [UTType] = [.image]

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "选择照片", target: context.coordinator, action: #selector(Coordinator.openPicker))
        button.bezelStyle = .rounded
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, allowedTypes: allowedTypes)
    }

    final class Coordinator: NSObject {
        let onPick: (URL) -> Void
        let allowedTypes: [UTType]

        init(onPick: @escaping (URL) -> Void, allowedTypes: [UTType]) {
            self.onPick = onPick
            self.allowedTypes = allowedTypes
        }

        @objc func openPicker() {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.allowedContentTypes = allowedTypes
            panel.begin { result in
                if result == .OK, let url = panel.urls.first {
                    DispatchQueue.main.async {
                        self.onPick(url)
                    }
                }
            }
        }
    }
}
