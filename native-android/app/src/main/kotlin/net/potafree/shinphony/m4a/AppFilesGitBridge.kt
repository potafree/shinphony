package net.potafree.shinphony.m4a

import android.content.Context
import android.net.Uri
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import net.potafree.shinphony.core.connect.ServiceLease
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.files.EntryName
import net.potafree.shinphony.core.files.SftpFileBrowser
import net.potafree.shinphony.core.files.TransferDirection
import net.potafree.shinphony.core.files.UserInitiatedTransferSpec
import net.potafree.shinphony.core.git.HostMonitorCollector
import net.potafree.shinphony.core.git.PlatformGitChannel
import net.potafree.shinphony.core.inventory.ConversationTree
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.inventory.TreeConversationLocation
import net.potafree.shinphony.core.inventory.TreeMachine
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.feature.filesgit.HelperTreeNodeStatus
import net.potafree.shinphony.feature.filesgit.HelperTreeNodeUi
import net.potafree.shinphony.feature.filesgit.HelperTreePeekState
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.platform.network.TransferJobRunner
import net.potafree.shinphony.platform.network.TransferNotificationCopy
import net.potafree.shinphony.platform.network.UserInitiatedTransferJobService
import net.potafree.shinphony.platform.network.UserInitiatedTransferRequest

enum class ActiveM4aSheet {
    NONE,
    FILES,
    GIT,
    HOST_MONITOR,
    MARKDOWN,
}

interface LocalTransferFileIo {
    suspend fun openInputStream(localUri: String): InputStream
    suspend fun openOutputStream(localUri: String): OutputStream
    suspend fun deletePartialOutput(localUri: String) {}
}

class AndroidLocalTransferFileIo(
    private val context: Context,
) : LocalTransferFileIo {
    override suspend fun openInputStream(localUri: String): InputStream = withContext(Dispatchers.IO) {
        val uri = Uri.parse(localUri)
        if (uri.scheme == "content") {
            context.contentResolver.openInputStream(uri)
                ?: throw IOException("Unable to open input stream for $localUri")
        } else {
            val path = if (uri.scheme == "file") uri.path.orEmpty() else localUri
            FileInputStream(File(path))
        }
    }

    override suspend fun openOutputStream(localUri: String): OutputStream = withContext(Dispatchers.IO) {
        val uri = Uri.parse(localUri)
        if (uri.scheme == "content") {
            context.contentResolver.openOutputStream(uri, "w")
                ?: throw IOException("Unable to open output stream for $localUri")
        } else {
            val path = if (uri.scheme == "file") uri.path.orEmpty() else localUri
            val target = File(path)
            target.parentFile?.mkdirs()
            FileOutputStream(target)
        }
    }

    override suspend fun deletePartialOutput(localUri: String) = withContext(Dispatchers.IO) {
        runCatching {
            val uri = Uri.parse(localUri)
            if (uri.scheme == "content") {
                context.contentResolver.delete(uri, null, null)
            } else {
                val path = if (uri.scheme == "file") uri.path.orEmpty() else localUri
                File(path).delete()
            }
        }
        Unit
    }
}

/**
 * Executes User-Initiated Data Transfer jobs over an SSH [ServiceLease] + chunked streaming SFTP
 * handle (zero whole-file RAM buffering, per-chunk deadlines, partial-output cleanup on cancel/error).
 */
class SftpTransferJobRunner(
    private val leaseAcquirer: suspend (serverId: String) -> ServiceLease,
    private val localFileIo: LocalTransferFileIo,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) : TransferJobRunner {
    override suspend fun run(
        request: UserInitiatedTransferRequest,
        onProgress: (completedBytes: Long, totalBytes: Long) -> Unit,
    ) = withContext(ioDispatcher) {
        val lease = leaseAcquirer(request.serverId)
        try {
            val sftp = lease.session.openSftp()
            try {
                val browser = SftpFileBrowser(sftp)
                if (request.isUpload) {
                    localFileIo.openInputStream(request.localUri).use { input ->
                        browser.uploadStream(
                            remotePath = request.remotePath,
                            totalBytes = request.totalBytes,
                            readChunk = { buffer -> input.read(buffer) },
                        ) { progress ->
                            onProgress(progress.transferredBytes, progress.totalBytes)
                        }
                    }
                } else {
                    var failed = false
                    try {
                        localFileIo.openOutputStream(request.localUri).use { output ->
                            browser.downloadStream(
                                remotePath = request.remotePath,
                                writeChunk = { chunk, offset, len ->
                                    output.write(chunk, offset, len)
                                },
                            ) { progress ->
                                onProgress(progress.transferredBytes, progress.totalBytes)
                            }
                            output.flush()
                        }
                    } catch (t: Throwable) {
                        failed = true
                        throw t
                    } finally {
                        if (failed) {
                            runCatching { localFileIo.deletePartialOutput(request.localUri) }
                        }
                    }
                }
            } finally {
                runCatching { sftp.close() }
            }
        } finally {
            runCatching { lease.close() }
        }
    }
}

object AppFilesGitBridge {
    private const val FALLBACK_UPLOAD_NAME: String = "attachment"
    private const val POSIX_UPLOAD_ROOT: String = "/tmp"
    private const val WINDOWS_UPLOAD_ROOT: String = ".shinphony-uploads"

    fun buildTransferNotificationCopy(context: Context): TransferNotificationCopy =
        TransferNotificationCopy(
            channelName = context.getString(ShinStrings.FilesTitle.resourceId),
            uploadingTitle = context.getString(ShinStrings.TransferUploadingTitle.resourceId),
            downloadingTitle = context.getString(ShinStrings.TransferDownloadingTitle.resourceId),
            completedTitle = context.getString(ShinStrings.TransferCompletedTitle.resourceId),
            failedTitle = context.getString(ShinStrings.TransferFailedTitle.resourceId),
        )

    fun toTransferRequest(spec: UserInitiatedTransferSpec): UserInitiatedTransferRequest =
        UserInitiatedTransferRequest(
            transferId = spec.transferId,
            serverId = spec.serverId,
            localUri = spec.localUri,
            remotePath = spec.remotePath,
            totalBytes = spec.totalBytes,
            isUpload = spec.direction == TransferDirection.UPLOAD,
            displayName = spec.displayName,
            requiresUnmeteredNetwork = spec.requiresUnmeteredNetwork,
        )

    fun installUidtHooks(context: Context, runner: TransferJobRunner) {
        UserInitiatedTransferJobService.notificationCopy = buildTransferNotificationCopy(context)
        UserInitiatedTransferJobService.notificationCopyProvider = { ctx -> buildTransferNotificationCopy(ctx) }
        UserInitiatedTransferJobService.runner = runner
    }

    fun clearUidtHooks() {
        UserInitiatedTransferJobService.clearHooks()
    }

    fun defaultUploadRootForPlatform(platform: ServerPlatform?): String =
        if (platform == ServerPlatform.WINDOWS) WINDOWS_UPLOAD_ROOT else POSIX_UPLOAD_ROOT

    /**
     * Validates and sanitizes an untrusted picker `DISPLAY_NAME` into a safe single remote
     * entry name passing [EntryName.validate], never traversing `../` or crashing on bad bytes.
     */
    fun sanitizeUploadFileName(rawName: String?): String {
        val trimmed = rawName?.trim().orEmpty()
        if (trimmed.isNotEmpty() && runCatching { EntryName.validate(trimmed) }.isSuccess) {
            return trimmed
        }
        val sb = StringBuilder(trimmed.length)
        for (ch in trimmed) {
            when {
                ch == '/' || ch == '\\' -> sb.append('_')
                ch.code < 0x20 || ch.code == 0x7F -> continue
                else -> sb.append(ch)
            }
        }
        var candidate = sb.toString().trim()
        if (candidate.isEmpty() || candidate == "." || candidate == "..") {
            return FALLBACK_UPLOAD_NAME
        }
        while (candidate.toByteArray(Charsets.UTF_8).size > EntryName.MAX_UTF8_BYTES) {
            candidate = candidate.dropLast(1)
        }
        return if (runCatching { EntryName.validate(candidate) }.isSuccess) {
            candidate
        } else {
            FALLBACK_UPLOAD_NAME
        }
    }

    /**
     * Creates a [PlatformGitChannel] wired to the shared [ServerPlatformStore] so PR #1055
     * Windows fallback immediately persists [ServerPlatform.WINDOWS] for subsequent runs.
     */
    fun createPlatformGitChannel(
        serverId: String,
        session: SshSession,
        platformStore: ServerPlatformStore,
    ): PlatformGitChannel = PlatformGitChannel(
        persistent = null,
        knownPlatform = { platformStore.read(serverId) },
        direct = { command, timeoutMs ->
            val result = session.exec(
                command = command,
                timeoutMs = timeoutMs ?: SshSession.DEFAULT_EXEC_TIMEOUT_MS,
            )
            if (result.exitCode == 0 && command.contains("-EncodedCommand ")) {
                if (platformStore.read(serverId) != ServerPlatform.WINDOWS) {
                    platformStore.record(serverId, ServerPlatform.WINDOWS)
                }
            }
            result
        },
    )

    /**
     * Creates an on-demand [HostMonitorCollector] (zero polling) that records discovered
     * host platforms back into the shared [ServerPlatformStore].
     */
    fun createHostMonitorCollector(
        serverId: String,
        session: SshSession,
        platformStore: ServerPlatformStore,
        clock: AppClock = AppClock.System,
    ): HostMonitorCollector = HostMonitorCollector(
        session = session,
        knownPlatform = { platformStore.read(serverId) },
        clock = clock,
        onPlatformDetected = { platform ->
            platformStore.record(serverId, platform)
        },
    )

    fun findHelperTreeLocation(
        activeSession: OpenSessionRecord?,
        machines: List<TreeMachine>,
    ): TreeConversationLocation? {
        if (activeSession == null || machines.isEmpty()) return null
        val tree = ConversationTree(machines)
        tree.location(activeSession.id, serverId = activeSession.serverId)?.let { return it }
        val targetIdentity = activeSession.target?.canonicalIdentity
        if (!targetIdentity.isNullOrBlank()) {
            tree.location(targetIdentity, serverId = activeSession.serverId)?.let { return it }
            for (machine in machines) {
                if (machine.serverId != activeSession.serverId) continue
                for (group in machine.groups) {
                    for (conv in group.conversations) {
                        for (helper in conv.helpers) {
                            if (helper.target?.canonicalIdentity == targetIdentity ||
                                helper.id == targetIdentity
                            ) {
                                return TreeConversationLocation(machine, group, helper, parent = conv)
                            }
                        }
                    }
                }
            }
        }
        return null
    }

    fun buildHelperTreePeekState(
        activeSession: OpenSessionRecord?,
        machines: List<TreeMachine>,
        expanded: Boolean = false,
    ): HelperTreePeekState? {
        val loc = findHelperTreeLocation(activeSession, machines) ?: return null
        val parent = loc.parent
        return if (parent != null) {
            val parentId = nodeIdentifier(parent)
            val currentId = nodeIdentifier(loc.conversation)
            HelperTreePeekState(
                parentId = parentId,
                parentTitle = parent.title,
                currentNodeId = currentId,
                helpers = parent.helpers.map { helper ->
                    helper.toHelperTreeNodeUi(isCurrent = nodeIdentifier(helper) == currentId)
                },
                isExpanded = expanded,
            )
        } else if (loc.conversation.hasHelpers) {
            val parentId = nodeIdentifier(loc.conversation)
            HelperTreePeekState(
                parentId = parentId,
                parentTitle = loc.conversation.title,
                currentNodeId = parentId,
                helpers = loc.conversation.helpers.map { helper ->
                    helper.toHelperTreeNodeUi(isCurrent = false)
                },
                isExpanded = expanded,
            )
        } else {
            null
        }
    }

    internal fun nodeIdentifier(conv: TreeConversation): String =
        conv.target?.canonicalIdentity ?: conv.openSessionId ?: conv.id

    private fun TreeConversation.toHelperTreeNodeUi(isCurrent: Boolean): HelperTreeNodeUi =
        HelperTreeNodeUi(
            id = nodeIdentifier(this),
            title = title,
            status = mapHelperStatus(activity, isFinished),
            summary = message?.takeIf { it.isNotBlank() },
            isCurrent = isCurrent,
        )

    private fun mapHelperStatus(activity: String?, isFinished: Boolean): HelperTreeNodeStatus =
        when (activity?.trim()?.lowercase()) {
            "blocked", "question", "approval", "attention", "needs_you", "approval_required" ->
                HelperTreeNodeStatus.NEEDS_YOU
            "working", "running", "task_started" -> HelperTreeNodeStatus.WORKING
            "error", "failed" -> HelperTreeNodeStatus.ERROR
            "done", "completed", "task_complete" -> HelperTreeNodeStatus.DONE
            else -> if (isFinished) HelperTreeNodeStatus.DONE else HelperTreeNodeStatus.IDLE
        }
}
