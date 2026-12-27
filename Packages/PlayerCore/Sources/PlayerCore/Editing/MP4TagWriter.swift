import Foundation

/// MP4 (M4A/M4B, AAC or ALAC): edits the iTunes item list `moov/udta/meta/ilst` directly.
///
/// Only the `moov` atom is rewritten; `mdat` and every other atom are copied byte-for-byte, and all other boxes
/// inside `moov` (edit lists, sample tables, chapter tracks, `----` freeform items such as `iTunSMPB`, `chpl`, …)
/// keep their bytes. When `moov` precedes the media data and changes size, the chunk offsets (`stco`/`co64`) of
/// every track are shifted by the same amount. Fragmented MP4 (`moof`/`mvex`) is rejected as unsupported.
///
/// (`AVAssetExportSession` passthrough was evaluated and rejected: it re-muxes the file and drops the `edts`
/// edit list carrying the AAC priming/gapless info, QuickTime chapter tracks and unknown atoms.)
struct MP4TagWriter: TagFormatWriter {
    func plan(for edit: NormalizedEdit, source: SourceFile) throws -> [FileSegment] {
        let (atoms, trailingStart) = try MP4TopLevelAtom.list(in: source)
        let moovAtoms = atoms.filter { $0.type == "moov" }
        guard moovAtoms.count == 1, let moovAtom = moovAtoms.first else {
            throw TagFormatError.corrupt("The MP4 file has no single movie atom.")
        }
        guard !atoms.contains(where: { $0.type == "moof" }) else { throw TagFormatError.unsupported("fragmented MP4") }
        let content = try source.read(moovAtom.range.lowerBound + Int64(moovAtom.headerSize)..<moovAtom.range.upperBound)
        var moov = try MP4Box(type: "moov", content: content)
        guard moov.children?.contains(where: { $0.type == "mvex" }) == false else {
            throw TagFormatError.unsupported("fragmented MP4")
        }
        try MP4ItemList.edit(in: &moov, applying: edit)
        let delta = Int64(moov.serialized().count) - Int64(moovAtom.range.count)
        if delta != 0 {
            try Self.shiftChunkOffsets(in: &moov, after: moovAtom.range, by: delta)
        }
        var segments: [FileSegment] = []
        for atom in atoms {
            segments.append(atom == moovAtom ? .bytes(moov.serialized()) : .copy(atom.range))
        }
        if trailingStart < source.size { segments.append(.copy(trailingStart..<source.size)) }
        return Self.mergingCopies(segments)
    }

    /// Adds `delta` to every chunk offset that points past the original `moov` (that data moves by `delta`).
    static func shiftChunkOffsets(in moov: inout MP4Box, after moovRange: Range<Int64>, by delta: Int64) throws {
        let trackCount = moov.children?.count { $0.type == "trak" } ?? 0
        var shiftedTracks = 0
        try moov.forEachDescendant(path: ["trak", "mdia", "minf", "stbl"]) { stbl in
            guard var tables = stbl.children else { throw TagFormatError.corrupt("Unreadable MP4 sample table.") }
            for index in tables.indices where tables[index].type == "stco" || tables[index].type == "co64" {
                tables[index].payload = try shifted(tables[index].payload, wide: tables[index].type == "co64",
                                                    moovRange: moovRange, delta: delta)
                shiftedTracks += 1
            }
            stbl.children = tables
        }
        // Every track must have had its chunk offsets updated, or its samples would point at the wrong bytes.
        guard shiftedTracks == trackCount else { throw TagFormatError.corrupt("Unexpected MP4 sample table layout.") }
    }

    private static func shifted(_ payload: Data, wide: Bool, moovRange: Range<Int64>, delta: Int64) throws -> Data {
        var reader = ByteReader(payload)
        var result = try reader.bytes(4) // version and flags
        let count = Int(try reader.uint32BE())
        guard count <= reader.remaining / (wide ? 8 : 4) else { throw TagFormatError.corrupt("Invalid MP4 chunk offset table.") }
        result.append(ByteEncoding.uint32BE(UInt32(count)))
        for _ in 0..<count {
            let offset = wide ? Int64(clamping: try reader.uint64BE()) : Int64(try reader.uint32BE())
            var newOffset = offset
            if offset >= moovRange.upperBound {
                let (shifted, overflow) = offset.addingReportingOverflow(delta)
                guard !overflow, shifted >= 0 else { throw TagFormatError.corrupt("Invalid MP4 chunk offset.") }
                newOffset = shifted
            } else if offset >= moovRange.lowerBound {
                throw TagFormatError.corrupt("An MP4 chunk offset points into the movie atom.")
            }
            if wide {
                result.append(ByteEncoding.uint64BE(UInt64(newOffset)))
            } else {
                guard newOffset <= Int64(UInt32.max) else {
                    throw TagWriterError.failed("This file is too large to add more tag data to.")
                }
                result.append(ByteEncoding.uint32BE(UInt32(newOffset)))
            }
        }
        result.append(reader.rest())
        return result
    }

    /// Joins adjacent copy ranges so they're streamed in one pass.
    private static func mergingCopies(_ segments: [FileSegment]) -> [FileSegment] {
        var result: [FileSegment] = []
        for segment in segments {
            if case let .copy(range) = segment, case let .copy(previous)? = result.last, previous.upperBound == range.lowerBound {
                result[result.count - 1] = .copy(previous.lowerBound..<range.upperBound)
            } else {
                result.append(segment)
            }
        }
        return result
    }
}

/// Edits the iTunes-style item list.
///
/// Items replaced per field (inserted where the first old one was): title `©nam`, artist `©ART`, album `©alb`,
/// album artist `aART`, genres `©gen` (one `", "`-joined string; a predefined-genre `gnre` is removed),
/// track `trkn` / disc `disk` (keeping the stored total), year `©day`, comment `©cmt`, lyrics `©lyr`, artwork `covr`
/// (MP4 has no picture types, so the new image replaces all others).
enum MP4ItemList {
    static func edit(in moov: inout MP4Box, applying edit: NormalizedEdit) throws {
        try moov.withContainer("udta", make: { MP4Box(type: "udta", payload: Data(), children: []) }) { udta in
            try udta.withContainer("meta", make: { MP4Box(type: "meta", payload: Data(count: 4), children: [handler]) }) { meta in
                try meta.withContainer("ilst", make: { MP4Box(type: "ilst", payload: Data(), children: []) }) { ilst in
                    var items = ilst.children ?? []
                    apply(edit, to: &items)
                    ilst.children = items
                }
            }
        }
    }

    /// `hdlr` for a new iTunes metadata box: handler type `mdir`, manufacturer `appl`.
    static var handler: MP4Box {
        var payload = Data(count: 8)
        payload.append(Data("mdirappl".utf8))
        payload.append(Data(count: 9))
        return MP4Box(type: "hdlr", payload: payload)
    }

    static func apply(_ edit: NormalizedEdit, to items: inout [MP4Box]) {
        replaceText(edit.title, name: "©nam", in: &items)
        replaceText(edit.artist, name: "©ART", in: &items)
        replaceText(edit.album, name: "©alb", in: &items)
        replaceText(edit.albumArtist, name: "aART", in: &items)
        replaceText(edit.genres.map { $0.joined(separator: ", ") }, name: "©gen", also: ["gnre"], in: &items)
        replaceNumber(edit.trackNumber, name: "trkn", length: 8, in: &items)
        replaceNumber(edit.discNumber, name: "disk", length: 6, in: &items)
        replaceText(edit.year.map(NormalizedEdit.yearText), name: "©day", in: &items)
        replaceText(edit.comment, name: "©cmt", in: &items)
        replaceText(edit.lyrics, name: "©lyr", in: &items)
        switch edit.artwork {
        case .keep: break
        case .remove: replace(["covr"], with: [], in: &items)
        case let .replace(image): replace(["covr"], with: [item("covr", type: image.kind == .png ? 14 : 13, image.data)], in: &items)
        }
    }

    /// The value of an item's first `data` atom (after its type and locale fields).
    static func value(of name: FourCC, in items: [MP4Box]) -> Data? {
        guard let item = items.first(where: { $0.type == name }),
              let (children, _) = try? MP4Box.parseChildren(item.payload, containers: []),
              let data = children.first(where: { $0.type == "data" }), data.payload.count >= 8
        else { return nil }
        return data.payload.dropFirst(8)
    }

    /// An item with one `data` atom of the given well-known type (1 = UTF-8, 0 = implicit, 13 = JPEG, 14 = PNG).
    static func item(_ name: FourCC, type: UInt32, _ value: Data) -> MP4Box {
        var data = ByteEncoding.uint32BE(type)
        data.append(Data(count: 4)) // locale
        data.append(value)
        return MP4Box(type: name, payload: MP4Box(type: "data", payload: data).serialized())
    }

    private static func replaceText(_ change: FieldChange<String>, name: FourCC, also: Set<FourCC> = [], in items: inout [MP4Box]) {
        switch change {
        case .keep: break
        case .remove: replace(also.union([name]), with: [], in: &items)
        case let .set(text): replace(also.union([name]), with: [item(name, type: 1, Data(text.utf8))], in: &items)
        }
    }

    private static func replaceNumber(_ change: FieldChange<Int>, name: FourCC, length: Int, in items: inout [MP4Box]) {
        switch change {
        case .keep:
            break
        case .remove:
            replace([name], with: [], in: &items)
        case let .set(number):
            let total = value(of: name, in: items).flatMap { TagParsing.numberPair(mp4Data: $0).total } ?? 0
            var value = Data(count: 2) + ByteEncoding.uint16BE(number) + ByteEncoding.uint16BE(total)
            value.append(Data(count: length - value.count))
            replace([name], with: [item(name, type: 0, value)], in: &items)
        }
    }

    private static func replace(_ names: Set<FourCC>, with newItems: [MP4Box], in items: inout [MP4Box]) {
        let insertionIndex = items.firstIndex { names.contains($0.type) } ?? items.count
        items = items[..<insertionIndex] + newItems + items[insertionIndex...].filter { !names.contains($0.type) }
    }
}
