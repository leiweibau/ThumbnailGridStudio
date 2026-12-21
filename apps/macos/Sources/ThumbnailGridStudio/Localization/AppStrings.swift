import Foundation
import ThumbnailGridStudioLocalization

enum AppStrings {
    static var exportJPEG: String { text("export.jpeg") }
    static var exportPNG: String { text("export.png") }

    static var statusReady: String { text("status.ready") }
    static var statusGenerating: String { text("status.generating") }
    static var statusReadyDone: String { text("status.preview_ready") }
    static var statusExporting: String { text("status.exporting") }
    static var statusExported: String { text("status.exported") }

    static var errorTitle: String { text("error.title") }
    static var ok: String { text("common.ok") }
    static var unreadableVideo: String { text("error.unreadable_video") }
    static var noThumbnails: String { text("error.no_thumbnails") }
    static func fileError(_ fileName: String, _ message: String) -> String {
        formatted("error.file", fileName, message)
    }
    static var noExtension: String { text("error.no_extension") }
    static func exportAlreadyExists(_ name: String) -> String {
        formatted("error.export_exists", name)
    }
    static func unsupportedImportSummary(_ details: String) -> String {
        formatted("error.unsupported_import_summary", details)
    }

    static var unknownResolution: String { text("metadata.unknown_resolution") }
    static var previewTitle: String { text("preview.placeholder_title") }

    static var settingsTitle: String { text("settings.title") }
    static var thumbnails: String { text("settings.thumbnails") }
    static func columns(_ value: Int) -> String { formatted("settings.columns", value) }
    static func rows(_ value: Int) -> String { formatted("settings.rows", value) }
    static func renderConcurrency(_ value: Int) -> String { formatted("settings.render_concurrency", value) }
    static var thumbnailWidth: String { text("settings.thumbnail_width") }
    static var thumbnailHeight: String { text("settings.thumbnail_height") }
    static var spacingLabel: String { text("settings.spacing_label") }
    static func spacing(_ value: Int) -> String { formatted("settings.spacing", value) }
    static var exportFormat: String { text("settings.export_format") }
    static var colors: String { text("settings.colors") }
    static var background: String { text("settings.background") }
    static var metadataTextColor: String { text("settings.metadata_text_color") }
    static var hexPlaceholder: String { text("settings.hex_placeholder") }
    static var metadata: String { text("settings.metadata") }
    static var fontSizes: String { text("settings.font_sizes") }
    static var fileNameFontSize: String { text("settings.file_name_font_size") }
    static var durationFontSize: String { text("settings.duration_font_size") }
    static var fileSizeFontSize: String { text("settings.file_size_font_size") }
    static var resolutionFontSize: String { text("settings.resolution_font_size") }
    static var timestampFontSize: String { text("settings.timestamp_font_size") }
    static func pixelPlaceholder(_ value: Int) -> String { formatted("settings.pixel_placeholder", value) }
    static var auto: String { text("settings.auto") }
    static var showFileName: String { text("settings.show_file_name") }
    static var showDuration: String { text("settings.show_duration") }
    static var showFileSize: String { text("settings.show_file_size") }
    static var showResolution: String { text("settings.show_resolution") }
    static var showTimestamp: String { text("settings.show_timestamp") }
    static var showBitrate: String { text("settings.show_bitrate", defaultValue: "Bitrate") }
    static var showVideoCodec: String { text("settings.show_video_codec", defaultValue: "Video codec") }
    static var showAudioCodec: String { text("settings.show_audio_codec", defaultValue: "Audio codec") }
    static var bitrateFontSize: String { text("settings.bitrate_font_size", defaultValue: "Bitrate font size") }
    static var videoCodecFontSize: String { text("settings.video_codec_font_size", defaultValue: "Video codec font size") }
    static var audioCodecFontSize: String { text("settings.audio_codec_font_size", defaultValue: "Audio codec font size") }
    static var exportSeparateThumbnails: String { text("settings.export_separate_thumbnails") }
    static var close: String { text("common.close") }

    static var manualCapture: String { text("manual.capture") }
    static var manualPlay: String { text("manual.play") }
    static var manualPause: String { text("manual.pause") }
    static var manualPreviousFrame: String { text("manual.previous_frame") }
    static var manualNextFrame: String { text("manual.next_frame") }
    static var manualSeek: String { text("manual.seek") }
    static var manualPreparingVideo: String { text("manual.preparing_video") }
    static var manualPlaybackFailed: String { text("manual.playback_failed") }
    static var manualCancel: String { text("manual.cancel") }
    static var manualReset: String { text("manual.reset") }
    static var manualApply: String { text("manual.apply") }
    static var manualAutofill: String { text("manual.autofill") }
    static var manualDelete: String { text("manual.delete") }
    static var manualPosition: String { text("manual.position") }
    static var manualTimestamp: String { showTimestamp }
    static var manualEmpty: String { text("manual.empty") }
    static var manualPreviewFailed: String { text("manual.preview_failed") }
    static var manualNoTimeLeft: String { text("manual.no_time_left") }
    static var manualEdit: String { text("manual.edit") }
    static var manualConfigured: String { text("manual.configured") }
    static var manualTitle: String { text("manual.title") }
    static var manualDiscardTitle: String { text("manual.discard_title") }
    static var manualDiscardMessage: String { text("manual.discard_message") }
    static var manualDiscard: String { text("manual.discard") }
    static var manualContinue: String { text("manual.continue") }

    static var metadataLabelDuration: String { text("metadata.label.duration", defaultValue: "Duration") }
    static var metadataLabelSize: String { text("metadata.label.size", defaultValue: "Size") }
    static var metadataLabelResolution: String { text("metadata.label.resolution", defaultValue: "Resolution") }
    static var metadataLabelBitrate: String { text("metadata.label.bitrate", defaultValue: "Bitrate") }
    static var metadataLabelVideo: String { text("metadata.label.video", defaultValue: "Video") }
    static var metadataLabelAudio: String { text("metadata.label.audio", defaultValue: "Audio") }
    static var metadataUnknownValue: String { text("metadata.unknown_value", defaultValue: "unknown") }
    static func bitrate(_ bitsPerSecond: Int64) -> String {
        Localization.app.bitrate(bitsPerSecond)
    }
    static func toolMissing(_ name: String) -> String {
        formatted("cli.error.tool_missing", name)
    }

    static var sidebarVideos: String { text("sidebar.videos") }
    static var importingVideos: String { text("sidebar.importing") }
    static var addVideosHelp: String { text("help.add_videos") }
    static var removeSelectionHelp: String { text("help.remove_selection") }
    static var settingsHelp: String { text("help.settings") }
    static var dropVideosHere: String { text("drop.videos_here") }
    static var clearAllHelp: String { text("help.clear_all") }
    static var startHelp: String { text("help.start") }
    static var clearAllLabel: String { text("toolbar.clear_all") }
    static var renderLabel: String { text("toolbar.render") }
    static var checkForUpdatesMenu: String { text("menu.check_for_updates") }
    static var generatingPreview: String { text("preview.generating") }
    static var startPrompt: String { text("action.start") }
    static var updateAvailableTitle: String { text("update.available_title") }
    static var updateNoReleaseNotes: String { text("update.no_release_notes") }
    static var updateReleaseNotesTitle: String { text("update.release_notes_title") }
    static func updateAvailableMessage(_ localVersion: String, _ remoteVersion: String) -> String {
        formatted("update.available_message", localVersion, remoteVersion)
    }
    static var updateOpenReleasePage: String { text("update.open_release_page") }
    static var updateLater: String { text("update.later") }
    static var updateUpToDateTitle: String { text("update.up_to_date_title") }
    static func updateUpToDateMessage(_ version: String) -> String {
        formatted("update.up_to_date_message", version)
    }
    static var updateErrorTitle: String { text("update.error_title") }
    static func updateErrorMessage(_ message: String) -> String {
        formatted("update.error_message", message)
    }

    private static func text(_ key: String) -> String {
        Localization.app.text(key)
    }

    private static func text(_ key: String, defaultValue: String) -> String {
        let localized = text(key)
        return localized == key ? defaultValue : localized
    }

    private static func formatted(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }
}
