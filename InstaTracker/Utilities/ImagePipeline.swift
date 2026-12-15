import Foundation
import SwiftUI
import ImageIO
#if canImport(UIKit)
@preconcurrency import UIKit
#endif

enum ImagePipeline {
#if canImport(UIKit)
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
#endif

    static func optimizedPhotoData(
        from data: Data,
        maxDimension: CGFloat = 1400,
        maxBytes: Int = 700_000
    ) -> Data {
#if canImport(UIKit)
        return autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return data
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return data
            }
            let image = UIImage(cgImage: cgImage)
            var output = image.jpegData(compressionQuality: 0.78) ?? data
            if output.count > maxBytes {
                output = image.jpegData(compressionQuality: 0.58) ?? output
            }
            return output
        }
#else
        return data
#endif
    }

#if canImport(UIKit)
    static func cachedThumbnailImage(cacheKey: String) -> UIImage? {
        cache.object(forKey: NSString(string: cacheKey))
    }

    static func thumbnailUIImage(
        from data: Data,
        cacheKey: String,
        maxPixelSize: CGFloat = 240
    ) -> UIImage? {
        autoreleasepool {
            let key = NSString(string: cacheKey)
            if let cached = cache.object(forKey: key) {
                return cached
            }

            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCache: false,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize)
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let uiImage = UIImage(cgImage: cgImage)
            let pixelCost = Int(uiImage.size.width * uiImage.size.height * uiImage.scale * uiImage.scale * 4)
            cache.setObject(uiImage, forKey: key, cost: max(pixelCost, 1))
            return uiImage
        }
    }
#endif

    static func thumbnailImage(
        from data: Data,
        cacheKey: String,
        maxPixelSize: CGFloat = 240
    ) -> Image? {
#if canImport(UIKit)
        guard let uiImage = thumbnailUIImage(from: data, cacheKey: cacheKey, maxPixelSize: maxPixelSize) else {
            return nil
        }
        return Image(uiImage: uiImage)
#else
        return nil
#endif
    }

    static func clearThumbnailCache() {
#if canImport(UIKit)
        cache.removeAllObjects()
#endif
    }
}

struct CachedThumbnailView: View {
    let imageData: Data?
    let cacheKey: String
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
#if canImport(UIKit)
    @State private var thumbnail: UIImage?
#endif

    init(
        imageData: Data?,
        cacheKey: String,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat = 10
    ) {
        self.imageData = imageData
        self.cacheKey = cacheKey
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        Group {
#if canImport(UIKit)
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
#else
            placeholder
#endif
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: thumbnailTaskID) {
            await loadThumbnail()
        }
    }

    private var thumbnailTaskID: String {
        "\(cacheKey)|\(imageData?.count ?? 0)|\(Int(width.rounded()))x\(Int(height.rounded()))"
    }

    private func loadThumbnail() async {
#if canImport(UIKit)
        guard let imageData else {
            thumbnail = nil
            return
        }

        if let cached = ImagePipeline.cachedThumbnailImage(cacheKey: cacheKey) {
            thumbnail = cached
            return
        }

        let maxPixelSize = max(width, height) * 2
        let key = cacheKey
        let loaded = await Task.detached(priority: .utility) {
            ImagePipeline.thumbnailUIImage(
                from: imageData,
                cacheKey: key,
                maxPixelSize: maxPixelSize
            )
        }.value
        guard !Task.isCancelled else { return }
        thumbnail = loaded
#endif
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(.gray.opacity(0.2))
            .overlay {
                Image(systemName: "photo")
                    .foregroundStyle(.gray)
            }
    }
}
