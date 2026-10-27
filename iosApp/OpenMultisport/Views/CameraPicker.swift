import SwiftUI
import UIKit

/// The system camera, as a sheet.
///
/// SwiftUI has no camera equivalent of `PhotosPicker`, so this is the UIKit
/// controller wrapped. Front camera by default, for the holder's face; the
/// card editor asks for the rear one, to photograph a code on plastic.
struct CameraPicker: UIViewControllerRepresentable {
    var camera: UIImagePickerController.CameraDevice = .front
    var onCapture: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    /// False on a simulator and on any device without a camera, where
    /// presenting this would show an empty black sheet with no way out.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.cameraDevice = UIImagePickerController.isCameraDeviceAvailable(camera)
            ? camera
            : (camera == .front ? .rear : .front)
        controller.allowsEditing = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (UIImage) -> Void
        private let dismiss: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            // `.originalImage` rather than `.editedImage`: editing is off, and
            // asking for the edited one on a picker that never edits returns nil.
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}
