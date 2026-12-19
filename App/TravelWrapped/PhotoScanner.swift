import Foundation
import Photos
import ImageIO
import TripCore

/// Reads the camera roll's metadata (never the pixels, except EXIF headers for a sample).
struct PhotoScanner {
    enum AccessResult { case full, limited, denied }

    static func requestAccess() async -> AccessResult {
        switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
        case .authorized: return .full
        case .limited: return .limited
        default: return .denied
        }
    }

    /// Fast pass: everything that comes straight off `PHAsset`, no image data loaded.
    func scan(from start: Date, to end: Date) -> [PhotoPoint] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
                                        start as NSDate, end as NSDate,
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]

        let albums = messagingAlbumMembership()
        var points: [PhotoPoint] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            guard let loc = asset.location, CLLocationCoordinate2DIsValid(loc.coordinate),
                  !(loc.coordinate.latitude == 0 && loc.coordinate.longitude == 0) else { return }
            points.append(PhotoPoint(
                id: asset.localIdentifier,
                date: asset.creationDate ?? loc.timestamp,
                coordinate: Coordinate(loc.coordinate.latitude, loc.coordinate.longitude),
                altitude: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
                speed: loc.speed >= 0 ? loc.speed : nil,
                isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                isFromSharedSource: asset.sourceType == .typeCloudShared,
                albumNames: albums[asset.localIdentifier] ?? []
            ))
        }
        return points
    }

    /// Asset id -> names of user albums that look like chat-app albums (WhatsApp, Telegram...).
    private func messagingAlbumMembership() -> [String: Set<String>] {
        let keywords = ForeignPhotoScorer.Config().messagingAlbumKeywords
        var result: [String: Set<String>] = [:]
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        collections.enumerateObjects { collection, _, _ in
            guard let title = collection.localizedTitle,
                  keywords.contains(where: { title.lowercased().contains($0) }) else { return }
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                result[asset.localIdentifier, default: []].insert(title)
            }
        }
        return result
    }

    /// Slow pass for a subset: EXIF camera make/model and the original filename.
    /// Used on an even sample (to learn the user's own devices) plus every suspicious photo.
    func enrich(_ points: inout [PhotoPoint], ids: Set<String>) async {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        var byID: [String: PHAsset] = [:]
        assets.enumerateObjects { a, _, _ in byID[a.localIdentifier] = a }

        for i in points.indices where ids.contains(points[i].id) {
            guard let asset = byID[points[i].id] else { continue }
            points[i].originalFilename = PHAssetResource.assetResources(for: asset).first?.originalFilename
            guard asset.mediaType == .image, let (make, model) = await exifCamera(asset) else { continue }
            points[i].cameraMake = make
            points[i].cameraModel = model
        }
    }

    private func exifCamera(_ asset: PHAsset) async -> (String?, String?)? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false  // local only: don't pull a year of originals from iCloud
        options.version = .original
        options.isSynchronous = false
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                      let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] else {
                    cont.resume(returning: nil); return
                }
                cont.resume(returning: (tiff[kCGImagePropertyTIFFMake] as? String, tiff[kCGImagePropertyTIFFModel] as? String))
            }
        }
    }
}
