//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import CryptoKit
import Foundation
import TVServices
import UIKit

final class ContentProvider: TVTopShelfContentProvider {

    private struct Feed: Codable {

        let Items: [Item]
    }

    private struct Item: Codable {

        let Id: String
        let Name: String?
        let SeriesId: String?
        let SeriesName: String?
        let IndexNumber: Int?
        let ParentIndexNumber: Int?
        let LocationType: String?
        let ImageTags: [String: String]?
        let BackdropImageTags: [String]?
        let UserData: UserData?

        struct UserData: Codable {

            let PlaybackPositionTicks: Int?
            let PlayedPercentage: Double?
            let Played: Bool?
        }
    }

    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        guard let account = try? TopShelfAccount.load() else { return nil }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let items: [Item]
        do {
            async let resumed = feed("UserItems/Resume", account: account, session: session)
            async let upcoming = feed("Shows/NextUp", account: account, session: session, extra: [
                URLQueryItem(name: "enableResumable", value: "false"),
            ])
            let resumeItems = try await resumed
            let nextItems = await (try? upcoming) ?? []
            var ids = Set<String>()
            var series = Set<String>()
            var merged = resumeItems.filter {
                ids.insert($0.Id).inserted && ($0.SeriesId.map { series.insert($0).inserted } ?? true)
            }
            for item in nextItems where ids.insert(item.Id).inserted {
                guard item.LocationType != "Virtual",
                      item.UserData?.Played != true,
                      !(item.ParentIndexNumber == 1 && item.IndexNumber == 1),
                      item.SeriesId.map({ series.insert($0).inserted }) ?? true else { continue }

                merged.append(item)
            }
            items = Array(merged.filter { !account.hiddenIDs.contains($0.SeriesId ?? $0.Id) }.prefix(10))
            if let cache = cacheURL(account: account), let data = try? JSONEncoder().encode(items) {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cache, options: .atomic)
            }
        } catch {
            guard let cache = cacheURL(account: account),
                  let data = try? Data(contentsOf: cache),
                  let cached = try? JSONDecoder().decode([Item].self, from: data) else { return nil }

            items = cached.filter { !account.hiddenIDs.contains($0.SeriesId ?? $0.Id) }
        }
        guard !items.isEmpty else { return nil }

        var artwork = [String: URL]()
        await withTaskGroup(of: (String, URL?).self) { group in
            for item in items {
                group.addTask { await (item.Id, self.image(for: item, account: account, session: session)) }
            }
            for await (id, url) in group {
                artwork[id] = url
            }
        }

        let placeholder = placeholderImage()
        pruneArtwork(keeping: Set(artwork.values).union(placeholder.map { [$0] } ?? []))

        let shelf = items.compactMap { item -> TVTopShelfSectionedItem? in
            guard let display = account.link(kind: "item", itemID: item.Id),
                  let play = account.link(kind: "play", itemID: item.Id) else { return nil }

            let result = TVTopShelfSectionedItem(identifier: "\(account.serverID).\(account.userID).\(item.Id)")
            if let series = item.SeriesName, let season = item.ParentIndexNumber, let episode = item.IndexNumber {
                result.title = "\(series) · S\(season), E\(episode) · \(item.Name ?? "")"
            } else {
                result.title = item.Name
            }
            result.imageShape = .hdtv
            result.playbackProgress = min(1, max(0, (item.UserData?.PlayedPercentage ?? 0) / 100))
            result.setImageURL(artwork[item.Id] ?? placeholder, for: [.screenScale1x, .screenScale2x])
            result.displayAction = TVTopShelfAction(url: display)
            result.playAction = TVTopShelfAction(url: play)
            return result
        }
        let section = TVTopShelfItemCollection(items: shelf)
        section.title = NSLocalizedString("nextUp", value: "Up Next", comment: "Top Shelf section")
        return TVTopShelfSectionedContent(sections: [section])
    }

    private func feed(_ path: String, account: TopShelfAccount, session: URLSession, extra: [URLQueryItem] = []) async throws -> [Item] {
        let query = [
            URLQueryItem(name: "userId", value: account.userID),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "mediaTypes", value: "Video"),
            URLQueryItem(name: "enableUserData", value: "true"),
            URLQueryItem(name: "fields", value: "PrimaryImageAspectRatio"),
        ] + extra
        guard let url = account.apiURL(path: path, query: query) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.setValue(account.token, forHTTPHeaderField: "X-Emby-Token")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else { throw URLError(.badServerResponse) }

        return try JSONDecoder().decode(Feed.self, from: data).Items
    }

    private func cacheURL(account: TopShelfAccount) -> URL? {
        let key = SHA256.hash(data: Data("\(account.serverID).\(account.userID)".utf8)).map { String(format: "%02x", $0) }.joined()
        return TopShelfAccount.cacheDirectory?.appendingPathComponent("feed-\(key).json")
    }

    private func placeholderImage() -> URL? {
        guard let url = TopShelfAccount.cacheDirectory?.appendingPathComponent("placeholder.jpg") else { return nil }

        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 450)).image { context in
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 450))
            UIImage(systemName: "play.rectangle.fill")?
                .withTintColor(.lightGray, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: 300, y: 150, width: 200, height: 150))
        }
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }

        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }

    /// The extension runs under a tight memory/disk budget. Keep current artwork
    /// and discard the oldest unused images when its cache exceeds 50 MB.
    private func pruneArtwork(keeping retained: Set<URL>) {
        guard let directory = TopShelfAccount.cacheDirectory,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
              ) else { return }

        let images = files.filter { $0.pathExtension == "jpg" }.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }

            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = images.reduce(0) { $0 + $1.1 }
        for (url, size, _) in images.sorted(by: { $0.2 < $1.2 }) where total > 50 * 1024 * 1024 && !retained.contains(url) {
            if (try? FileManager.default.removeItem(at: url)) != nil {
                total -= size
            }
        }
    }

    private func image(for item: Item, account: TopShelfAccount, session: URLSession) async -> URL? {
        let type = item.ImageTags?["Thumb"] != nil ? "Thumb" : (item.BackdropImageTags?.isEmpty == false ? "Backdrop" : "Primary")
        let tag = item.ImageTags?[type] ?? item.BackdropImageTags?.first ?? ""
        let identity = "\(account.serverID).\(item.Id).\(type).\(tag)"
        let key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let cache = TopShelfAccount.cacheDirectory?.appendingPathComponent("\(key).jpg") else { return nil }

        if FileManager.default.fileExists(atPath: cache.path) {
            return cache
        }
        guard let url = account.apiURL(path: "Items/\(item.Id)/Images/\(type)", query: [
            URLQueryItem(name: "maxWidth", value: "800"),
            URLQueryItem(name: "quality", value: "85"),
        ]) else { return nil }

        do {
            var request = URLRequest(url: url)
            request.setValue(account.token, forHTTPHeaderField: "X-Emby-Token")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200 ..< 300).contains(http.statusCode),
                  UIImage(data: data) != nil else { return nil }

            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cache, options: .atomic)
            return cache
        } catch { return nil }
    }
}
