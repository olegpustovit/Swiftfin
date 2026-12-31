//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI

/// Snapshots persistent track choices at an item transition, before the old item is detached.
/// Stream indexes belong to one media source and must be matched again for the next episode.
struct MediaPlaybackContinuation: Codable {

    private let itemID: String
    private let seriesID: String
    private var audio: MediaStream?
    private var subtitle: MediaStream?
    private var subtitlesOff: Bool

    init?(
        item: BaseItemDto,
        source: MediaSourceInfo,
        audioStreamIndex: Int?,
        subtitleStreamIndex: Int?,
        configuration: UserConfiguration?
    ) {
        guard item.type == .episode,
              let itemID = item.id,
              !itemID.isEmpty,
              let seriesID = item.seriesID,
              !seriesID.isEmpty else { return nil }

        self.itemID = itemID
        self.seriesID = seriesID

        let streams = source.mediaStreams ?? []
        audio = configuration?.isRememberAudioSelections == true
            ? streams.first { $0.type == .audio && $0.index == audioStreamIndex && ($0.index ?? -1) >= 0 }
            : nil
        subtitle = configuration?.isRememberSubtitleSelections == true
            ? streams.first { $0.type == .subtitle && $0.index == subtitleStreamIndex && ($0.index ?? -1) >= 0 }
            : nil
        subtitlesOff = configuration?.isRememberSubtitleSelections == true && subtitleStreamIndex == -1

        guard audio != nil || subtitle != nil || subtitlesOff else { return nil }
    }

    static func recording(
        _ previous: Self?,
        item: BaseItemDto,
        source: MediaSourceInfo,
        audio audioIndex: Int?,
        subtitle subtitleIndex: Int?
    ) -> Self? {
        var configuration = UserConfiguration()
        configuration.isRememberAudioSelections = true
        configuration.isRememberSubtitleSelections = true
        guard var updated = Self(
            item: item,
            source: source,
            audioStreamIndex: audioIndex,
            subtitleStreamIndex: subtitleIndex,
            configuration: configuration
        ) else { return previous }

        if previous?.seriesID == updated.seriesID {
            updated.audio = updated.audio ?? previous?.audio
            if subtitleIndex == nil || (updated.subtitle == nil && !updated.subtitlesOff) {
                updated.subtitle = previous?.subtitle
                updated.subtitlesOff = previous?.subtitlesOff ?? false
            }
        }
        return updated
    }

    func selection(
        for item: BaseItemDto,
        in source: MediaSourceInfo,
        includeCurrentEpisode: Bool = false
    ) -> (audio: Int?, subtitle: Int?) {
        guard item.type == .episode, item.seriesID == seriesID, includeCurrentEpisode || item.id != itemID else { return (nil, nil) }

        return (
            audio.flatMap { match($0, in: source, defaultIndex: source.defaultAudioStreamIndex) },
            subtitlesOff ? -1 : subtitle.flatMap { match($0, in: source, defaultIndex: source.defaultSubtitleStreamIndex) }
        )
    }

    private func match(_ previous: MediaStream, in source: MediaSourceInfo, defaultIndex: Int?) -> Int? {
        let language = languageCode(previous.language)
        let previousLabels = labels(previous)
        let previousCommentary = isCommentary(previousLabels)
        let candidates = (source.mediaStreams ?? []).compactMap { stream -> (MediaStream, Set<String>)? in
            guard stream.type == previous.type,
                  let index = stream.index,
                  index >= 0,
                  stream.type != .audio || stream.isExternal != true,
                  stream.type != .subtitle || stream.deliveryMethod != .drop,
                  (stream.isForced == true) == (previous.isForced == true) else { return nil }

            let candidateLabels = labels(stream)
            guard previous.type != .audio || isCommentary(candidateLabels) == previousCommentary else { return nil }

            if let language {
                return languageCode(stream.language) == language ? (stream, candidateLabels) : nil
            }

            // Untagged tracks need a descriptive match. Reusing an index or codec alone can select another language.
            let hasMatchingLabel = !previousLabels.isEmpty && previousLabels == candidateLabels
            return languageCode(stream.language) == nil && hasMatchingLabel ? (stream, candidateLabels) : nil
        }

        return candidates.enumerated()
            .min { lhs, rhs in
                func rank(_ candidate: (MediaStream, Set<String>), offset: Int) -> [Int] {
                    let (stream, candidateLabels) = candidate
                    let shared = previousLabels.intersection(candidateLabels).count
                    let combined = previousLabels.union(candidateLabels).count
                    let nameScore = combined == 0 ? 0 : shared * 1000 / combined
                    return
                        [
                            (previous.isHearingImpaired == true) == (stream.isHearingImpaired == true) ? 0 : 1,
                            sameLanguageVariant(previous.language, stream.language) ? 0 : 1,
                            sameLabel(previous.title, stream.title) ? 0 : 1,
                            -nameScore,
                            sameLabel(previous.displayTitle, stream.displayTitle) ? 0 : 1,
                            previous.channels == stream.channels ? 0 : 1,
                            sameLabel(previous.codec, stream.codec) ? 0 : 1,
                            stream.index == defaultIndex ? 0 : 1,
                            stream.isDefault == true ? 0 : 1,
                            offset
                        ]
                }

                return rank(lhs.element, offset: lhs.offset).lexicographicallyPrecedes(rank(rhs.element, offset: rhs.offset))
            }?.element
            .0
            .index
    }

    private func labels(_ stream: MediaStream) -> Set<String> {
        let ignored: Set<String> = [
            "subrip",
            "srt",
            "ass",
            "ssa",
            "pgs",
            "webvtt",
            "aac",
            "ac3",
            "eac3",
            "dts",
            "flac",
            "external",
            "default"
        ]
        let label = (stream.title ?? stream.displayTitle ?? "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return Set(label.split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(ignored)
    }

    private func isCommentary(_ labels: Set<String>) -> Bool {
        labels.contains("commentary") || labels.contains("commentaries")
    }

    private func sameLanguageVariant(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == rhs }

        return Locale.canonicalLanguageIdentifier(from: lhs) == Locale.canonicalLanguageIdentifier(from: rhs)
    }

    private func sameLabel(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs = lhs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !lhs.isEmpty,
              let rhs = rhs?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rhs.isEmpty else { return false }

        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    private func languageCode(_ identifier: String?) -> String? {
        guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !identifier.isEmpty else { return nil }

        // Canonicalize ISO 639-2 bibliographic aliases (such as dut/nld) before asking for an alpha-2 code.
        let canonical = Locale.canonicalLanguageIdentifier(from: identifier)
        guard let code = Locale.Language(identifier: canonical).languageCode,
              code.identifier != "und",
              code.identifier != "zxx" else { return nil }

        return code.identifier(.alpha2) ?? code.identifier(.alpha3)
    }
}
