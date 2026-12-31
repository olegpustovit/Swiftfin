//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Navigation markers need small thumbnails, not full-resolution chapter images.
enum ChapterArtwork {

    static func thumbnail(from data: Data, maximumPixelSize: Int = 640) -> Data? {
        guard maximumPixelSize > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
        else { return nil }

        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }

        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }

        return result as Data
    }

    static func load(_ urls: [(Int, URL)]) async -> [Int: Data] {
        await withTaskGroup(of: (Int, Data?).self) { group in
            var remaining = urls.makeIterator()
            var artwork: [Int: Data] = [:]

            func enqueue(_ entry: (Int, URL)) {
                group.addTask {
                    guard !Task.isCancelled,
                          let (data, response) = try? await URLSession.shared.data(from: entry.1),
                          !Task.isCancelled,
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return (entry.0, nil) }

                    return (entry.0, thumbnail(from: data))
                }
            }

            // Bound downloads and image decoding even for titles with hundreds of chapters.
            for _ in 0 ..< 4 {
                if let entry = remaining.next() {
                    enqueue(entry)
                }
            }

            for await (offset, data) in group {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return [:]
                }

                if let data {
                    artwork[offset] = data
                }
                if let entry = remaining.next() {
                    enqueue(entry)
                }
            }
            return artwork
        }
    }
}
