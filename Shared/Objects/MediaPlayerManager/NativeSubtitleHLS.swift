//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI

/// Older Jellyfin releases send TS timestamps for WebVTT even when the video uses fMP4.
/// For SDR playback that can use AVC, request MPEG-TS so the server clocks agree.
/// Direct-play profiles and native HDR/HEVC playback keep their original capabilities.
enum NativeSubtitleHLS {

    static func compatibleProfile(
        _ profile: DeviceProfile,
        serverVersion: String?,
        mediaSource: MediaSourceInfo
    ) -> DeviceProfile {
        let majorVersion = serverVersion?.split(separator: ".").first.flatMap { Int($0) }
        guard (majorVersion ?? 0) < 13,
              profile.subtitleProfiles?.contains(where: { $0.method == .hls }) == true,
              mediaSource.mediaStreams?.contains(where: { $0.type == .subtitle && $0.isTextSubtitleStream == true }) == true,
              let video = mediaSource.mediaStreams?.first(where: { $0.type == .video }),
              video.videoRangeType == nil || video.videoRangeType == .sdr,
              video.dvProfile == nil
        else { return profile }

        var result = profile
        result.transcodingProfiles = profile.transcodingProfiles?.map { entry in
            let videoCodecs = entry.videoCodec?.split(separator: ",") ?? []
            guard entry.type == .video,
                  entry.protocol == .hls,
                  entry.container == "mp4",
                  entry.enableSubtitlesInManifest,
                  videoCodecs.contains("h264"),
                  video.codec == "h264" || (videoCodecs.first == "h264" && !videoCodecs.contains(Substring(video.codec ?? "")))
            else { return entry }

            // Apple HLS uses fMP4 for HEVC. Restrict this compatibility profile to AVC
            // and keep TS-compatible audio options in their original preference order.
            let audioCodecs = (entry.audioCodec?.split(separator: ",") ?? []).filter { ["aac", "ac3", "eac3"].contains($0) }
            guard !audioCodecs.isEmpty else { return entry }

            var compatible = entry
            compatible.container = "ts"
            compatible.videoCodec = "h264"
            compatible.audioCodec = audioCodecs.joined(separator: ",")
            return compatible
        }
        return result
    }
}
