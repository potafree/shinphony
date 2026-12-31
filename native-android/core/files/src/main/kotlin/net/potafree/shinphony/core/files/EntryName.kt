package net.potafree.shinphony.core.files

enum class EntryNameErrorReason {
    EMPTY,
    DOT,
    DOT_DOT,
    PATH_SEPARATOR,
    CONTROL_CHARACTER,
    TOO_LONG,
}

class EntryNameException(
    val reason: EntryNameErrorReason,
    val offendingName: String,
    message: String,
) : IllegalArgumentException(message)

/**
 * Strict validation for a single remote file or directory entry name.
 * Mirrors iOS `RemoteEntryName`: rejects empty, `.`, `..`, path separators,
 * NUL / control characters, and names exceeding POSIX `NAME_MAX` (255 UTF-8 bytes).
 */
object EntryName {
    const val MAX_UTF8_BYTES: Int = 255

    fun validate(name: String): String {
        if (name.isEmpty()) {
            throw EntryNameException(EntryNameErrorReason.EMPTY, name, "Entry name must not be empty")
        }
        if (name == ".") {
            throw EntryNameException(EntryNameErrorReason.DOT, name, "Entry name must not be '.'")
        }
        if (name == "..") {
            throw EntryNameException(EntryNameErrorReason.DOT_DOT, name, "Entry name must not be '..'")
        }
        for (ch in name) {
            if (ch == '/' || ch == '\\') {
                throw EntryNameException(
                    EntryNameErrorReason.PATH_SEPARATOR,
                    name,
                    "Entry name must not contain path separators",
                )
            }
            if (ch.code < 0x20 || ch.code == 0x7F) {
                throw EntryNameException(
                    EntryNameErrorReason.CONTROL_CHARACTER,
                    name,
                    "Entry name must not contain control characters",
                )
            }
        }
        val utf8Bytes = name.toByteArray(Charsets.UTF_8).size
        if (utf8Bytes > MAX_UTF8_BYTES) {
            throw EntryNameException(
                EntryNameErrorReason.TOO_LONG,
                name,
                "Entry name exceeds $MAX_UTF8_BYTES UTF-8 bytes ($utf8Bytes)",
            )
        }
        return name
    }

    fun isValid(name: String): Boolean = try {
        validate(name)
        true
    } catch (_: EntryNameException) {
        false
    }
}
