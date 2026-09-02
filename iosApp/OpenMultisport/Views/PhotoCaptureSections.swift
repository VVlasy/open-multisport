import PhotosUI
import SwiftUI

/// Pick a face photo, preview it, and say whether a face was found in it.
///
/// Rendered as the two `Form` sections it always was, and shared by the Change
/// photo screen and the photo step of card setup, so those two cannot drift on
/// what counts as an acceptable picture. It owns the picking and the check; the
/// caller owns what happens to the photo afterwards. The picking and the face
/// check themselves live in `FaceCheck`, shared with the setup flow, which
/// draws the same step inline rather than as sections.
struct PhotoCaptureSections: View {
    @Binding var image: UIImage?
    @Binding var faceDetected: FaceCheck.Result?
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
                        image == nil ? L("Take a photo") : L("Take a different photo"),
                        systemImage: "camera"
                    )
                }
            }

            PhotosPicker(selection: $item, matching: .images) {
                Label(
                    image == nil ? L("Choose from library") : L("Choose from library instead"),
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
                Task { faceDetected = await FaceCheck.check(captured) }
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
        guard let picked = await FaceCheck.load(item) else {
            onError(L("Could not load the selected image."))
            return
        }
        image = picked
        faceDetected = await FaceCheck.check(picked)
    }
}

struct FaceCheckLabel: View {
    let faceDetected: FaceCheck.Result?

    var body: some View {
        switch faceDetected {
        case .found:
            Label("Face detected", systemImage: "face.smiling")
                .font(.footnote)
                .foregroundStyle(.green)
        case .notFound:
            Label("No face found — you can still send it, but it may be rejected", systemImage: "face.dashed")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .unavailable:
            // Said plainly rather than dressed up as a verdict: the check did
            // not run, so nothing has been decided about the photo.
            Label("Couldn't check this photo for a face", systemImage: "questionmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case nil:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking for face…").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
