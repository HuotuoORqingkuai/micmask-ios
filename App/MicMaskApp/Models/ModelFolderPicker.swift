import SwiftUI
import UniformTypeIdentifiers

// 选择音色模型目录（含 hubert.onnx / generator.onnx / 可选 index.bin / spk.bin）。
// 选中后立刻回调，由 AppConfig 复制到全局可读目录，不依赖 security scope 跨进程。
struct ModelFolderPicker: UIViewControllerRepresentable {
    // 在 security scope 仍有效时回调，闭包内完成文件复制
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: ModelFolderPicker
        init(_ parent: ModelFolderPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            guard url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            parent.onPick(url)
        }
    }
}
