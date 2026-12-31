//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

@main
struct CheckWebVTT {

    static func main() throws {
        let source = "\u{FEFF}" + """
        WEBVTT generated captions
        X-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:900000

        NOTE ignored block
        00:01.000 --> 00:20.000
        not a cue

        STYLE
        ::cue { color: lime }

        named cue
        00:01.000 --> 00:10.000 align:center position:50%
        <v Speaker><i>Fish <b>&amp; chips</b></i></v>
        <u>Line two</u> &lt;literal&gt; &#x1F41F; &nbsp; &lrm;&rlm; &bogus; &amp;lt;

        00:00:02.500 --> 00:00:03.250
        <unknown>Overlap</unknown><00:00:02.750> here

        invalid
        00:05.000 --> 00:04.000
        not a cue

        01:02:03.000 --> 01:02:04.000
        Final cue
        """
        let track = try WebVTT(data: Data(source.replacing("\n", with: "\r\n").utf8))
        precondition(track.cues.count == 3)
        precondition(track.cues[0].text == "Fish & chips\nLine two <literal> 🐟 \u{00A0} \u{200E}\u{200F} &bogus; &lt;")
        precondition(track.cues[0].runs.contains { $0.text == "& chips" && $0.styles == [.italic, .bold] })
        precondition(track.cues[0].runs.contains { $0.text == "Line two" && $0.styles == [.underline] })
        precondition(track.cues[1].text == "Overlap here")
        precondition(track.activeCueIndices(at: 0.999).isEmpty)
        precondition(track.activeCueIndices(at: 1) == [0])
        precondition(track.activeCueIndices(at: 2.5) == [0, 1])
        precondition(track.activeCueIndices(at: 3.25) == [0])
        precondition(track.activeCueIndices(at: 10).isEmpty)
        precondition(track.activeCueIndices(at: 3723) == [2])
        precondition(track.activeCueIndices(at: 2.75) == [0, 1]) // Backward seek.
        precondition(track.activeCueIndices(at: .nan).isEmpty)

        let empty = try WebVTT(data: Data("WEBVTT\n\n".utf8))
        precondition(empty.cues.isEmpty)
        precondition(empty.activeCueIndices(at: 1).isEmpty)
        do {
            _ = try WebVTT(data: Data("<html>Not a subtitle</html>".utf8))
            preconditionFailure("Accepted a non-WebVTT response")
        } catch WebVTT.ParseError.invalidHeader {}

        print("WebVTT parser and cue lookup checks passed")
    }
}
