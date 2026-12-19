package com.apanizza.pushups_tracker.wear.ui.theme

import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/** The Astra SVG symbols (24×24, round strokes) as Compose vectors; tint at use site. */
object KonatusIcons {
    private class P(val d: String, val stroke: Float? = 2f, val fill: Boolean = false)

    private fun icon(name: String, vararg paths: P): ImageVector {
        val b = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
        val mask = SolidColor(KonatusColors.IconMask)
        for (p in paths) {
            b.addPath(
                pathData = addPathNodes(p.d),
                fill = if (p.fill) mask else null,
                stroke = if (p.stroke != null) mask else null,
                strokeLineWidth = p.stroke ?: 0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
        return b.build()
    }

    val Walk by lazy { icon("walk", P("M9 5.5 15.5 12 9 18.5", 2.8f)) }
    val Jog by lazy { icon("jog", P("m4.5 5.5 6.5 6.5-6.5 6.5M13 5.5l6.5 6.5-6.5 6.5", 2.8f)) }
    val Run by lazy { icon("run", P("m2 6 5 6-5 6M9 6l5 6-5 6M16 6l5 6-5 6", 2.8f)) }
    val Play by lazy {
        icon("play", P("M6 4.7c0-1.2 1.3-1.9 2.3-1.3l12 7.3c1 .6 1 2 0 2.6l-12 7.3C7.3 21.2 6 20.5 6 19.3Z", null, fill = true))
    }
    val Pause by lazy {
        icon(
            "pause",
            P("M6.4 3.5h2.2a1.4 1.4 0 0 1 1.4 1.4v14.2a1.4 1.4 0 0 1-1.4 1.4H6.4A1.4 1.4 0 0 1 5 19.1V4.9A1.4 1.4 0 0 1 6.4 3.5Z", null, fill = true),
            P("M15.4 3.5h2.2a1.4 1.4 0 0 1 1.4 1.4v14.2a1.4 1.4 0 0 1-1.4 1.4h-2.2A1.4 1.4 0 0 1 14 19.1V4.9a1.4 1.4 0 0 1 1.4-1.4Z", null, fill = true),
        )
    }
    val Skip by lazy { icon("skip", P("M4.5 5.5 15 12 4.5 18.5Z", 1.5f, fill = true), P("M19 5v14", 2.7f)) }
    val Previous by lazy { icon("previous", P("M19.5 5.5 9 12l10.5 6.5Z", 1.5f, fill = true), P("M5 5v14", 2.7f)) }
    val Repeat by lazy { icon("repeat", P("M3 11a9 9 0 1 1 2.65 7.36"), P("M3 4v7h7")) }
    val Check by lazy { icon("check", P("m4.5 12.5 5 5L20 6.5", 2.7f)) }
    val CheckCircle by lazy { icon("check_circle", P("M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0Z"), P("m7.5 12.5 3 3 6-6.5")) }
    val Audio by lazy {
        icon(
            "audio",
            P("M3 15v-3a9 9 0 0 1 18 0v3"),
            P("M5 12h.5a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2Z"),
            P("M18.5 12h.5a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2h-.5a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2Z"),
        )
    }
    val Warning by lazy {
        icon("warning", P("M10.3 4.3a2 2 0 0 1 3.4 0l8 14a2 2 0 0 1-1.7 3H4a2 2 0 0 1-1.7-3Z", 1.9f), P("M12 9v5M12 17.7v.1", 1.9f))
    }
    val Phone by lazy {
        icon(
            "phone",
            P("M8 2h8a3 3 0 0 1 3 3v14a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3V5a3 3 0 0 1 3-3Z", 1.7f),
            P("M10 5h4M11 18.5h2", 1.7f),
        )
    }
    val Sync by lazy {
        icon("sync", P("M20 8a8.5 8.5 0 0 0-14.7-2L3 9"), P("M3 4v5h5"), P("M4 16a8.5 8.5 0 0 0 14.7 2L21 15"), P("M21 20v-5h-5"))
    }
}
