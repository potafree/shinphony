package net.potafree.shinphony.core.files

import java.util.Locale

enum class RemoteEntryKind {
    DIRECTORY,
    FILE,
    SYMLINK,
    OTHER,
}

data class RemoteFileEntry(
    val name: String,
    val path: String,
    val kind: RemoteEntryKind,
    val sizeBytes: Long,
    val permissions: Int,
    val modifiedEpochSeconds: Long,
    val symlinkTarget: String? = null,
) {
    val isDirectory: Boolean get() = kind == RemoteEntryKind.DIRECTORY
    val isFile: Boolean get() = kind == RemoteEntryKind.FILE
    val isHidden: Boolean get() = name.startsWith(".")
    val isMarkdown: Boolean get() = isFile && RemotePath.isMarkdownFile(name)
    val formattedSize: String get() = RemotePath.formatByteSize(sizeBytes)
    val formattedPermissions: String
        get() {
            val octal = (permissions and 0x0FFF).toString(8)
            return octal.padStart(4, '0')
        }

    companion object {
        fun sortFoldersFirst(entries: List<RemoteFileEntry>): List<RemoteFileEntry> =
            entries.sortedWith(
                compareBy<RemoteFileEntry>(
                    { if (it.isDirectory) 0 else 1 },
                    { it.name.lowercase(Locale.ROOT) },
                    { it.name },
                ),
            )
    }
}

data class TransferProgress(
    val transferredBytes: Long,
    val totalBytes: Long,
) {
    val fraction: Double
        get() = if (totalBytes <= 0L) 1.0 else (transferredBytes.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0)
}
