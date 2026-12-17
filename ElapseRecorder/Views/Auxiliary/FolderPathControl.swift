import AppKit
import SwiftUI

struct FolderPathControl: NSViewRepresentable {
    let url: URL
    let openFolder: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(openFolder: openFolder)
    }

    func makeNSView(context: Context) -> NSPathControl {
        let control = NSPathControl()
        control.pathStyle = .standard
        control.backgroundColor = .clear
        // Dropping a folder must not change the capture location without the move prompt.
        control.isEditable = false
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.target = context.coordinator
        control.action = #selector(Coordinator.openComponent(_:))
        return control
    }

    func updateNSView(_ control: NSPathControl, context: Context) {
        context.coordinator.openFolder = openFolder
        control.isEnabled = context.environment.isEnabled
        if control.url != url {
            control.url = url
            control.toolTip = url.path
        }
    }

    final class Coordinator: NSObject {
        var openFolder: (URL) -> Void

        init(openFolder: @escaping (URL) -> Void) {
            self.openFolder = openFolder
        }

        @objc
        func openComponent(_ control: NSPathControl) {
            guard let folder = control.clickedPathItem?.url else { return }
            openFolder(folder)
        }
    }
}
