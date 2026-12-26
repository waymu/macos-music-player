import AVFoundation
import Foundation
import Testing
@testable import PlayerCore

@Suite("MetadataReader", .enabled(if: Fixtures.isAvailable))
struct MetadataReaderTests {
    let reader = MetadataReader()

    @Test func mp3WithSyncedLyrics() async throws {
        let m = try await reader.read(Fixtures.mp3WithSyncedLyrics)
        #expect(m.title == "Morning Light")
        #expect(m.artist == "Aurora Fields")
        #expect(m.album == "Northern Lights")
        #expect(m.albumArtist == "Aurora Fields")
        #expect(m.genres == ["Ambient"])
        #expect(m.trackNumber == 1)
        #expect(m.trackCount == 5)
        #expect(m.discNumber == 1)
        #expect(m.discCount == 1)
        #expect(m.year == 2019)
        #expect(m.lyrics?.hasPrefix("[ti:Morning Light]\n[ar:Aurora Fields]\n[00:00.50]First light") == true)
        #expect(m.hasArtwork)
        #expect(abs(m.duration - 25) < 0.2)
        #expect(m.sampleRate == 44100)
        #expect(m.channelCount == 1)
        #expect((90_000...100_000).contains(m.bitRate ?? 0))
    }

    @Test func m4aWithPlainLyrics() async throws {
        let m = try await reader.read(Fixtures.m4aWithPlainLyrics)
        #expect(m.title == "Paper Boats")
        #expect(m.artist == "Glass Harbor")
        #expect(m.album == "Tidal")
        #expect(m.albumArtist == "Glass Harbor")
        #expect(m.genres == ["Indie Rock"])
        #expect(m.trackNumber == 2)
        #expect(m.trackCount == 4)
        #expect(m.discNumber == 1)
        #expect(m.discCount == 1)
        #expect(m.year == 2021)
        #expect(m.lyrics == "Paper boats on a silver river\nCarry wishes out to sea\nIf the tide comes back tomorrow\nBring them home to me")
        #expect(m.hasArtwork)
        #expect(abs(m.duration - 24) < 0.2)
        #expect(m.sampleRate == 44100)
        #expect(m.bitRate != nil)
    }

    @Test func flacMultiGenreSecondDisc() async throws {
        let m = try await reader.read(Fixtures.flacMultiGenre)
        #expect(m.title == "Cactus Flower")
        #expect(m.artist == "Mira Solano")
        #expect(m.album == "Desert Bloom")
        #expect(m.albumArtist == "Mira Solano")
        #expect(m.genres == ["Jazz", "Latin"])
        #expect(m.trackNumber == 2)
        #expect(m.trackCount == 2)
        #expect(m.discNumber == 2)
        #expect(m.discCount == 2)
        #expect(m.year == 2018)
        #expect(m.lyrics == nil)
        #expect(m.hasArtwork)
        #expect(abs(m.duration - 24) < 0.2)
        #expect(m.channelCount == 1)
        #expect((m.bitRate ?? 0) > 0) // derived from file size: FLAC reports no data rate
    }

    @Test func untaggedWavHasOnlyAudioProperties() async throws {
        let m = try await reader.read(Fixtures.untaggedWav)
        #expect(m.title == nil)
        #expect(m.artist == nil)
        #expect(m.album == nil)
        #expect(m.albumArtist == nil)
        #expect(m.genres.isEmpty)
        #expect(m.trackNumber == nil)
        #expect(m.year == nil)
        #expect(m.comment == nil)
        #expect(m.lyrics == nil)
        #expect(!m.hasArtwork)
        #expect(abs(m.duration - 30) < 0.1)
        #expect(m.bitRate == 44100 * 16)
    }

    @Test func untaggedMp3() async throws {
        let m = try await reader.read(Fixtures.untaggedMp3)
        #expect(m.title == nil)
        #expect(m.artist == nil)
        #expect(!m.hasArtwork)
        #expect(abs(m.duration - 27) < 0.2)
    }

    @Test func compilationWithUnicode() async throws {
        let m = try await reader.read(Fixtures.url("Compilations/Summer Mix/03 Été Indien.mp3"))
        #expect(m.title == "Été Indien")
        #expect(m.artist == "Zoë Laurent")
        #expect(m.album == "Summer Mix")
        #expect(m.albumArtist == "Various Artists")
        #expect(m.genres == ["Pop"])
        #expect(m.trackNumber == 3)
        #expect(m.trackCount == 4)
        #expect(m.discNumber == nil)
        #expect(m.year == 2022)
    }

    @Test func trackNumberWithoutTotalAndNoAlbumArtist() async throws {
        let m = try await reader.read(Fixtures.url("Night Owls/Midnight Sessions/02 City at 3AM.mp3"))
        #expect(m.title == "City at 3AM")
        #expect(m.trackNumber == 2)
        #expect(m.trackCount == nil)
        #expect(m.albumArtist == nil)
    }

    @Test func featuredArtistIsKeptVerbatim() async throws {
        let m = try await reader.read(Fixtures.url("Glass Harbor/Tidal/04 Salt and Static.m4a"))
        #expect(m.artist == "Glass Harbor feat. Mira Solano")
        #expect(m.albumArtist == "Glass Harbor")
    }

    @Test func everyFixtureIsReadable() async throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: Fixtures.root.path)
            .filter { AudioFileTypes.defaultExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        #expect(files.count == Fixtures.audioFileCount)
        for file in files {
            let m = try await reader.read(Fixtures.url(file))
            #expect(m.duration > 20, "\(file)")
        }
    }

    @Test func artworkDataIsRawImage() async throws {
        let data = try #require(try await reader.artworkData(Fixtures.flacMultiGenre))
        #expect(data.starts(with: [0xFF, 0xD8])) // JPEG
        #expect(try await reader.artworkData(Fixtures.untaggedWav) == nil)
    }

    @Test func nonAudioFileThrows() async {
        await #expect(throws: MetadataReaderError.self) {
            try await reader.read(Fixtures.nonAudio)
        }
    }

    @Test func missingFileThrows() async {
        await #expect(throws: MetadataReaderError.self) {
            try await reader.read(URL(fileURLWithPath: "/nonexistent/file.mp3"))
        }
    }
}

/// Values a damaged file can report must never trap (scans run automatically at launch).
@Suite("MetadataReader with corrupt values")
struct MetadataReaderCorruptValueTests {
    private func format(sampleRate: Double, channels: UInt32 = 2, bits: UInt32 = 16, id: AudioFormatID = kAudioFormatLinearPCM) -> AudioStreamBasicDescription {
        var description = AudioStreamBasicDescription()
        description.mSampleRate = sampleRate
        description.mChannelsPerFrame = channels
        description.mBitsPerChannel = bits
        description.mFormatID = id
        return description
    }

    @Test func normalValues() {
        let pcm = MetadataReader.audioProperties(format: format(sampleRate: 44_100), dataRate: 0, fileSize: nil, duration: 10)
        #expect(pcm.sampleRate == 44_100)
        #expect(pcm.channelCount == 2)
        #expect(pcm.bitRate == 1_411_200)
        let compressed = MetadataReader.audioProperties(format: format(sampleRate: 48_000, id: kAudioFormatMPEG4AAC), dataRate: 256_000.4, fileSize: nil, duration: 10)
        #expect(compressed.bitRate == 256_000)
        let flac = MetadataReader.audioProperties(format: format(sampleRate: 44_100, id: kAudioFormatFLAC), dataRate: 0, fileSize: 1_000_000, duration: 8)
        #expect(flac.bitRate == 1_000_000)
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, .greatestFiniteMagnitude])
    func badDataRates(dataRate: Float) {
        let result = MetadataReader.audioProperties(format: format(sampleRate: 44_100, id: kAudioFormatMPEGLayer3), dataRate: dataRate, fileSize: nil, duration: 10)
        #expect(result.bitRate == nil || (result.bitRate ?? 0) > 0)
    }

    @Test(arguments: [Double.nan, .infinity, -1, 0, 1e300])
    func badSampleRates(sampleRate: Double) {
        let result = MetadataReader.audioProperties(format: format(sampleRate: sampleRate, channels: .max, bits: .max), dataRate: 0, fileSize: 1_000, duration: 1)
        #expect(result.sampleRate == nil)
        #expect(result.channelCount == nil)
        #expect(result.bitRate == 8_000) // falls back to size ÷ duration
    }

    @Test(arguments: [Double.nan, .infinity, -5, 0, 1e-300])
    func badDurations(duration: TimeInterval) {
        let result = MetadataReader.audioProperties(format: nil, dataRate: .nan, fileSize: Int.max, duration: duration)
        #expect(result.bitRate == nil) // Int.max × 8 ÷ duration is out of range, never converted
        if !(duration > 0 && duration.isFinite) { #expect(MetadataReader.plausibleDuration(duration) == nil) }
    }

    @Test func implausibleDurationsAreUnknown() {
        #expect(MetadataReader.plausibleDuration(1e20) == nil)
        #expect(MetadataReader.plausibleDuration(nil) == nil)
        #expect(MetadataReader.plausibleDuration(245.5) == 245.5)
    }
}
