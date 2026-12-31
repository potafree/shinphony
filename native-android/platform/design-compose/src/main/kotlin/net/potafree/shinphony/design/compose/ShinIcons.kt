package net.potafree.shinphony.design.compose

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Crisp monochrome SF-Symbols-proportioned vector icons built directly with [ImageVector.Builder]
 * (24dp viewport, 1.75f stroke, round caps/joins, zero material-icons-extended APK bloat).
 */
object ShinIcons {

    // --- Navigation & Chrome ---

    val Back: ImageVector by lazy {
        shinIcon("Shin.Back") {
            stroke {
                moveTo(15f, 18.5f)
                lineTo(8.5f, 12f)
                lineTo(15f, 5.5f)
            }
        }
    }

    val ChevronRight: ImageVector by lazy {
        shinIcon("Shin.ChevronRight") {
            stroke {
                moveTo(9f, 5.5f)
                lineTo(15.5f, 12f)
                lineTo(9f, 18.5f)
            }
        }
    }

    val ChevronDown: ImageVector by lazy {
        shinIcon("Shin.ChevronDown") {
            stroke {
                moveTo(5.5f, 9f)
                lineTo(12f, 15.5f)
                lineTo(18.5f, 9f)
            }
        }
    }

    val ChevronUpDown: ImageVector by lazy {
        shinIcon("Shin.ChevronUpDown") {
            stroke {
                moveTo(7.5f, 9.5f)
                lineTo(12f, 5f)
                lineTo(16.5f, 9.5f)
            }
            stroke {
                moveTo(7.5f, 14.5f)
                lineTo(12f, 19f)
                lineTo(16.5f, 14.5f)
            }
        }
    }

    val Close: ImageVector by lazy {
        shinIcon("Shin.Close") {
            stroke {
                moveTo(6.5f, 6.5f)
                lineTo(17.5f, 17.5f)
            }
            stroke {
                moveTo(17.5f, 6.5f)
                lineTo(6.5f, 17.5f)
            }
        }
    }

    val More: ImageVector by lazy {
        shinIcon("Shin.More") {
            dot(6f, 12f, 1.35f)
            dot(12f, 12f, 1.35f)
            dot(18f, 12f, 1.35f)
        }
    }

    val Plus: ImageVector by lazy {
        shinIcon("Shin.Plus") {
            stroke {
                moveTo(12f, 5f)
                lineTo(12f, 19f)
            }
            stroke {
                moveTo(5f, 12f)
                lineTo(19f, 12f)
            }
        }
    }

    val Search: ImageVector by lazy {
        shinIcon("Shin.Search") {
            stroke { circlePath(10.75f, 10.75f, 6.25f) }
            stroke {
                moveTo(15.4f, 15.4f)
                lineTo(19.75f, 19.75f)
            }
        }
    }

    val Check: ImageVector by lazy {
        shinIcon("Shin.Check") {
            stroke {
                moveTo(5f, 12.5f)
                lineTo(9.75f, 17.25f)
                lineTo(19f, 7.25f)
            }
        }
    }

    val Refresh: ImageVector by lazy {
        shinIcon("Shin.Refresh") {
            stroke {
                moveTo(19f, 12.25f)
                arcTo(7f, 7f, 0f, true, true, 17.2f, 7.55f)
            }
            stroke {
                moveTo(18.25f, 4.75f)
                lineTo(18.25f, 8.75f)
                lineTo(14.25f, 8.75f)
            }
        }
    }

    val Settings: ImageVector by lazy {
        shinIcon("Shin.Settings") {
            stroke { circlePath(12f, 12f, 2.75f) }
            stroke { circlePath(12f, 12f, 6.25f) }
            stroke {
                moveTo(12f, 3.25f)
                lineTo(12f, 5.75f)
                moveTo(12f, 18.25f)
                lineTo(12f, 20.75f)
                moveTo(3.25f, 12f)
                lineTo(5.75f, 12f)
                moveTo(18.25f, 12f)
                lineTo(20.75f, 12f)
                moveTo(5.8f, 5.8f)
                lineTo(7.55f, 7.55f)
                moveTo(16.45f, 16.45f)
                lineTo(18.2f, 18.2f)
                moveTo(18.2f, 5.8f)
                lineTo(16.45f, 7.55f)
                moveTo(7.55f, 16.45f)
                lineTo(5.8f, 18.2f)
            }
        }
    }

    val Sliders: ImageVector by lazy {
        shinIcon("Shin.Sliders") {
            stroke {
                moveTo(4f, 7f)
                lineTo(8.5f, 7f)
                moveTo(12.5f, 7f)
                lineTo(20f, 7f)
            }
            stroke { circlePath(10.5f, 7f, 2f) }
            stroke {
                moveTo(4f, 12f)
                lineTo(13.5f, 12f)
                moveTo(17.5f, 12f)
                lineTo(20f, 12f)
            }
            stroke { circlePath(15.5f, 12f, 2f) }
            stroke {
                moveTo(4f, 17f)
                lineTo(7.5f, 17f)
                moveTo(11.5f, 17f)
                lineTo(20f, 17f)
            }
            stroke { circlePath(9.5f, 17f, 2f) }
        }
    }

    // --- Home & Hosts ---

    val Computer: ImageVector by lazy {
        shinIcon("Shin.Computer") {
            stroke { roundedRectPath(3.25f, 4.5f, 17.5f, 11.75f, 2f) }
            stroke {
                moveTo(8.5f, 19.75f)
                lineTo(15.5f, 19.75f)
                moveTo(12f, 16.25f)
                lineTo(12f, 19.75f)
            }
        }
    }

    val Terminal: ImageVector by lazy {
        shinIcon("Shin.Terminal") {
            stroke { roundedRectPath(3.25f, 4.5f, 17.5f, 15f, 2.5f) }
            stroke {
                moveTo(7.5f, 9.25f)
                lineTo(10.75f, 12f)
                lineTo(7.5f, 14.75f)
            }
            stroke {
                moveTo(12.75f, 14.75f)
                lineTo(16.5f, 14.75f)
            }
        }
    }

    val RemoteScreen: ImageVector by lazy {
        shinIcon("Shin.RemoteScreen") {
            stroke { roundedRectPath(3.25f, 4.5f, 17.5f, 12f, 2.25f) }
            stroke {
                moveTo(9f, 20f)
                lineTo(15f, 20f)
            }
            stroke {
                moveTo(8f, 10.5f)
                lineTo(10.5f, 8f)
                lineTo(16f, 13.5f)
            }
            stroke {
                moveTo(13.25f, 8f)
                lineTo(16f, 8f)
                lineTo(16f, 10.75f)
            }
        }
    }

    val Folder: ImageVector by lazy {
        shinIcon("Shin.Folder") {
            stroke {
                moveTo(3.5f, 7f)
                arcTo(2f, 2f, 0f, false, true, 5.5f, 5f)
                lineTo(9.4f, 5f)
                lineTo(11.3f, 7.25f)
                lineTo(18.5f, 7.25f)
                arcTo(2f, 2f, 0f, false, true, 20.5f, 9.25f)
                lineTo(20.5f, 17f)
                arcTo(2f, 2f, 0f, false, true, 18.5f, 19f)
                lineTo(5.5f, 19f)
                arcTo(2f, 2f, 0f, false, true, 3.5f, 17f)
                close()
            }
        }
    }

    val GitBranch: ImageVector by lazy {
        shinIcon("Shin.GitBranch") {
            stroke { circlePath(7f, 6.25f, 2.25f) }
            stroke { circlePath(7f, 17.75f, 2.25f) }
            stroke { circlePath(17f, 8.75f, 2.25f) }
            stroke {
                moveTo(7f, 8.5f)
                lineTo(7f, 15.5f)
            }
            stroke {
                moveTo(17f, 11f)
                curveTo(17f, 14.75f, 11.5f, 14.25f, 7f, 15.5f)
            }
        }
    }

    val Activity: ImageVector by lazy {
        shinIcon("Shin.Activity") {
            stroke {
                moveTo(3f, 12f)
                lineTo(6.75f, 12f)
                lineTo(9.25f, 5.5f)
                lineTo(14.25f, 18.5f)
                lineTo(16.75f, 12f)
                lineTo(21f, 12f)
            }
        }
    }

    val Edit: ImageVector by lazy {
        shinIcon("Shin.Edit") {
            stroke {
                moveTo(15.25f, 4.75f)
                lineTo(19.25f, 8.75f)
                lineTo(9f, 19f)
                lineTo(4.75f, 19.75f)
                lineTo(5.5f, 15.5f)
                close()
            }
            stroke {
                moveTo(13.25f, 6.75f)
                lineTo(17.25f, 10.75f)
            }
        }
    }

    val Trash: ImageVector by lazy {
        shinIcon("Shin.Trash") {
            stroke {
                moveTo(4.5f, 6.5f)
                lineTo(19.5f, 6.5f)
            }
            stroke {
                moveTo(9f, 6.5f)
                lineTo(9.75f, 4.25f)
                lineTo(14.25f, 4.25f)
                lineTo(15f, 6.5f)
            }
            stroke {
                moveTo(6.5f, 6.5f)
                lineTo(7.4f, 18.25f)
                arcTo(1.75f, 1.75f, 0f, false, false, 9.15f, 19.85f)
                lineTo(14.85f, 19.85f)
                arcTo(1.75f, 1.75f, 0f, false, false, 16.6f, 18.25f)
                lineTo(17.5f, 6.5f)
            }
            stroke {
                moveTo(10.25f, 10.25f)
                lineTo(10.25f, 16f)
                moveTo(13.75f, 10.25f)
                lineTo(13.75f, 16f)
            }
        }
    }

    val QrCode: ImageVector by lazy {
        shinIcon("Shin.QrCode") {
            stroke { roundedRectPath(4f, 4f, 6f, 6f, 1.2f) }
            stroke { roundedRectPath(14f, 4f, 6f, 6f, 1.2f) }
            stroke { roundedRectPath(4f, 14f, 6f, 6f, 1.2f) }
            stroke {
                moveTo(14f, 14f)
                lineTo(14f, 16.5f)
                moveTo(14f, 19.75f)
                lineTo(17f, 19.75f)
                moveTo(17f, 14f)
                lineTo(20f, 14f)
                lineTo(20f, 17f)
                moveTo(20f, 19.75f)
                lineTo(20f, 19.75f)
            }
        }
    }

    val Link: ImageVector by lazy {
        shinIcon("Shin.Link") {
            stroke {
                moveTo(10.25f, 13.75f)
                lineTo(13.75f, 10.25f)
            }
            stroke {
                moveTo(13f, 6.75f)
                lineTo(15f, 4.75f)
                arcTo(3.2f, 3.2f, 0f, false, true, 19.5f, 9.25f)
                lineTo(17.5f, 11.25f)
            }
            stroke {
                moveTo(11f, 17.25f)
                lineTo(9f, 19.25f)
                arcTo(3.2f, 3.2f, 0f, false, true, 4.5f, 14.75f)
                lineTo(6.5f, 12.75f)
            }
        }
    }

    val Shield: ImageVector by lazy {
        shinIcon("Shin.Shield") {
            stroke {
                moveTo(12f, 3.5f)
                lineTo(18.75f, 6.25f)
                lineTo(18.75f, 11.75f)
                curveTo(18.75f, 16.25f, 15.8f, 19.1f, 12f, 20.5f)
                curveTo(8.2f, 19.1f, 5.25f, 16.25f, 5.25f, 11.75f)
                lineTo(5.25f, 6.25f)
                close()
            }
        }
    }

    val Key: ImageVector by lazy {
        shinIcon("Shin.Key") {
            stroke { circlePath(8.25f, 15.75f, 3.75f) }
            stroke {
                moveTo(11f, 13f)
                lineTo(19.5f, 4.5f)
                moveTo(16.5f, 7.5f)
                lineTo(19.25f, 10.25f)
                moveTo(14.25f, 9.75f)
                lineTo(16.5f, 12f)
            }
        }
    }

    val Bell: ImageVector by lazy {
        shinIcon("Shin.Bell") {
            stroke {
                moveTo(6.5f, 14.5f)
                lineTo(6.5f, 10.5f)
                arcTo(5.5f, 5.5f, 0f, false, true, 17.5f, 10.5f)
                lineTo(17.5f, 14.5f)
                lineTo(19.25f, 17f)
                lineTo(4.75f, 17f)
                close()
            }
            stroke {
                moveTo(9.75f, 17.5f)
                arcTo(2.25f, 2.25f, 0f, false, false, 14.25f, 17.5f)
            }
        }
    }

    val Warning: ImageVector by lazy {
        shinIcon("Shin.Warning") {
            stroke {
                moveTo(10.6f, 4.6f)
                arcTo(1.6f, 1.6f, 0f, false, true, 13.4f, 4.6f)
                lineTo(20.1f, 16.9f)
                arcTo(1.6f, 1.6f, 0f, false, true, 18.7f, 19.25f)
                lineTo(5.3f, 19.25f)
                arcTo(1.6f, 1.6f, 0f, false, true, 3.9f, 16.9f)
                close()
            }
            stroke {
                moveTo(12f, 9.25f)
                lineTo(12f, 13.25f)
            }
            dot(12f, 16.15f, 1f)
        }
    }

    val Info: ImageVector by lazy {
        shinIcon("Shin.Info") {
            stroke { circlePath(12f, 12f, 8.25f) }
            stroke {
                moveTo(12f, 11.25f)
                lineTo(12f, 16.25f)
            }
            dot(12f, 8.1f, 1.05f)
        }
    }

    // --- Terminal & Input ---

    val Keyboard: ImageVector by lazy {
        shinIcon("Shin.Keyboard") {
            stroke { roundedRectPath(3f, 6f, 18f, 12f, 2.25f) }
            stroke {
                moveTo(6.75f, 10f)
                lineTo(7.25f, 10f)
                moveTo(10.25f, 10f)
                lineTo(10.75f, 10f)
                moveTo(13.75f, 10f)
                lineTo(14.25f, 10f)
                moveTo(17.25f, 10f)
                lineTo(17.75f, 10f)
                moveTo(8f, 14.25f)
                lineTo(16f, 14.25f)
            }
        }
    }

    val Mic: ImageVector by lazy {
        shinIcon("Shin.Mic") {
            stroke { roundedRectPath(9f, 3.75f, 6f, 9.75f, 3f) }
            stroke {
                moveTo(6.25f, 11.25f)
                arcTo(5.75f, 5.75f, 0f, false, false, 17.75f, 11.25f)
            }
            stroke {
                moveTo(12f, 17f)
                lineTo(12f, 20.25f)
                moveTo(9f, 20.25f)
                lineTo(15f, 20.25f)
            }
        }
    }

    val Paperclip: ImageVector by lazy {
        shinIcon("Shin.Paperclip") {
            stroke {
                moveTo(18.5f, 11.5f)
                lineTo(10.75f, 19.25f)
                arcTo(4.25f, 4.25f, 0f, false, true, 4.75f, 13.25f)
                lineTo(13.25f, 4.75f)
                arcTo(2.75f, 2.75f, 0f, false, true, 17.15f, 8.65f)
                lineTo(9.4f, 16.4f)
                arcTo(1.25f, 1.25f, 0f, false, true, 7.65f, 14.65f)
                lineTo(14.25f, 8.05f)
            }
        }
    }

    val Copy: ImageVector by lazy {
        shinIcon("Shin.Copy") {
            stroke { roundedRectPath(8.75f, 8.75f, 11.25f, 11.25f, 2f) }
            stroke {
                moveTo(15.25f, 8.75f)
                lineTo(15.25f, 6f)
                arcTo(2f, 2f, 0f, false, false, 13.25f, 4f)
                lineTo(6f, 4f)
                arcTo(2f, 2f, 0f, false, false, 4f, 6f)
                lineTo(4f, 13.25f)
                arcTo(2f, 2f, 0f, false, false, 6f, 15.25f)
                lineTo(8.75f, 15.25f)
            }
        }
    }

    val Paste: ImageVector by lazy {
        shinIcon("Shin.Paste") {
            stroke { roundedRectPath(8.5f, 3.5f, 7f, 3.5f, 1.25f) }
            stroke {
                moveTo(15.5f, 5.25f)
                lineTo(17.5f, 5.25f)
                arcTo(2f, 2f, 0f, false, true, 19.5f, 7.25f)
                lineTo(19.5f, 18.25f)
                arcTo(2f, 2f, 0f, false, true, 17.5f, 20.25f)
                lineTo(6.5f, 20.25f)
                arcTo(2f, 2f, 0f, false, true, 4.5f, 18.25f)
                lineTo(4.5f, 7.25f)
                arcTo(2f, 2f, 0f, false, true, 6.5f, 5.25f)
                lineTo(8.5f, 5.25f)
            }
        }
    }

    val Layers: ImageVector by lazy {
        shinIcon("Shin.Layers") {
            stroke {
                moveTo(12f, 4.25f)
                lineTo(20f, 8.5f)
                lineTo(12f, 12.75f)
                lineTo(4f, 8.5f)
                close()
            }
            stroke {
                moveTo(4f, 12.5f)
                lineTo(12f, 16.75f)
                lineTo(20f, 12.5f)
            }
            stroke {
                moveTo(4f, 16.25f)
                lineTo(12f, 20.25f)
                lineTo(20f, 16.25f)
            }
        }
    }

    val MessageSquare: ImageVector by lazy {
        shinIcon("Shin.MessageSquare") {
            stroke {
                moveTo(5.5f, 4.5f)
                lineTo(18.5f, 4.5f)
                arcTo(2f, 2f, 0f, false, true, 20.5f, 6.5f)
                lineTo(20.5f, 15f)
                arcTo(2f, 2f, 0f, false, true, 18.5f, 17f)
                lineTo(8.75f, 17f)
                lineTo(4.5f, 20f)
                lineTo(4.5f, 6.5f)
                arcTo(2f, 2f, 0f, false, true, 5.5f, 4.5f)
                close()
            }
        }
    }

    val Sparkle: ImageVector by lazy {
        shinIcon("Shin.Sparkle") {
            stroke {
                moveTo(12f, 3.75f)
                curveTo(12.6f, 8.2f, 15.8f, 11.4f, 20.25f, 12f)
                curveTo(15.8f, 12.6f, 12.6f, 15.8f, 12f, 20.25f)
                curveTo(11.4f, 15.8f, 8.2f, 12.6f, 3.75f, 12f)
                curveTo(8.2f, 11.4f, 11.4f, 8.2f, 12f, 3.75f)
                close()
            }
        }
    }

    val CircleDot: ImageVector by lazy {
        shinIcon("Shin.CircleDot") {
            stroke { circlePath(12f, 12f, 8f) }
            dot(12f, 12f, 2.75f)
        }
    }

    val ArrowUp: ImageVector by lazy {
        shinIcon("Shin.ArrowUp") {
            stroke {
                moveTo(12f, 19f)
                lineTo(12f, 5.5f)
            }
            stroke {
                moveTo(6.5f, 11f)
                lineTo(12f, 5.5f)
                lineTo(17.5f, 11f)
            }
        }
    }

    val ArrowDown: ImageVector by lazy {
        shinIcon("Shin.ArrowDown") {
            stroke {
                moveTo(12f, 5f)
                lineTo(12f, 18.5f)
            }
            stroke {
                moveTo(6.5f, 13f)
                lineTo(12f, 18.5f)
                lineTo(17.5f, 13f)
            }
        }
    }

    val ArrowLeft: ImageVector by lazy {
        shinIcon("Shin.ArrowLeft") {
            stroke {
                moveTo(19f, 12f)
                lineTo(5.5f, 12f)
            }
            stroke {
                moveTo(11f, 6.5f)
                lineTo(5.5f, 12f)
                lineTo(11f, 17.5f)
            }
        }
    }

    val ArrowRight: ImageVector by lazy {
        shinIcon("Shin.ArrowRight") {
            stroke {
                moveTo(5f, 12f)
                lineTo(18.5f, 12f)
            }
            stroke {
                moveTo(13f, 6.5f)
                lineTo(18.5f, 12f)
                lineTo(13f, 17.5f)
            }
        }
    }

    val CornerDownLeft: ImageVector by lazy {
        shinIcon("Shin.CornerDownLeft") {
            stroke {
                moveTo(18.5f, 6f)
                lineTo(18.5f, 12f)
                arcTo(2.5f, 2.5f, 0f, false, true, 16f, 14.5f)
                lineTo(6f, 14.5f)
            }
            stroke {
                moveTo(9.75f, 10.75f)
                lineTo(6f, 14.5f)
                lineTo(9.75f, 18.25f)
            }
        }
    }

    // --- Remote Screen & Files ---

    val Touchpad: ImageVector by lazy {
        shinIcon("Shin.Touchpad") {
            stroke { roundedRectPath(3.5f, 4.5f, 17f, 15f, 2.25f) }
            stroke {
                moveTo(3.5f, 14.75f)
                lineTo(20.5f, 14.75f)
                moveTo(12f, 14.75f)
                lineTo(12f, 19.5f)
            }
        }
    }

    val Hand: ImageVector by lazy {
        shinIcon("Shin.Hand") {
            stroke {
                moveTo(7.5f, 12.25f)
                lineTo(7.5f, 7.25f)
                arcTo(1.25f, 1.25f, 0f, false, true, 10f, 7.25f)
                lineTo(10f, 11.25f)
                lineTo(10f, 5.75f)
                arcTo(1.25f, 1.25f, 0f, false, true, 12.5f, 5.75f)
                lineTo(12.5f, 11.25f)
                lineTo(12.5f, 6.5f)
                arcTo(1.25f, 1.25f, 0f, false, true, 15f, 6.5f)
                lineTo(15f, 11.5f)
                lineTo(15f, 8.75f)
                arcTo(1.25f, 1.25f, 0f, false, true, 17.5f, 8.75f)
                lineTo(17.5f, 14.5f)
                curveTo(17.5f, 18f, 15f, 20f, 11.75f, 20f)
                curveTo(9f, 20f, 7.25f, 18.5f, 6f, 16f)
                lineTo(4.75f, 13.5f)
                arcTo(1.3f, 1.3f, 0f, false, true, 7f, 12.2f)
                close()
            }
        }
    }

    val Maximize: ImageVector by lazy {
        shinIcon("Shin.Maximize") {
            stroke {
                moveTo(14.5f, 4.75f)
                lineTo(19.25f, 4.75f)
                lineTo(19.25f, 9.5f)
                moveTo(19.25f, 4.75f)
                lineTo(13.75f, 10.25f)
            }
            stroke {
                moveTo(9.5f, 19.25f)
                lineTo(4.75f, 19.25f)
                lineTo(4.75f, 14.5f)
                moveTo(4.75f, 19.25f)
                lineTo(10.25f, 13.75f)
            }
        }
    }

    val Eye: ImageVector by lazy {
        shinIcon("Shin.Eye") {
            stroke {
                moveTo(2.75f, 12f)
                curveTo(5f, 7.5f, 8.2f, 5.75f, 12f, 5.75f)
                curveTo(15.8f, 5.75f, 19f, 7.5f, 21.25f, 12f)
                curveTo(19f, 16.5f, 15.8f, 18.25f, 12f, 18.25f)
                curveTo(8.2f, 18.25f, 5f, 16.5f, 2.75f, 12f)
                close()
            }
            stroke { circlePath(12f, 12f, 2.75f) }
        }
    }

    val FileText: ImageVector by lazy {
        shinIcon("Shin.FileText") {
            stroke {
                moveTo(6.5f, 3.75f)
                lineTo(14f, 3.75f)
                lineTo(18.5f, 8.25f)
                lineTo(18.5f, 18.25f)
                arcTo(2f, 2f, 0f, false, true, 16.5f, 20.25f)
                lineTo(7.5f, 20.25f)
                arcTo(2f, 2f, 0f, false, true, 5.5f, 18.25f)
                lineTo(5.5f, 5.75f)
                arcTo(2f, 2f, 0f, false, true, 6.5f, 3.75f)
                close()
            }
            stroke {
                moveTo(13.75f, 3.75f)
                lineTo(13.75f, 8.5f)
                lineTo(18.5f, 8.5f)
            }
            stroke {
                moveTo(8.75f, 12.75f)
                lineTo(15.25f, 12.75f)
                moveTo(8.75f, 16f)
                lineTo(13.5f, 16f)
            }
        }
    }

    val Code: ImageVector by lazy {
        shinIcon("Shin.Code") {
            stroke {
                moveTo(8.25f, 7.5f)
                lineTo(3.75f, 12f)
                lineTo(8.25f, 16.5f)
            }
            stroke {
                moveTo(15.75f, 7.5f)
                lineTo(20.25f, 12f)
                lineTo(15.75f, 16.5f)
            }
            stroke {
                moveTo(13.5f, 5.5f)
                lineTo(10.5f, 18.5f)
            }
        }
    }

    val Image: ImageVector by lazy {
        shinIcon("Shin.Image") {
            stroke { roundedRectPath(3.75f, 4.5f, 16.5f, 15f, 2.25f) }
            stroke { circlePath(8.75f, 9.25f, 1.5f) }
            stroke {
                moveTo(5.25f, 17.75f)
                lineTo(10f, 13f)
                lineTo(13f, 15.75f)
                lineTo(16f, 12.25f)
                lineTo(19.5f, 16.25f)
            }
        }
    }

    val Globe: ImageVector by lazy {
        shinIcon("Shin.Globe") {
            stroke { circlePath(12f, 12f, 8.25f) }
            stroke {
                moveTo(3.75f, 12f)
                lineTo(20.25f, 12f)
            }
            stroke {
                moveTo(12f, 3.75f)
                curveTo(14.75f, 6.25f, 15.75f, 9f, 15.75f, 12f)
                curveTo(15.75f, 15f, 14.75f, 17.75f, 12f, 20.25f)
                curveTo(9.25f, 17.75f, 8.25f, 15f, 8.25f, 12f)
                curveTo(8.25f, 9f, 9.25f, 6.25f, 12f, 3.75f)
                close()
            }
        }
    }

    val Sun: ImageVector by lazy {
        shinIcon("Shin.Sun") {
            stroke { circlePath(12f, 12f, 3.75f) }
            stroke {
                moveTo(12f, 3.25f)
                lineTo(12f, 5.25f)
                moveTo(12f, 18.75f)
                lineTo(12f, 20.75f)
                moveTo(3.25f, 12f)
                lineTo(5.25f, 12f)
                moveTo(18.75f, 12f)
                lineTo(20.75f, 12f)
                moveTo(5.8f, 5.8f)
                lineTo(7.2f, 7.2f)
                moveTo(16.8f, 16.8f)
                lineTo(18.2f, 18.2f)
                moveTo(18.2f, 5.8f)
                lineTo(16.8f, 7.2f)
                moveTo(7.2f, 16.8f)
                lineTo(5.8f, 18.2f)
            }
        }
    }

    val Moon: ImageVector by lazy {
        shinIcon("Shin.Moon") {
            stroke {
                moveTo(19.25f, 14.25f)
                arcTo(7.5f, 7.5f, 0f, true, true, 9.75f, 4.75f)
                arcTo(5.75f, 5.75f, 0f, false, false, 19.25f, 14.25f)
                close()
            }
        }
    }

    val Lock: ImageVector by lazy {
        shinIcon("Shin.Lock") {
            stroke { roundedRectPath(5f, 10.5f, 14f, 9.5f, 2f) }
            stroke {
                moveTo(8.25f, 10.5f)
                lineTo(8.25f, 7.75f)
                arcTo(3.75f, 3.75f, 0f, false, true, 15.75f, 7.75f)
                lineTo(15.75f, 10.5f)
            }
            dot(12f, 15.25f, 1.15f)
        }
    }

    val Disconnect: ImageVector by lazy {
        shinIcon("Shin.Disconnect") {
            stroke {
                moveTo(12f, 4f)
                lineTo(12f, 11.5f)
            }
            stroke {
                moveTo(7.25f, 6.75f)
                arcTo(7.25f, 7.25f, 0f, true, false, 16.75f, 6.75f)
            }
        }
    }

    /** Complete ordered registry of all Shinphony vector icons for audits and showcases. */
    val all: Map<String, ImageVector> by lazy {
        linkedMapOf(
            "Back" to Back,
            "ChevronRight" to ChevronRight,
            "ChevronDown" to ChevronDown,
            "ChevronUpDown" to ChevronUpDown,
            "Close" to Close,
            "More" to More,
            "Plus" to Plus,
            "Search" to Search,
            "Check" to Check,
            "Refresh" to Refresh,
            "Settings" to Settings,
            "Sliders" to Sliders,
            "Computer" to Computer,
            "Terminal" to Terminal,
            "RemoteScreen" to RemoteScreen,
            "Folder" to Folder,
            "GitBranch" to GitBranch,
            "Activity" to Activity,
            "Edit" to Edit,
            "Trash" to Trash,
            "QrCode" to QrCode,
            "Link" to Link,
            "Shield" to Shield,
            "Key" to Key,
            "Bell" to Bell,
            "Warning" to Warning,
            "Info" to Info,
            "Keyboard" to Keyboard,
            "Mic" to Mic,
            "Paperclip" to Paperclip,
            "Copy" to Copy,
            "Paste" to Paste,
            "Layers" to Layers,
            "MessageSquare" to MessageSquare,
            "Sparkle" to Sparkle,
            "CircleDot" to CircleDot,
            "ArrowUp" to ArrowUp,
            "ArrowDown" to ArrowDown,
            "ArrowLeft" to ArrowLeft,
            "ArrowRight" to ArrowRight,
            "CornerDownLeft" to CornerDownLeft,
            "Touchpad" to Touchpad,
            "Hand" to Hand,
            "Maximize" to Maximize,
            "Eye" to Eye,
            "FileText" to FileText,
            "Code" to Code,
            "Image" to Image,
            "Globe" to Globe,
            "Sun" to Sun,
            "Moon" to Moon,
            "Lock" to Lock,
            "Disconnect" to Disconnect,
        )
    }

    private const val STROKE_WIDTH = 1.75f
    private val STROKE_BRUSH = SolidColor(Color.Black)

    private fun shinIcon(name: String, block: ImageVector.Builder.() -> Unit): ImageVector =
        ImageVector.Builder(
            name = name,
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply(block).build()

    private fun ImageVector.Builder.stroke(block: PathBuilder.() -> Unit) {
        path(
            stroke = STROKE_BRUSH,
            strokeLineWidth = STROKE_WIDTH,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
            pathBuilder = block,
        )
    }

    private fun ImageVector.Builder.dot(cx: Float, cy: Float, r: Float) {
        path(fill = STROKE_BRUSH) {
            circlePath(cx, cy, r)
        }
    }

    private fun PathBuilder.circlePath(cx: Float, cy: Float, r: Float) {
        moveTo(cx + r, cy)
        arcTo(r, r, 0f, true, true, cx - r, cy)
        arcTo(r, r, 0f, true, true, cx + r, cy)
        close()
    }

    private fun PathBuilder.roundedRectPath(x: Float, y: Float, w: Float, h: Float, r: Float) {
        val rr = minOf(r, w / 2f, h / 2f)
        moveTo(x + rr, y)
        lineTo(x + w - rr, y)
        arcTo(rr, rr, 0f, false, true, x + w, y + rr)
        lineTo(x + w, y + h - rr)
        arcTo(rr, rr, 0f, false, true, x + w - rr, y + h)
        lineTo(x + rr, y + h)
        arcTo(rr, rr, 0f, false, true, x, y + h - rr)
        lineTo(x, y + rr)
        arcTo(rr, rr, 0f, false, true, x + rr, y)
        close()
    }
}

@Composable
fun ShinIcon(
    imageVector: ImageVector,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tint: Color = Color(ShinTheme.palette.text),
    size: Dp = 18.dp,
) {
    Icon(
        imageVector = imageVector,
        contentDescription = contentDescription,
        modifier = modifier.size(size),
        tint = tint,
    )
}
