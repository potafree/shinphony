import Foundation

extension L10n {
    /// File browser, directory picker, file preview and editor (#906 PR 3).
    public enum Files {
        public static var permissionDenied: String {
            ShinL10n.tr(
                "files.permissionDenied",
                fallback: "Permission denied")
        }
        public static var notConnected: String { ShinL10n.tr("files.notConnected", fallback: "Not connected") }
        public static var showHidden: String { ShinL10n.tr("files.showHidden", fallback: "Show hidden") }
        public static var choose: String { ShinL10n.tr("files.choose", fallback: "Choose") }
        public static var filter: String { ShinL10n.tr("files.filter", fallback: "Filter") }
        public static var noFoldersHere: String { ShinL10n.tr("files.noFoldersHere", fallback: "No folders here") }
        public static var goToRoot: String { ShinL10n.tr("files.goToRoot", fallback: "Go to root") }
        public static func goTo(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.goTo",
                fallback: "Go to %@",
                value)
        }
        public static var recent: String { ShinL10n.tr("files.recent", fallback: "Recent") }
        public static var newFile: String { ShinL10n.tr("files.newFile", fallback: "New File") }
        public static var newFolder: String { ShinL10n.tr("files.newFolder", fallback: "New Folder") }
        public static var couldNotLoadFolder: String {
            ShinL10n.tr(
                "files.couldNotLoadFolder",
                fallback: "Couldn’t load this folder")
        }
        public static var nameEmpty: String { ShinL10n.tr("files.nameEmpty", fallback: "Name is empty") }
        public static var nameNotAllowed: String {
            ShinL10n.tr(
                "files.nameNotAllowed",
                fallback: "Name is not allowed")
        }
        public static var nameHasSeparator: String {
            ShinL10n.tr(
                "files.nameHasSeparator",
                fallback: "Name must not contain a path separator")
        }
        public static var nameExists: String {
            ShinL10n.tr(
                "files.nameExists",
                fallback: "A file with that name already exists")
        }
        public static var thatNameNotAllowed: String {
            ShinL10n.tr(
                "files.thatNameNotAllowed",
                fallback: "That name is not allowed")
        }
        public static var couldNotCreate: String {
            ShinL10n.tr(
                "files.couldNotCreate",
                fallback: "Couldn’t create this item")
        }
        public static var sort: String { ShinL10n.tr("files.sort", fallback: "Sort") }
        public static var searchFiles: String { ShinL10n.tr("files.searchFiles", fallback: "Search files") }
        public static var noFilesHere: String { ShinL10n.tr("files.noFilesHere", fallback: "No files here") }
        public static var selectAFile: String { ShinL10n.tr("files.selectAFile", fallback: "Select a file") }
        public static var noMatchingFiles: String {
            ShinL10n.tr(
                "files.noMatchingFiles",
                fallback: "No matching files")
        }
        public static var transferCancelled: String {
            ShinL10n.tr(
                "files.transferCancelled",
                fallback: "Transfer cancelled")
        }
        public static var uploadFromFiles: String {
            ShinL10n.tr(
                "files.uploadFromFiles",
                fallback: "Upload from Files")
        }
        public static var uploadFromPhotos: String {
            ShinL10n.tr(
                "files.uploadFromPhotos",
                fallback: "Upload from Photos")
        }
        public static var sortName: String { ShinL10n.tr("files.sortName", fallback: "Name") }
        public static var sortNameReverse: String { ShinL10n.tr("files.sortNameReverse", fallback: "Name (reverse)") }
        public static var sortSize: String { ShinL10n.tr("files.sortSize", fallback: "Size") }
        public static var sortSizeLargest: String { ShinL10n.tr("files.sortSizeLargest", fallback: "Size (largest)") }
        public static var sortDateOldest: String { ShinL10n.tr("files.sortDateOldest", fallback: "Date (oldest)") }
        public static var sortDateNewest: String { ShinL10n.tr("files.sortDateNewest", fallback: "Date (newest)") }
        public static func deleteEntryQuestion(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.deleteEntryQuestion",
                fallback: "Delete “%@”?",
                value)
        }
        public static func deleteEntryBody(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.deleteEntryBody",
                fallback: "This entry will be removed from “%@”. This cannot be undone.",
                value)
        }
        public static var copyPath: String { ShinL10n.tr("files.copyPath", fallback: "Copy path") }
        public static var download: String { ShinL10n.tr("files.download", fallback: "Download") }
        public static var fileName: String { ShinL10n.tr("files.fileName", fallback: "File name") }
        public static var create: String { ShinL10n.tr("files.create", fallback: "Create") }
        public static func inPath(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.inPath",
                fallback: "in %@",
                value)
        }
        public static var folderName: String { ShinL10n.tr("files.folderName", fallback: "Folder name") }
        public static var newFileName: String { ShinL10n.tr("files.newFileName", fallback: "New file name") }
        public static var newFolderName: String { ShinL10n.tr("files.newFolderName", fallback: "New folder name") }
        public static var opensFolder: String { ShinL10n.tr("files.opensFolder", fallback: "Opens folder") }
        public static var opensFile: String { ShinL10n.tr("files.opensFile", fallback: "Opens file") }
        public static var folder: String { ShinL10n.tr("files.folder", fallback: "Folder") }
        public static var oneItem: String { ShinL10n.tr("files.oneItem", fallback: "1 item") }
        public static func items(_ value: Int) -> String {
            ShinL10n.trFormat(
                "files.items",
                fallback: "%lld items",
                value)
        }
        public static var oneFolder: String { ShinL10n.tr("files.oneFolder", fallback: "1 folder") }
        public static func folders(_ value: Int) -> String {
            ShinL10n.trFormat(
                "files.folders",
                fallback: "%lld folders",
                value)
        }
        public static var oneFile: String { ShinL10n.tr("files.oneFile", fallback: "1 file") }
        public static func files(_ value: Int) -> String {
            ShinL10n.trFormat(
                "files.files",
                fallback: "%lld files",
                value)
        }
        public static var previewTitleFallback: String { ShinL10n.tr("files.previewTitleFallback", fallback: "File") }
        public static var openLocally: String { ShinL10n.tr("files.openLocally", fallback: "Open locally") }
        public static var markdownPreview: String {
            ShinL10n.tr(
                "files.markdownPreview",
                fallback: "Markdown preview")
        }
        public static var markdownCalloutNote: String { ShinL10n.tr("files.markdownCalloutNote", fallback: "Note") }
        public static var markdownCalloutTip: String { ShinL10n.tr("files.markdownCalloutTip", fallback: "Tip") }
        public static var markdownCalloutImportant: String {
            ShinL10n.tr("files.markdownCalloutImportant", fallback: "Important")
        }
        public static var markdownCalloutWarning: String {
            ShinL10n.tr("files.markdownCalloutWarning", fallback: "Warning")
        }
        public static var markdownCalloutCaution: String {
            ShinL10n.tr("files.markdownCalloutCaution", fallback: "Caution")
        }
        public static var mermaidShowDiagram: String {
            ShinL10n.tr("files.mermaidShowDiagram", fallback: "Show diagram")
        }
        public static var mermaidShowSource: String { ShinL10n.tr("files.mermaidShowSource", fallback: "Show source") }
        public static var mermaidExpand: String { ShinL10n.tr("files.mermaidExpand", fallback: "Expand diagram") }
        public static var mermaidDiagram: String { ShinL10n.tr("files.mermaidDiagram", fallback: "Mermaid diagram") }
        public static var fileContents: String { ShinL10n.tr("files.fileContents", fallback: "File contents") }
        public static var openInTerminal: String { ShinL10n.tr("files.openInTerminal", fallback: "Open in terminal") }
        public static var downloadsTempCopy: String {
            ShinL10n.tr(
                "files.downloadsTempCopy",
                fallback: "Downloads a temporary local copy, then opens it with the system viewer.")
        }
        public static var cannotEditAsText: String {
            ShinL10n.tr(
                "files.cannotEditAsText",
                fallback: "This file can't be edited as text.")
        }
        public static func kindFile(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindFile",
                fallback: "File%@",
                value)
        }
        public static func kindText(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindText",
                fallback: "Text%@",
                value)
        }
        public static func kindCode(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindCode",
                fallback: "Code%@",
                value)
        }
        public static func kindMarkdown(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindMarkdown",
                fallback: "Markdown%@",
                value)
        }
        public static func kindImage(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindImage",
                fallback: "Image%@",
                value)
        }
        public static func kindMedia(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindMedia",
                fallback: "Media%@",
                value)
        }
        public static func kindVideo(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindVideo",
                fallback: "Video%@",
                value)
        }
        public static func kindAudio(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindAudio",
                fallback: "Audio%@",
                value)
        }
        public static func kindPdf(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindPdf",
                fallback: "PDF%@",
                value)
        }
        public static func kindArchive(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindArchive",
                fallback: "Archive%@",
                value)
        }
        public static func kindBinary(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.kindBinary",
                fallback: "Binary%@",
                value)
        }
        public static func fileMode(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.fileMode",
                fallback: "mode %@",
                value)
        }
        public static func couldNotPrepare(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.couldNotPrepare",
                fallback: "Could not prepare %@ for the system viewer.",
                value)
        }
        public static func largerThanOneMb(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.largerThanOneMb",
                fallback: "%@ is larger than 1 MB.",
                value)
        }
        public static func looksBinary(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.looksBinary",
                fallback: "%@ looks binary.",
                value)
        }
        public static var editorTitle: String { ShinL10n.tr("files.editorTitle", fallback: "Editor") }
        public static var savingProgress: String { ShinL10n.tr("files.savingProgress", fallback: "Saving…") }
        public static func editedSuffix(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.editedSuffix",
                fallback: "%@ — edited",
                value)
        }
        public static var statusEdited: String { ShinL10n.tr("files.statusEdited", fallback: "Edited") }
        public static var statusSaved: String { ShinL10n.tr("files.statusSaved", fallback: "Saved") }
        public static var discardChangesQuestion: String {
            ShinL10n.tr(
                "files.discardChangesQuestion",
                fallback: "Discard changes?")
        }
        public static var discardChangesBody: String {
            ShinL10n.tr(
                "files.discardChangesBody",
                fallback: "Your edits to this file have not been saved.")
        }
        public static var discardChanges: String { ShinL10n.tr("files.discardChanges", fallback: "Discard Changes") }
        public static var keepEditing: String { ShinL10n.tr("files.keepEditing", fallback: "Keep Editing") }
        public static func uploadingFile(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.uploadingFile",
                fallback: "Uploading %@",
                value)
        }
        public static func downloadingFile(_ value: String) -> String {
            ShinL10n.trFormat(
                "files.downloadingFile",
                fallback: "Downloading %@",
                value)
        }
        public static var languageLog: String { ShinL10n.tr("files.languageLog", fallback: "Log") }
        public static var languageText: String { ShinL10n.tr("files.languageText", fallback: "Text") }
        public static var languageSource: String { ShinL10n.tr("files.languageSource", fallback: "Source") }
        /// #958 F7: the read-only Not Found state of a link preview.
        public static func nothingAt(_ path: String) -> String {
            ShinL10n.trFormat("files.nothingAt", fallback: "Nothing exists at %@.", path)
        }
        public static var notFoundTitle: String { ShinL10n.tr("files.notFoundTitle", fallback: "File not found") }
        /// The line chip of a link preview: "L42".
        public static func lineChip(_ line: Int) -> String {
            ShinL10n.trFormat("files.lineChip", fallback: "L%lld", line)
        }
        /// "L10–20".
        public static func lineRangeChip(_ start: Int, _ end: Int) -> String {
            ShinL10n.trFormat("files.lineRangeChip", fallback: "L%1$lld–%2$lld", start, end)
        }
    }
}
