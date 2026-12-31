//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import ImageIO
import JellyfinAPI
import UniformTypeIdentifiers
import XCTest

/// Compiles the production timeline, replay window, and track map into the test runner.
/// These tests exercise the same code shipped in the app, without network or UI timing.
final class PlaybackRegressionTests: XCTestCase {

    func testEpisodeTrackMemorySurvivesRenumberingAndKeepsRegionalSubtitle() throws {
        let first = BaseItemDto(id: "episode-1", seriesID: "show", type: .episode)
        let second = BaseItemDto(id: "episode-2", seriesID: "show", type: .episode)
        let audio = MediaStream(channels: 6, index: 2, language: "eng", title: "Original Mix 5.1", type: .audio)
        let subtitle = MediaStream(codec: "subrip", index: 4, language: "por", title: "Português (Brasil)", type: .subtitle)
        let firstSource = MediaSourceInfo(mediaStreams: [audio, subtitle])
        let recordedAudio = MediaPlaybackContinuation.recording(nil, item: first, source: firstSource, audio: 2, subtitle: nil)
        let updated = try XCTUnwrap(MediaPlaybackContinuation.recording(
            recordedAudio,
            item: first,
            source: firstSource,
            audio: nil,
            subtitle: 4
        ))
        let restored = try JSONDecoder().decode(MediaPlaybackContinuation.self, from: JSONEncoder().encode(updated))

        let secondSource = MediaSourceInfo(mediaStreams: [
            MediaStream(channels: 6, index: 1, language: "eng", title: "Director Commentary", type: .audio),
            MediaStream(channels: 6, index: 7, language: "en", title: "Original Mix", type: .audio),
            MediaStream(codec: "subrip", index: 3, language: "por", title: "Português (Portugal)", type: .subtitle),
            MediaStream(codec: "ass", index: 9, language: "por", title: "Português - Brasil", type: .subtitle),
        ])
        let selection = restored.selection(for: second, in: secondSource)
        XCTAssertEqual(selection.audio, 7)
        XCTAssertEqual(selection.subtitle, 9)
    }

    func testEpisodeTrackMemoryKeepsOffAndDoesNotCrossShows() throws {
        let episode = BaseItemDto(id: "episode", seriesID: "show", type: .episode)
        let other = BaseItemDto(id: "other", seriesID: "other-show", type: .episode)
        let source = MediaSourceInfo(mediaStreams: [MediaStream(index: 1, language: "eng", type: .subtitle)])
        let remembered = try XCTUnwrap(MediaPlaybackContinuation.recording(nil, item: episode, source: source, audio: nil, subtitle: -1))
        XCTAssertEqual(remembered.selection(for: episode, in: source, includeCurrentEpisode: true).subtitle, -1)
        XCTAssertNil(remembered.selection(for: other, in: source, includeCurrentEpisode: true).subtitle)
    }

    func testContinueWatchingPrefersResumeAndIncludesNextEpisodeAfterCompletion() {
        let current = BaseItemDto(id: "current", seriesID: "show", type: .episode)
        let next = BaseItemDto(id: "next", seriesID: "show", type: .episode)
        let otherNext = BaseItemDto(id: "other", seriesID: "other-show", type: .episode)
        let movie = BaseItemDto(id: "movie", type: .movie)
        let premiere = BaseItemDto(id: "premiere", indexNumber: 1, parentIndexNumber: 1, seriesID: "unstarted", type: .episode)
        let missing = BaseItemDto(id: "missing", locationType: .virtual, seriesID: "missing-show", type: .episode)
        let during = ContinueWatchingSelection.merge(
            resumed: [movie, current],
            upcoming: [next, otherNext, missing, premiere],
            item: { $0 }
        )
        XCTAssertEqual(during.compactMap(\.id), ["movie", "current", "other"])
        let finished = ContinueWatchingSelection.merge(resumed: [movie], upcoming: [next, otherNext], item: { $0 })
        XCTAssertEqual(finished.compactMap(\.id), ["movie", "next", "other"])
    }

    func testLegacySubtitleClockUsesTransportStreamForAVC() throws {
        var profile = DeviceProfile()
        profile.directPlayProfiles = [DirectPlayProfile(container: "mp4", type: .video, videoCodec: "h264")]
        profile.subtitleProfiles = [SubtitleProfile(format: "vtt", method: .hls)]
        profile.transcodingProfiles = [TranscodingProfile(
            protocol: .hls,
            audioCodec: "aac,alac,ac3",
            container: "mp4",
            enableSubtitlesInManifest: true,
            type: .video,
            videoCodec: "hevc,h264"
        )]
        let subtitles = MediaStream(isTextSubtitleStream: true, type: .subtitle)
        let avc = MediaSourceInfo(mediaStreams: [MediaStream(codec: "h264", type: .video), subtitles])

        let legacy = NativeSubtitleHLS.compatibleProfile(profile, serverVersion: "12.4.0", mediaSource: avc)
        let transcode = try XCTUnwrap(legacy.transcodingProfiles?.first)
        XCTAssertEqual(transcode.container, "ts")
        XCTAssertEqual(transcode.videoCodec, "h264")
        XCTAssertEqual(transcode.audioCodec, "aac,ac3")
        XCTAssertEqual(legacy.directPlayProfiles, profile.directPlayProfiles)

        let fixed = NativeSubtitleHLS.compatibleProfile(profile, serverVersion: "13.0.0", mediaSource: avc)
        XCTAssertEqual(fixed.transcodingProfiles, profile.transcodingProfiles)

        let hevc = MediaSourceInfo(mediaStreams: [MediaStream(codec: "hevc", type: .video), subtitles])
        let legacyHEVC = NativeSubtitleHLS.compatibleProfile(profile, serverVersion: "12.4.0", mediaSource: hevc)
        XCTAssertEqual(legacyHEVC.transcodingProfiles, profile.transcodingProfiles)
    }

    func testChapterArtworkDownsamplesAndPreservesAspectRatio() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 1920,
            height: 1080,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let original = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(original, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let thumbnail = try XCTUnwrap(ChapterArtwork.thumbnail(from: original as Data, maximumPixelSize: 320))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(thumbnail as CFData, nil))
        let result = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(result.width, 320)
        XCTAssertEqual(result.height, 180)
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
    }

    func testChapterArtworkRejectsInvalidDataAndSize() {
        XCTAssertNil(ChapterArtwork.thumbnail(from: Data("invalid".utf8)))
        XCTAssertNil(ChapterArtwork.thumbnail(from: Data(), maximumPixelSize: 0))
    }

    func testRapidSeeksCoalesceAndKeepLatestDisplayedTarget() throws {
        var timeline = PlaybackTimeline()
        timeline.observe(.seconds(50))
        timeline.requestSeek(to: .seconds(40), duration: .seconds(180))
        timeline.requestSeek(to: .seconds(30), duration: .seconds(180))
        let first = try XCTUnwrap(timeline.beginSeek())
        XCTAssertEqual(first.target, .seconds(30))

        timeline.requestSeek(to: .seconds(80), duration: .seconds(180))
        timeline.observe(.seconds(49))
        XCTAssertNil(timeline.beginSeek())
        XCTAssertEqual(timeline.displayed, .seconds(80))
        XCTAssertTrue(timeline.completeSeek(first.id, position: .seconds(30)))
        XCTAssertEqual(timeline.displayed, .seconds(80))

        let second = try XCTUnwrap(timeline.beginSeek())
        XCTAssertTrue(timeline.completeSeek(second.id, position: .seconds(80)))
        XCTAssertNil(timeline.pending)
        XCTAssertEqual(timeline.displayed, .seconds(80))
    }

    func testOldSeekCompletionCannotAffectReplacementItem() throws {
        var timeline = PlaybackTimeline()
        timeline.requestSeek(to: .seconds(50), duration: nil)
        let old = try XCTUnwrap(timeline.beginSeek())
        timeline.reset(position: .seconds(10))
        timeline.requestSeek(to: .seconds(20), duration: nil)
        let current = try XCTUnwrap(timeline.beginSeek())
        XCTAssertFalse(timeline.completeSeek(old.id, position: .seconds(50)))
        XCTAssertEqual(timeline.inFlight, current)
        XCTAssertEqual(timeline.observed, .seconds(10))
        XCTAssertEqual(timeline.displayed, .seconds(20))
    }

    func testSeekFailureRestoresObservedPosition() throws {
        var timeline = PlaybackTimeline()
        timeline.observe(.seconds(15))
        timeline.requestSeek(to: .seconds(90), duration: nil)
        let request = try XCTUnwrap(timeline.beginSeek())
        timeline.observe(.seconds(16))
        XCTAssertTrue(timeline.completeSeek(request.id, position: nil))
        XCTAssertEqual(timeline.displayed, .seconds(16))
        XCTAssertNil(timeline.pending)
        XCTAssertNil(timeline.inFlight)
    }

    func testSeekClampsToMediaBounds() throws {
        var timeline = PlaybackTimeline()
        timeline.observe(.seconds(10))
        timeline.requestSeek(to: .seconds(-50), duration: .seconds(120))
        XCTAssertEqual(timeline.displayed, .zero)
        timeline.requestSeek(to: .seconds(500), duration: .seconds(120))
        XCTAssertEqual(timeline.displayed, .seconds(120))
        let request = try XCTUnwrap(timeline.beginSeek())
        timeline.requestSeek(to: .seconds(500), duration: .seconds(120))
        XCTAssertEqual(timeline.pending?.id, request.id)
    }

    func testReplayWaitsForCurrentCueButNotFollowingCue() {
        let first = SubtitleCue(text: "Current sentence", track: 1)
        let next = SubtitleCue(text: "Next sentence", track: 1)
        var replay = SkipBackSubtitles(from: .seconds(50), to: .seconds(40))
        XCTAssertFalse(replay.hasFinished(at: .seconds(49), cues: [first]))
        XCTAssertFalse(replay.hasFinished(at: .seconds(50), cues: [first]))
        XCTAssertFalse(replay.hasFinished(at: .seconds(51), cues: [first, next]))
        XCTAssertTrue(replay.hasFinished(at: .seconds(52), cues: [next]))
    }

    func testReplayHasBoundedDurationEvenWithStuckCaption() {
        var short = SkipBackSubtitles(from: .seconds(12), to: .seconds(10))
        XCTAssertEqual(short.end, .seconds(20))
        XCTAssertTrue(short.hasFinished(at: .seconds(20), cues: []))
        var long = SkipBackSubtitles(from: .seconds(100), to: .seconds(10))
        XCTAssertEqual(long.end, .seconds(40))
        let cue = SubtitleCue(text: "Stuck caption")
        XCTAssertFalse(long.hasFinished(at: .seconds(40), cues: [cue]))
        XCTAssertTrue(long.hasFinished(at: .seconds(45), cues: [cue]))
    }

    func testReplayDistinguishesSameTextOnDifferentTracks() {
        var replay = SkipBackSubtitles(from: .seconds(20), to: .seconds(10))
        XCTAssertFalse(replay.hasFinished(at: .seconds(20), cues: [SubtitleCue(text: "Yes", track: 1)]))
        XCTAssertTrue(replay.hasFinished(at: .seconds(21), cues: [SubtitleCue(text: "Yes", track: 2)]))
    }

    func testTranscodeMapsOnlyNegotiatedAudio() {
        let streams = [
            MediaStream(index: 1, language: "eng", type: .audio),
            MediaStream(index: 2, language: "jpn", type: .audio),
        ]
        let available = MediaTrackIndexMap.avPlayerStreams(from: streams, isTranscoding: true, selectedAudioStreamIndex: 2)
        XCTAssertEqual(available.compactMap(\.index), [2])
        let map = MediaTrackIndexMap.build(from: streams, for: .transcode, selectedAudioStreamIndex: 2)
        XCTAssertNil(map.playerIndex(for: 1))
        XCTAssertEqual(map.playerIndex(for: 2), 0)
    }

    func testNativeSubtitleMappingExcludesSidecarsBurnInAndDroppedTracks() {
        let streams = [
            MediaStream(deliveryMethod: .embed, index: 3, type: .subtitle),
            MediaStream(deliveryMethod: .external, index: 4, type: .subtitle),
            MediaStream(deliveryMethod: .encode, index: 5, type: .subtitle),
            MediaStream(deliveryMethod: .drop, index: 6, type: .subtitle),
            MediaStream(deliveryMethod: .hls, index: 7, isExternal: true, type: .subtitle),
            MediaStream(index: 8, isExternal: true, type: .subtitle),
            MediaStream(index: -1, type: .subtitle),
        ]
        let available = MediaTrackIndexMap.avPlayerStreams(from: streams, isTranscoding: true, selectedAudioStreamIndex: 1)
        XCTAssertEqual(available.compactMap(\.index), [3, 7])
    }

    func testDirectPlayPreservesAudioOrderAndExcludesExternalAudio() {
        let streams = [
            MediaStream(index: 2, type: .audio),
            MediaStream(index: 9, isExternal: true, type: .audio),
            MediaStream(index: 5, type: .audio),
        ]
        let available = MediaTrackIndexMap.avPlayerStreams(from: streams, isTranscoding: false, selectedAudioStreamIndex: 5)
        XCTAssertEqual(available.compactMap(\.index), [2, 5])
        let map = MediaTrackIndexMap.build(from: streams, for: .directPlay, selectedAudioStreamIndex: 5)
        XCTAssertEqual(map.playerIndex(for: 2), 0)
        XCTAssertEqual(map.playerIndex(for: 5), 1)
        XCTAssertNil(map.playerIndex(for: 9))
        XCTAssertEqual(map.playerIndex(for: -1), -1)
    }
}
