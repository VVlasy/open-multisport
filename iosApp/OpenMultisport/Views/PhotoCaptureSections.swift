import PhotosUI
import SwiftUI
import Vision

/// Pick a face photo, preview it, and say whether a face was found in it.
///
/// Rendered as the two `Form` sections it always was, and shared by the Change
/// photo screen and the photo step of card setup, so those two cannot drift on
/// what counts as an acceptable picture. It owns the picking and the check; the
/// caller owns what happens to the photo afterwards, because that differs -
/// setup can skip it, a change cannot.
struct PhotoCaptureSections: View {
    @Binding var image: UIImage?
    @Binding var faceDetected: Bool?
    var onError: (String) -> Void = { _ in }

    @State private var item: PhotosPickerItem?
    @State private var showCamera = false

    var body: some View {
        Section("Choose a photo") {
            // The camera first: the photo this asks for is the holder's face,
            // and the usual answer to "we need your face" is to take one now.
            if CameraPicker.isAvailable {
                Button {
                    showCamera = true
                } label: {
                    Label(
                        image == nil ? "Take a photo" : "Take a different photo",
                        systemImage: "camera"
                    )
                }
            }

            PhotosPicker(selection: $item, matching: .images) {
                Label(
                    image == nil ? "Choose from library" : "Choose from library instead",
                    systemImage: "photo.on.rectangle"
                )
            }
            .onChange(of: item) { _, newItem in
                Task { await load(newItem) }
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { captured in
                image = captured
                faceDetected = nil
                Task { await check(captured) }
            }
            .ignoresSafeArea()
        }

        if let image {
            Section("Preview") {
                VStack(spacing: 12) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    FaceCheckLabel(faceDetected: faceDetected)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        image = nil
        faceDetected = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let picked = UIImage(data: data) else {
            onError("Could not load the selected image.")
            return
        }
        image = picked
        await check(picked)
    }

    /// Advisory only: the reader is a human reviewer, not Vision. A picture with
    /// no face found is warned about, never blocked outright.
    ///
    /// Off the main actor, because `perform` is synchronous and a `View` is
    /// main-actor isolated - run inline it froze the form for the length of the
    /// detection, and the "Checking for face" state never got a frame to appear
    /// in.
    private func check(_ image: UIImage) async {
        guard let cgImage = image.cgImage else {
            faceDetected = false
            return
        }
        faceDetected = await Task.detached(priority: .userInitiated) {
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                return !(request.results ?? []).isEmpty
            } catch {
                return false
            }
        }.value
    }
}

struct FaceCheckLabel: View {
    let faceDetected: Bool?

    var body: some View {
        switch faceDetected {
        case .some(true):
            Label("Face detected", systemImage: "face.smiling")
                .font(.footnote)
                .foregroundStyle(.green)
        case .some(false):
            Label("No face detected — the photo may be rejected", systemImage: "face.dashed")
                .font(.footnote)
                .foregroundStyle(.orange)
        case nil:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking for face…").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
