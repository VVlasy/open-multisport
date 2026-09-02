import PhotosUI
import SwiftUI
import Vision

/// Loading a picked photo, and deciding whether it has a face in it.
///
/// The two screens that ask for a photo - card setup and Change photo - draw
/// the step very differently: setup shows it inline in a checklist, the change
/// screen shows it as `Form` sections. Only the drawing differs, so only the
/// drawing is duplicated; what counts as an acceptable picture lives here, once.
enum FaceCheck {

    /// Decodes a `PhotosPicker` selection, or nil when it could not be read.
    static func load(_ item: PhotosPickerItem) async -> UIImage? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return UIImage(data: data)
    }

    /// What a check came back with.
    ///
    /// `unavailable` exists because Vision can fail to run at all - it throws
    /// `Could not create inference context` on the Simulator, and can on a
    /// device under load - and reporting that as "no face" accuses a photo of
    /// something nobody looked for.
    enum Result: Equatable { case found, notFound, unavailable }

    /// Advisory only: the reader is a human reviewer, not Vision. A picture
    /// with no face found is warned about, never blocked outright - nowhere in
    /// the app does this answer stop a photo being submitted.
    ///
    /// Two detectors, and either one counts. They disagree in both directions:
    /// landmark fitting can fail on a head turned away or behind glasses where
    /// the rectangle detector is confident, and - measured on a real photo -
    /// the rectangle detector can miss a face the landmark one finds. Since a
    /// "no" only ever produces a sentence of warning, the generous answer is
    /// the right one.
    ///
    /// Off the main actor, because `perform` is synchronous and a `View` is
    /// main-actor isolated - run inline it froze the screen for the length of
    /// the detection, and the "Checking for face" state never got a frame to
    /// appear in.
    static func check(_ image: UIImage) async -> Result {
        guard let cgImage = image.cgImage else { return .unavailable }
        // `cgImage` is the buffer as it was captured; which way is up lives in
        // `imageOrientation`, and Vision does not go looking for it. A portrait
        // photo from the camera is a landscape buffer, so without this the
        // detector is asked about a face lying on its side.
        let orientation = cgOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let landmarks = VNDetectFaceLandmarksRequest()
            let rectangles = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([landmarks, rectangles])
            } catch {
                return .unavailable
            }
            let found = !(landmarks.results ?? []).isEmpty || !(rectangles.results ?? []).isEmpty
            return found ? .found : .notFound
        }.value
    }

    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
