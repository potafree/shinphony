package net.potafree.shinphony.core.connect

enum class NetworkPathKind {
    ONLINE_WIFI,
    ONLINE_CELLULAR,
    ONLINE_OTHER,
    OFFLINE,
}

data class NetworkPathState(
    val kind: NetworkPathKind = NetworkPathKind.OFFLINE,
    val isMetered: Boolean = false,
    val generation: Long = 0L,
) {
    val isOnline: Boolean get() = kind != NetworkPathKind.OFFLINE
}
