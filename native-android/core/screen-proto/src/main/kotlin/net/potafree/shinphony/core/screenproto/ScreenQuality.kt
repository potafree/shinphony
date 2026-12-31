package net.potafree.shinphony.core.screenproto

/**
 * Engine C quality presets & network-aware bitrate/resolution limits.
 * Parity with `native-ios/Packages/ScreenUI/Sources/ScreenUI/Quality/ScreenQuality.swift`.
 */
enum class ScreenWirePreset(val wireByte: Int) {
    AUTO(0),
    BEST(1),
    DATA_SAVER(2),
    ;

    companion object {
        fun fromWireByte(raw: Int): ScreenWirePreset? = entries.firstOrNull { it.wireByte == raw }
    }
}

enum class ScreenResolutionPreset {
    AUTO,
    P720,
    P1080,
    NATIVE,
}

data class ScreenNetworkPath(
    val isExpensive: Boolean = false,
    val isConstrained: Boolean = false,
    val isSatisfied: Boolean = true,
    val routeSignature: String = "",
) {
    val usesDataSaverInAuto: Boolean get() = isExpensive || isConstrained

    companion object {
        val UNCONSTRAINED = ScreenNetworkPath(
            isExpensive = false,
            isConstrained = false,
            isSatisfied = true,
            routeSignature = "",
        )
    }
}

data class ScreenQualityLimits(
    val presetByte: Int,
    val effectiveWirePreset: ScreenWirePreset,
    val maxBitsPerSecond: Int,
    val maxFps: Int,
    val maxWidth: Int,
    val maxHeight: Int,
) {
    fun toSettingsMessage(): ScreenHostMessage.Settings = ScreenHostMessage.Settings(
        preset = presetByte,
        maxBitsPerSecond = maxBitsPerSecond.toLong(),
        maxFps = maxFps,
        maxWidth = maxWidth,
        maxHeight = maxHeight,
    )

    companion object {
        const val DATA_SAVER_MAX_LONG_SIDE: Int = 1280

        fun resolve(
            wirePreset: ScreenWirePreset,
            resolution: ScreenResolutionPreset = ScreenResolutionPreset.AUTO,
            network: ScreenNetworkPath = ScreenNetworkPath.UNCONSTRAINED,
            maxScreenSidePixels: Int,
            maxMbps: Int? = null,
        ): ScreenQualityLimits {
            val effective = if (wirePreset == ScreenWirePreset.AUTO && network.usesDataSaverInAuto) {
                ScreenWirePreset.DATA_SAVER
            } else {
                wirePreset
            }
            val (baseBps, fps) = when (effective) {
                ScreenWirePreset.AUTO -> 6_000_000 to 60
                ScreenWirePreset.BEST -> 12_000_000 to 60
                ScreenWirePreset.DATA_SAVER -> 1_000_000 to 15
            }
            var side = when (resolution) {
                ScreenResolutionPreset.AUTO -> maxOf(0, maxScreenSidePixels)
                ScreenResolutionPreset.P720 -> 1280
                ScreenResolutionPreset.P1080 -> 1920
                ScreenResolutionPreset.NATIVE -> 0
            }
            if (effective == ScreenWirePreset.DATA_SAVER) {
                side = if (side == 0) DATA_SAVER_MAX_LONG_SIDE else minOf(side, DATA_SAVER_MAX_LONG_SIDE)
            }
            val cappedBps = if (maxMbps != null && maxMbps > 0) {
                minOf(baseBps, maxMbps * 1_000_000)
            } else {
                baseBps
            }
            return ScreenQualityLimits(
                presetByte = effective.wireByte,
                effectiveWirePreset = effective,
                maxBitsPerSecond = cappedBps,
                maxFps = fps,
                maxWidth = side,
                maxHeight = side,
            )
        }
    }
}

enum class ScreenQualityPreset {
    AUTO,
    SHARP,
    BALANCED,
    DATA_SAVER,
    ;

    fun resolveLimits(
        network: ScreenNetworkPath = ScreenNetworkPath.UNCONSTRAINED,
        maxScreenSidePixels: Int = 1704,
    ): ScreenQualityLimits = when (this) {
        AUTO -> ScreenQualityLimits.resolve(
            wirePreset = ScreenWirePreset.AUTO,
            resolution = ScreenResolutionPreset.AUTO,
            network = network,
            maxScreenSidePixels = maxScreenSidePixels,
            maxMbps = null,
        )
        SHARP -> ScreenQualityLimits.resolve(
            wirePreset = ScreenWirePreset.BEST,
            resolution = ScreenResolutionPreset.NATIVE,
            network = network,
            maxScreenSidePixels = maxScreenSidePixels,
            maxMbps = null,
        )
        BALANCED -> ScreenQualityLimits.resolve(
            wirePreset = ScreenWirePreset.BEST,
            resolution = ScreenResolutionPreset.P1080,
            network = network,
            maxScreenSidePixels = maxScreenSidePixels,
            maxMbps = 6,
        )
        DATA_SAVER -> ScreenQualityLimits.resolve(
            wirePreset = ScreenWirePreset.DATA_SAVER,
            resolution = ScreenResolutionPreset.P720,
            network = network,
            maxScreenSidePixels = maxScreenSidePixels,
            maxMbps = null,
        )
    }
}
