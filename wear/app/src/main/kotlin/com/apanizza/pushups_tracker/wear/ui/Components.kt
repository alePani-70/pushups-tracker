package com.apanizza.pushups_tracker.wear.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.rotary.RotaryScrollableDefaults
import androidx.wear.compose.foundation.rotary.rotaryScrollable
import com.apanizza.pushups_tracker.wear.R
import com.apanizza.pushups_tracker.wear.core.model.Pace
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusColors
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusIcons

/**
 * Design scale: the Astra boards are 300 px circles. `d(px)` maps a design length to dp at
 * this screen size (layout, spacing, arc). Text uses `ts(px)`, in sp so the user's font
 * scale (1.3 and beyond) still applies, mapped slightly larger than the layout (S/260 instead
 * of S/300) and never below 12 sp: the 300 px board renders a ~220 dp watch, where the
 * board's 13 px labels would otherwise land at an unreadable 9-10 sp.
 */
data class DesignScale(val screen: Dp) {
    private val u: Float get() = screen.value / 300f
    private val t: Float get() = screen.value / 260f
    fun d(px: Float): Dp = (px * u).dp
    fun ts(px: Float): TextUnit = maxOf(px * t, MIN_TEXT_SP).sp

    companion object {
        const val MIN_TEXT_SP = 12f
    }
}

val LocalDesign = staticCompositionLocalOf { DesignScale(220.dp) }

/** Black round canvas that publishes the [DesignScale] for its content. */
@Composable
fun WatchCanvas(content: @Composable () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize().background(KonatusColors.Background)) {
        val screen = if (maxWidth < maxHeight) maxWidth else maxHeight
        CompositionLocalProvider(LocalDesign provides DesignScale(screen)) { content() }
    }
}

/**
 * Centred column that scrolls (touch + rotary crown) when it does not fit, e.g. with
 * fontScale 1.3. Horizontal padding keeps text inside the round screen.
 */
@Composable
fun RoundScrollColumn(content: @Composable ColumnScope.() -> Unit) {
    WatchCanvas {
        val ds = LocalDesign.current
        val scroll = rememberScrollState()
        val focus = remember { FocusRequester() }
        BoxWithConstraints(Modifier.fillMaxSize()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .rotaryScrollable(RotaryScrollableDefaults.behavior(scroll), focus)
                    .verticalScroll(scroll)
                    .heightIn(min = maxHeight)
                    .padding(horizontal = ds.screen * 0.11f, vertical = ds.screen * 0.1f),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
                content = content,
            )
        }
        LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    }
}

@Composable
fun KText(
    text: String,
    sizePx: Float,
    color: Color = KonatusColors.Text,
    weight: FontWeight = FontWeight.Normal,
    letterSpacingPx: Float = 0f,
    modifier: Modifier = Modifier,
    maxLines: Int = 2,
    tabular: Boolean = false,
) {
    val ds = LocalDesign.current
    BasicText(
        text = text,
        modifier = modifier,
        style = TextStyle(
            color = color,
            fontSize = ds.ts(sizePx),
            fontWeight = weight,
            letterSpacing = (letterSpacingPx * ds.screen.value / 260f).sp,
            textAlign = TextAlign.Center,
            fontFeatureSettings = if (tabular) "tnum" else null,
        ),
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
fun KIcon(icon: ImageVector, tint: Color, size: Dp, modifier: Modifier = Modifier) {
    Image(icon, contentDescription = null, modifier = modifier.size(size), colorFilter = ColorFilter.tint(tint))
}

@StringRes
fun paceLabelRes(p: Pace?): Int = when (p) {
    Pace.JOG -> R.string.pace_jog
    Pace.RUN -> R.string.pace_run
    else -> R.string.pace_walk
}

fun paceIcon(p: Pace?): ImageVector = when (p) {
    Pace.JOG -> KonatusIcons.Jog
    Pace.RUN -> KonatusIcons.Run
    else -> KonatusIcons.Walk
}

/** Pace = chevrons (1/2/3) + label + colour: never colour alone. */
@Composable
fun PaceLabel(pace: Pace?, rawPace: String?, sizePx: Float, color: Color = KonatusColors.pace(pace)) {
    val ds = LocalDesign.current
    val label = if (pace == Pace.OTHER) (rawPace ?: "").uppercase() else stringResource(paceLabelRes(pace))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        KIcon(paceIcon(pace), color, ds.d(sizePx * 1.3f))
        Spacer(Modifier.width(ds.d(6f)))
        KText(label, sizePx, color, FontWeight.ExtraBold, letterSpacingPx = sizePx * 0.077f, maxLines = 1)
    }
}

enum class PillStyle { Primary, Secondary, Quiet }

/** Pill button from the design: gradient primary, surface secondary, text-only quiet. ≥48 dp tall. */
@Composable
fun PillButton(
    text: String,
    onClick: () -> Unit,
    style: PillStyle,
    widthPx: Float,
    heightPx: Float,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    textColor: Color? = null,
    textSizePx: Float = 18f,
) {
    val ds = LocalDesign.current
    val shape = RoundedCornerShape(50)
    val bg: Modifier = when (style) {
        PillStyle.Primary -> Modifier.background(KonatusColors.Gradient, shape)
        PillStyle.Secondary -> Modifier.background(KonatusColors.Surface, shape)
        PillStyle.Quiet -> Modifier
    }
    val fg = textColor ?: when (style) {
        PillStyle.Primary -> KonatusColors.OnPrimary
        PillStyle.Secondary -> KonatusColors.Text
        PillStyle.Quiet -> KonatusColors.Muted
    }
    Box(
        modifier = modifier
            .widthIn(min = ds.d(widthPx).coerceAtLeast(96.dp))
            .heightIn(min = ds.d(heightPx).coerceAtLeast(48.dp))
            .clip(shape)
            .then(bg)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = ds.d(14f), vertical = ds.d(6f)),
        contentAlignment = Alignment.Center,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) {
                KIcon(icon, fg, ds.d(textSizePx * 1.15f))
                Spacer(Modifier.width(ds.d(8f)))
            }
            KText(
                text,
                textSizePx,
                fg,
                if (style == PillStyle.Quiet) FontWeight.SemiBold else FontWeight.Bold,
                maxLines = 1,
            )
        }
    }
}

/** Round icon control (Repeat / Pause / Skip / Done). Touch target never below 48 dp. */
@Composable
fun RoundControl(
    icon: ImageVector,
    description: String,
    onClick: () -> Unit,
    sizeDp: Dp,
    background: Brush,
    tint: Color,
    enabled: Boolean = true,
) {
    val size = sizeDp.coerceAtLeast(48.dp)
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(background, CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        KIcon(icon, tint, size * 0.44f)
    }
}

/** Current-segment progress arc around the bezel (not whole-workout progress). */
@Composable
fun ProgressArc(progress: Float?, ambient: Boolean, modifier: Modifier = Modifier) {
    val ds = LocalDesign.current
    Canvas(modifier.fillMaxSize()) {
        val stroke = ds.d(6f).toPx()
        val inset = ds.d(8f).toPx() + stroke / 2
        val topLeft = Offset(inset, inset)
        val arcSize = Size(size.width - 2 * inset, size.height - 2 * inset)
        if (!ambient) drawArc(KonatusColors.ArcTrack, 0f, 360f, false, topLeft, arcSize, style = Stroke(stroke))
        if (progress != null && progress > 0f) {
            val brush: Brush = if (ambient) Brush.linearGradient(listOf(KonatusColors.Muted, KonatusColors.Muted))
            else Brush.linearGradient(KonatusColors.GradientStops, start = Offset(size.width * 0.15f, size.height * 0.12f), end = Offset(size.width * 0.9f, size.height * 0.9f))
            drawArc(brush, -90f, 360f * progress, false, topLeft, arcSize, style = Stroke(stroke, cap = androidx.compose.ui.graphics.StrokeCap.Round))
        }
    }
}

/** Small status line: icon + text, optional second part after a separator. */
@Composable
fun StatusLine(
    icon: ImageVector,
    iconTint: Color,
    text: String,
    textColor: Color = KonatusColors.Muted,
    second: Pair<ImageVector, String>? = null,
    secondTint: Color = KonatusColors.Primary,
) {
    val ds = LocalDesign.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        KIcon(icon, iconTint, ds.d(16f))
        Spacer(Modifier.width(ds.d(5f)))
        KText(text, 13f, textColor, FontWeight.Medium, maxLines = 1)
        if (second != null) {
            Box(Modifier.padding(horizontal = ds.d(6f)).width(1.dp).heightIn(min = ds.d(13f)).background(KonatusColors.Separator))
            KIcon(second.first, secondTint, ds.d(16f))
            Spacer(Modifier.width(ds.d(5f)))
            KText(second.second, 13f, textColor, FontWeight.Medium, maxLines = 1)
        }
    }
}

@Composable
fun VSpace(px: Float) {
    Spacer(Modifier.heightIn(min = LocalDesign.current.d(px)))
}
