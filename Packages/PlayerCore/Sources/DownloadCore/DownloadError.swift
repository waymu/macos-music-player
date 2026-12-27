import Foundation
import os

/// A download problem the user sees: a short title, a plain-language message, recovery actions and details
/// (brief §6). Cancelling isn't an error.
public struct DownloadError: Error, Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case invalidLink, unsupportedLink, unavailable, privateVideo, signInRequired, botCheck, regionBlocked
        case liveOrUpcoming, drmProtected, rateLimited, network, noCompatibleFormat, downloaderOutdated
        case jsRuntimeProblem, stalled, diskFull, folderUnavailable, toolDamaged, processingFailed
        case serviceInterrupted, setupFailed, unknown
        /// Not an error: the user cancelled. Shown as a neutral "Cancelled".
        case cancelled
    }

    public enum Recovery: String, Sendable, Codable {
        case retry, openOnYouTube, updateDownloader, chooseFolder, showInFinder, reinstallComponents
    }

    public var kind: Kind
    /// Replaces the standard title (``Kind/unknown`` uses yt-dlp's own sentence).
    public var customTitle: String?
    /// Extra specifics appended to the standard message (a folder name, a processing step).
    public var detailMessage: String?
    public var details: Details

    /// What "Show Details" lists (monospaced, selectable, copyable).
    public struct Details: Sendable, Equatable, Codable {
        public var url: String?
        public var downloaderVersion: String?
        public var runtimeVersion: String?
        /// Arguments with local paths shortened.
        public var arguments: [String] = []
        public var exitStatus: Int32?
        public var stderrTail: String = ""
        public var note: String?

        public init(url: String? = nil, downloaderVersion: String? = nil, runtimeVersion: String? = nil, arguments: [String] = [],
                    exitStatus: Int32? = nil, stderrTail: String = "", note: String? = nil) {
            self.url = url; self.downloaderVersion = downloaderVersion; self.runtimeVersion = runtimeVersion
            self.arguments = arguments; self.exitStatus = exitStatus; self.stderrTail = stderrTail; self.note = note
        }

        /// The text Copy Details puts on the pasteboard.
        public var text: String {
            var lines: [String] = []
            if let url { lines.append("URL: \(url)") }
            lines.append("Downloader: yt-dlp \(downloaderVersion ?? "unknown")")
            if let runtimeVersion { lines.append("JavaScript runtime: \(runtimeVersion)") }
            if !arguments.isEmpty { lines.append("Arguments: \(arguments.joined(separator: " "))") }
            if let exitStatus { lines.append("Exit status: \(exitStatus)") }
            if let note { lines.append(note) }
            if !stderrTail.isEmpty { lines.append("Output:\n\(stderrTail)") }
            return lines.joined(separator: "\n")
        }
    }

    public init(_ kind: Kind, title: String? = nil, detail: String? = nil, details: Details = Details()) {
        self.kind = kind
        customTitle = title
        detailMessage = detail
        self.details = details
    }

    public var title: String { customTitle ?? kind.title }

    public var message: String {
        guard let detailMessage, !detailMessage.isEmpty else { return kind.message }
        return kind.message + " " + detailMessage
    }

    public var recoveries: [Recovery] { kind.recoveries }

    /// A cancelled run (callers show "Cancelled", never an error callout).
    public static let cancelled = DownloadError(.cancelled)

    public var isCancellation: Bool { kind == .cancelled }

    /// Whether Retry should fetch the video info again (expired links, refused requests).
    public var needsFreshInfo: Bool { kind == .rateLimited || kind == .downloaderOutdated || kind == .stalled }
}

extension DownloadError.Kind {
    public var title: String {
        switch self {
        case .invalidLink: String(localized: "This Isn’t a YouTube Link")
        case .unsupportedLink: String(localized: "This Link Isn’t Supported")
        case .unavailable: String(localized: "Video Unavailable")
        case .privateVideo: String(localized: "This Video Is Private")
        case .signInRequired: String(localized: "Sign-In Required")
        case .botCheck: String(localized: "YouTube Is Limiting Downloads")
        case .regionBlocked: String(localized: "Not Available in Your Country")
        case .liveOrUpcoming: String(localized: "Live or Upcoming Video")
        case .drmProtected: String(localized: "Protected Video")
        case .rateLimited: String(localized: "YouTube Refused the Request")
        case .network: String(localized: "Can’t Connect to YouTube")
        case .noCompatibleFormat: String(localized: "No Compatible Audio")
        case .downloaderOutdated: String(localized: "The Downloader Needs an Update")
        case .jsRuntimeProblem: String(localized: "Downloader Component Problem")
        case .stalled: String(localized: "Download Stalled")
        case .diskFull: String(localized: "Not Enough Disk Space")
        case .folderUnavailable: String(localized: "Folder Unavailable")
        case .toolDamaged: String(localized: "Downloader Components Damaged")
        case .processingFailed: String(localized: "Couldn’t Process the Song")
        case .serviceInterrupted: String(localized: "The Downloader Stopped Unexpectedly")
        case .setupFailed: String(localized: "Couldn’t Set Up YouTube Downloads")
        case .unknown: String(localized: "Download Failed")
        case .cancelled: String(localized: "Cancelled")
        }
    }

    public var message: String {
        switch self {
        case .invalidLink:
            String(localized: "Paste a link to a video, song, playlist or album from youtube.com, music.youtube.com or youtu.be.")
        case .unsupportedLink:
            String(localized: "Videos, songs, playlists and albums can be downloaded, but not this kind of YouTube page.")
        case .unavailable:
            String(localized: "YouTube says this video isn’t available. It may have been removed, or the account that posted it was closed.")
        case .privateVideo:
            String(localized: "Only people the owner chose can watch it, so it can’t be downloaded.")
        case .signInRequired:
            String(localized: "YouTube only shows this video to signed-in viewers (for example, age-restricted or members-only videos). Downloading videos that need a sign-in isn’t supported yet.")
        case .botCheck:
            String(localized: "YouTube asked to confirm that you’re not a bot. It does this when it sees a lot of traffic from your network. Try again later, or update the downloader.")
        case .regionBlocked:
            String(localized: "The owner made this video unavailable in your region.")
        case .liveOrUpcoming:
            String(localized: "Live streams and premieres can’t be downloaded until they’ve ended. Try again later.")
        case .drmProtected:
            String(localized: "This video uses copy protection (DRM), so it can’t be downloaded.")
        case .rateLimited:
            String(localized: "YouTube is temporarily refusing requests from your network. Wait a few minutes, then try again.")
        case .network:
            String(localized: "Check your internet connection, then try again.")
        case .noCompatibleFormat:
            String(localized: "YouTube doesn’t offer this video’s audio as AAC (.m4a), the format songs are saved in without re-encoding.")
        case .downloaderOutdated:
            String(localized: "YouTube changed something the downloader relies on. Update the downloader, then try again.")
        case .jsRuntimeProblem:
            String(localized: "A component the downloader needs to read YouTube pages didn’t work. Update the downloader. If that doesn’t help, remove and set up the downloader components again in Settings › Downloads.")
        case .stalled:
            String(localized: "No data arrived for 60 seconds. Check your internet connection, then try again.")
        case .diskFull:
            String(localized: "Free up some space on the disk, then try again.")
        case .folderUnavailable:
            String(localized: "The folder can’t be used. It may have been moved or deleted, or it’s on a drive that isn’t connected. Choose another folder.")
        case .toolDamaged:
            String(localized: "The downloader couldn’t be started. Set up the downloader components again.")
        case .processingFailed:
            String(localized: "The download finished, but the song couldn’t be saved as a standard .m4a file.")
        case .serviceInterrupted:
            String(localized: "Try again. Your music and playback weren’t affected.")
        case .setupFailed:
            String(localized: "The downloader components couldn’t be downloaded or checked. Check your internet connection, then try again.")
        case .unknown:
            String(localized: "Something went wrong while downloading. Try again. If it keeps happening, copy the details and report the problem.")
        case .cancelled: ""
        }
    }

    public var recoveries: [DownloadError.Recovery] {
        switch self {
        case .invalidLink, .unsupportedLink, .regionBlocked, .drmProtected, .noCompatibleFormat: []
        case .unavailable, .privateVideo, .signInRequired: [.openOnYouTube]
        case .botCheck: [.retry, .updateDownloader]
        case .liveOrUpcoming, .rateLimited, .network, .stalled, .processingFailed, .serviceInterrupted, .unknown: [.retry]
        case .downloaderOutdated, .jsRuntimeProblem: [.updateDownloader]
        case .diskFull: [.showInFinder]
        case .folderUnavailable: [.chooseFolder]
        case .toolDamaged: [.reinstallComponents]
        case .setupFailed, .cancelled: [.retry]
        }
    }
}

/// The downloader's log (same subsystem and category as the app's `Log.downloads`). Per the app's policy: errors,
/// counts, durations, versions, video ids and file names are public; full paths, links and raw tool output are private.
public let downloadLog = Logger(subsystem: "dev.simplemusicplayer", category: "downloads")
