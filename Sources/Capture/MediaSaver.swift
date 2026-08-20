import Photos
import UIKit

enum MediaSaver {
    static func save(image: CGImage, completion: @escaping (Bool) -> Void) {
        let ui = UIImage(cgImage: image)
        guard let data = ui.jpegData(compressionQuality: 0.92) else { completion(false); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: data, options: nil)
            }) { ok, _ in
                DispatchQueue.main.async { completion(ok) }
            }
        }
    }

    static func save(videoURL: URL, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
            }) { ok, _ in
                try? FileManager.default.removeItem(at: videoURL)
                DispatchQueue.main.async { completion(ok) }
            }
        }
    }
}
