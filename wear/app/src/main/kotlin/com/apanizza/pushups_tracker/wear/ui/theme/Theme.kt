package com.apanizza.pushups_tracker.wear.ui.theme

import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import com.apanizza.pushups_tracker.wear.core.model.Pace

/**
 * Aurora for Wear (spec §6.2, Astra design tokens). The ONLY place colours are defined;
 * screens and components read them from here.
 */
object KonatusColors {
    val Background = Color(0xFF000000)      // pure black OLED
    val Surface = Color(0xFF121926)
    val Text = Color(0xFFE8EDF6)
    val Muted = Color(0xFF9AA6BC)
    val Primary = Color(0xFF5CD6F5)
    val OnPrimary = Color(0xFF06151E)
    val Walk = Color(0xFF4FE0A0)
    val Jog = Color(0xFF5CD6F5)
    val Run = Color(0xFFFF6B81)
    val Warning = Color(0xFFFFB86B)
    val Divider = Color(0xFF60708A)
    val Separator = Color(0xFF354052)
    val ArcTrack = Color(0xFF172130)
    val DisabledBackground = Color(0xFF0C1017)
    val DisabledContent = Color(0xFF394355)
    val CompleteBadge = Color(0xFF0B2820)
    val PhoneBadge = Surface
    /** Paint used to build icon masks; the real colour comes from the tint. */
    val IconMask = Color(0xFFFFFFFF)

    val GradientStops = listOf(Color(0xFF8B6CFF), Color(0xFF3CC8F5), Color(0xFF6AF0C8))

    /** Reserved for advancing actions and active progress. */
    val Gradient: Brush = Brush.linearGradient(GradientStops)

    fun pace(p: Pace?): Color = when (p) {
        Pace.WALK -> Walk
        Pace.JOG -> Jog
        Pace.RUN -> Run
        Pace.OTHER, null -> Text
    }
}
