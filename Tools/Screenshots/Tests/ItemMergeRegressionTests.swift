//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation
import JellyfinAPI
import XCTest

final class ItemMergeRegressionTests: XCTestCase {

    func testPartialMetadataPreservesOmittedValuesAndClearsExplicitNulls() {
        var item = BaseItemDto(id: "item", name: "Original", overview: "Keep", productionYear: 2024)
        ItemDTOFields.mergeMetadata(BaseItemDto(name: "Updated"), into: &item, fields: ["Name"])
        XCTAssertEqual(item.name, "Updated")
        XCTAssertEqual(item.overview, "Keep")
        XCTAssertEqual(item.productionYear, 2024)
        ItemDTOFields.mergeMetadata(BaseItemDto(), into: &item, fields: ["Overview"])
        XCTAssertNil(item.overview)
        XCTAssertEqual(item.name, "Updated")
        XCTAssertEqual(item.id, "item")
    }

    func testOlderMetadataCannotOverwriteNewerFields() {
        var item = BaseItemDto(id: "item", name: "Initial", overview: "Initial", productionYear: 2024)
        var revisions = FieldRevisions()
        let fresh = revisions.fieldsToMerge(present: ["Name"], allFields: ItemDTOFields.metadataKeys, revision: 4, replacing: false)
        ItemDTOFields.mergeMetadata(BaseItemDto(name: "Fresh"), into: &item, fields: fresh)
        let older = revisions.fieldsToMerge(
            present: ["Name", "Overview"],
            allFields: ItemDTOFields.metadataKeys,
            revision: 3,
            replacing: false
        )
        ItemDTOFields.mergeMetadata(BaseItemDto(name: "Stale", overview: "Still valid"), into: &item, fields: older)
        XCTAssertEqual(item.name, "Fresh")
        XCTAssertEqual(item.overview, "Still valid")

        let replacement = revisions.fieldsToMerge(present: [], allFields: ItemDTOFields.metadataKeys, revision: 2, replacing: true)
        ItemDTOFields.mergeMetadata(BaseItemDto(), into: &item, fields: replacement)
        XCTAssertEqual(item.name, "Fresh")
        XCTAssertEqual(item.overview, "Still valid")
        XCTAssertNil(item.productionYear)
        XCTAssertTrue(revisions.fieldsToMerge(present: ["Tags"], allFields: ItemDTOFields.metadataKeys, revision: 1, replacing: false)
            .isEmpty)
    }

    func testFullUserDataRefreshKeepsANewerFavoriteMutation() {
        var data = UserItemDataDto(isFavorite: true, key: "item", playbackPositionTicks: 100)
        var revisions = FieldRevisions()
        _ = revisions.fieldsToMerge(present: ["IsFavorite"], allFields: ItemDTOFields.userDataKeys, revision: 10, replacing: false)
        let selected = revisions.fieldsToMerge(
            present: ["Key", "PlaybackPositionTicks"],
            allFields: ItemDTOFields.userDataKeys,
            revision: 7,
            replacing: true
        )
        ItemDTOFields.mergeUserData(UserItemDataDto(key: "item", playbackPositionTicks: 200), into: &data, fields: selected)
        XCTAssertEqual(data.isFavorite, true)
        XCTAssertEqual(data.playbackPositionTicks, 200)
    }

    func testSnapshotPresenceMatchesDTOEncodingIncludingFalseValues() throws {
        let value = BaseItemDto(
            genres: ["Drama"],
            id: "item",
            isFolder: false,
            name: "Title",
            productionYear: 2024,
            userData: UserItemDataDto(isFavorite: false, isPlayed: false, key: "item", playbackPositionTicks: 0)
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        let patch = try ItemPatch.snapshot(value)
        XCTAssertEqual(patch.fields, Set(object.keys))
        XCTAssertEqual(patch.userDataFields, Set((object["UserData"] as? [String: Any] ?? [:]).keys))
        XCTAssertTrue(patch.fields.contains("IsFolder"))
        XCTAssertTrue(patch.userDataFields.contains("Played"))
    }

    func testDecodeActorPreservesExplicitNullAndNestedProgramPresence() async throws {
        let data = Data(
            #"{"Id":"channel","Name":null,"CurrentProgram":{"Id":"program","Overview":null,"UserData":{"Key":"program","Played":false}}}"#
                .utf8
        )
        let value = try JSONDecoder().decode(BaseItemDto.self, from: data)
        let patches = try await ItemPatchDecoder.shared.patches(from: value, data: data)
        let patch = try XCTUnwrap(patches.first)
        XCTAssertTrue(patch.fields.contains("Name"))
        XCTAssertNil(patch.value.name)
        XCTAssertEqual(patch.program?.fields, ["Id", "Overview", "UserData"])
        XCTAssertEqual(patch.program?.userDataFields, ["Key", "Played"])
    }
}
