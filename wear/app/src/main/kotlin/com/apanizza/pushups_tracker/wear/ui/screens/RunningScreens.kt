package com.apanizza.pushups_tracker.wear.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.apanizza.pushups_tracker.wear.R
import com.apanizza.pushups_tracker.wear.core.model.Format
import com.apanizza.pushups_tracker.wear.core.session.SessionStatus
import com.apanizza.pushups_tracker.wear.core.session.WorkoutSession
import com.apanizza.pushups_tracker.wear.ui.KIcon
import com.apanizza.pushups_tracker.wear.ui.KText
import com.apanizza.pushups_tracker.wear.ui.LocalDesign
import com.apanizza.pushups_tracker.wear.ui.PaceLabel
import com.apanizza.pushups_tracker.wear.ui.PillButton
import com.apanizza.pushups_tracker.wear.ui.PillStyle
import com.apanizza.pushups_tracker.wear.ui.ProgressArc
import com.apanizza.pushups_tracker.wear.ui.RoundControl
import com.apanizza.pushups_tracker.wear.ui.RoundScrollColumn
import com.apanizza.pushups_tracker.wear.ui.VSpace
import com.apanizza.pushups_tracker.wear.ui.WatchCanvas
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusColors
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusIcons

class ActiveActions(
    val onRepeatPrevious: () -> Unit,
    val onPause: () -> Unit,
    val onSkip: () -> Unit,
    val onDone: () -> Unit,
    val onResume: () -> Unit,
    val onCancel: () -> Unit,
    val onStartOver: () -> Unit,
    val onNotToday: () -> Unit,
    val onKeepPaused: () -> Unit,
)

@Composable
fun ActiveScreen(session: WorkoutSession, confirmingCancel: Boolean, now: Long, ambient: Boolean, actions: ActiveActions) {
    when {
        session.status == SessionStatus.PAUSED && confirmingCancel -> CancelConfirmScreen(actions)
        session.status == SessionStatus.PAUSED -> PausedScreen(session, now, actions)
        else -> RunningScreen(session, now, ambient, actions)
    }
}

/** Screens 02/03/04: running a timed segment (countdown) or a distance segment (target + elapsed, Done). */
@Composable
fun RunningScreen(s: WorkoutSession, now: Long, ambient: Boolean, actions: ActiveActions) {
    val step = s.currentStep ?: return
    WatchCanvas {
        val ds = LocalDesign.current
        Box(Modifier.fillMaxSize()) {
            ProgressArc(progress = if (step.isTimed) s.segmentProgress(now) else null, ambient = ambient)
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = ds.screen * 0.09f)
                    .padding(top = ds.screen * 0.075f, bottom = ds.screen * 0.075f),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                IntervalIndex(s.currentIndex + 1, s.stepCount)
                PaceLabel(step.paceKind, step.pace, 22f, color = if (ambient) KonatusColors.Muted else KonatusColors.pace(step.paceKind))
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    if (step.isTimed) {
                        val remainingSec = Format.remainingSeconds(s.segmentRemainingMs(now) ?: 0)
                        val text = if (ambient) stringResource(R.string.ambient_minutes, ((remainingSec + 59) / 60).toInt())
                        else Format.clock(remainingSec)
                        BigNumber(text, 76f, stringResource(R.string.remaining_cd, Format.clock(remainingSec)))
                    } else {
                        DistanceBlock(step.distanceM ?: 0, s.segmentElapsedMs(now) / 1000, ambient)
                    }
                }
                NextLine(s)
                VSpace(6f)
                if (ambient) Spacer(Modifier.height(ds.d(64f).coerceAtLeast(56.dp)))
                else Controls(s, actions)
            }
        }
    }
}

@Composable
private fun IntervalIndex(index: Int, total: Int) {
    val cd = stringResource(R.string.interval_index_cd, index, total)
    Row(
        modifier = Modifier.semantics(mergeDescendants = true) { contentDescription = cd },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        KText("$index", 16f, KonatusColors.Text, FontWeight.SemiBold, maxLines = 1, tabular = true)
        KText(" / ", 14f, KonatusColors.Divider, maxLines = 1)
        KText("$total", 16f, KonatusColors.Muted, FontWeight.SemiBold, maxLines = 1, tabular = true)
    }
}

/** Large tabular number that shrinks to fit (keeps fontScale 1.3 from clipping). */
@Composable
private fun BigNumber(text: String, designPx: Float, description: String) {
    val ds = LocalDesign.current
    BasicText(
        text = text,
        modifier = Modifier.fillMaxWidth().semantics { contentDescription = description },
        style = TextStyle(
            color = KonatusColors.Text,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            letterSpacing = (-0.04).em,
            fontFeatureSettings = "tnum",
        ),
        maxLines = 1,
        autoSize = TextAutoSize.StepBased(minFontSize = 20.sp, maxFontSize = ds.ts(designPx), stepSize = 1.sp),
    )
}

/** No GPS (spec §3.5, D16): show the target distance and the elapsed time, never "x m of y". */
@Composable
private fun DistanceBlock(meters: Int, elapsedSec: Long, ambient: Boolean) {
    val ds = LocalDesign.current
    val (value, unit) = Format.distanceParts(meters)
    val elapsed = Format.clock(elapsedSec)
    val cd = stringResource(R.string.elapsed_cd, Format.distance(meters), elapsed)
    Column(
        modifier = Modifier.fillMaxSize().semantics(mergeDescendants = true) { contentDescription = cd },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            BasicText(
                text = buildAnnotatedString {
                    append(value)
                    withStyle(SpanStyle(fontSize = 0.4.em, fontWeight = FontWeight.SemiBold)) { append(" $unit") }
                },
                modifier = Modifier.fillMaxWidth(),
                style = TextStyle(
                    color = KonatusColors.Text,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                    letterSpacing = (-0.03).em,
                    fontFeatureSettings = "tnum",
                ),
                maxLines = 1,
                autoSize = TextAutoSize.StepBased(minFontSize = 18.sp, maxFontSize = ds.ts(63f), stepSize = 1.sp),
            )
        }
        KText(
            if (ambient) stringResource(R.string.distance_target, Format.distance(meters))
            else stringResource(R.string.distance_elapsed, elapsed),
            15f,
            KonatusColors.Muted,
            FontWeight.SemiBold,
            maxLines = 1,
            tabular = true,
        )
    }
}

@Composable
private fun NextLine(s: WorkoutSession) {
    val ds = LocalDesign.current
    val next = s.nextStep
    Row(verticalAlignment = Alignment.CenterVertically) {
        KText(stringResource(R.string.next_label), 16f, KonatusColors.Muted, FontWeight.Medium, maxLines = 1)
        Spacer(Modifier.width(ds.d(5f)))
        KText(
            if (next == null) stringResource(R.string.next_finish) else Format.stepShort(next),
            16f,
            KonatusColors.Text,
            FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/** Repeat previous (left, disabled on segment 0) · Pause (centre) · Skip or Done (right). */
@Composable
private fun Controls(s: WorkoutSession, a: ActiveActions) {
    val ds = LocalDesign.current
    val step = s.currentStep
    val canRepeat = s.canRepeatPrevious
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        RoundControl(
            icon = KonatusIcons.Previous,
            description = stringResource(if (canRepeat) R.string.repeat_previous_cd else R.string.repeat_previous_disabled_cd),
            onClick = a.onRepeatPrevious,
            sizeDp = ds.d(50f),
            background = SolidColor(if (canRepeat) KonatusColors.Surface else KonatusColors.DisabledBackground),
            tint = if (canRepeat) KonatusColors.Text else KonatusColors.DisabledContent,
            enabled = canRepeat,
        )
        RoundControl(
            icon = KonatusIcons.Pause,
            description = stringResource(R.string.pause_cd),
            onClick = a.onPause,
            sizeDp = ds.d(64f).coerceAtLeast(56.dp),
            background = SolidColor(KonatusColors.Primary),
            tint = KonatusColors.OnPrimary,
        )
        if (step?.isDistance == true) {
            RoundControl(
                icon = KonatusIcons.Check,
                description = stringResource(R.string.done_cd),
                onClick = a.onDone,
                sizeDp = ds.d(50f),
                background = KonatusColors.Gradient,
                tint = KonatusColors.OnPrimary,
            )
        } else {
            RoundControl(
                icon = KonatusIcons.Skip,
                description = stringResource(R.string.skip_cd),
                onClick = a.onSkip,
                sizeDp = ds.d(50f),
                background = SolidColor(KonatusColors.Surface),
                tint = KonatusColors.Text,
            )
        }
    }
}

/** Screen 05: frozen segment, Resume (primary) and Cancel (secondary, warning text). */
@Composable
fun PausedScreen(s: WorkoutSession, now: Long, a: ActiveActions) {
    val step = s.currentStep ?: return
    RoundScrollColumn {
        val ds = LocalDesign.current
        Row(verticalAlignment = Alignment.CenterVertically) {
            KIcon(KonatusIcons.Pause, KonatusColors.Primary, ds.d(19f))
            Spacer(Modifier.width(ds.d(7f)))
            KText(stringResource(R.string.paused), 17f, KonatusColors.Primary, FontWeight.ExtraBold, letterSpacingPx = 1.7f, maxLines = 1)
        }
        VSpace(10f)
        Row(verticalAlignment = Alignment.CenterVertically) {
            PaceLabel(step.paceKind, step.pace, 15f)
            KText("  ·  ${s.currentIndex + 1} / ${s.stepCount}", 15f, KonatusColors.Muted, FontWeight.SemiBold, maxLines = 1, tabular = true)
        }
        val frozen = if (step.isTimed) Format.clock((s.pausedRemainingSec ?: 0).toLong())
        else Format.clock(s.segmentElapsedMs(now) / 1000)
        KText(frozen, 43f, KonatusColors.Text, FontWeight.SemiBold, letterSpacingPx = -1.7f, maxLines = 1, tabular = true)
        VSpace(10f)
        PillButton(stringResource(R.string.resume), a.onResume, PillStyle.Primary, 192f, 57f, icon = KonatusIcons.Play, textSizePx = 20f)
        VSpace(10f)
        PillButton(stringResource(R.string.cancel), a.onCancel, PillStyle.Secondary, 152f, 43f, textColor = KonatusColors.Warning, textSizePx = 16f)
    }
}

/** Screen 06: Start over / Not today / Keep paused. Both destructive options drop progress. */
@Composable
fun CancelConfirmScreen(a: ActiveActions) {
    RoundScrollColumn {
        val ds = LocalDesign.current
        KIcon(KonatusIcons.Warning, KonatusColors.Warning, ds.d(29f))
        VSpace(6f)
        KText(stringResource(R.string.cancel_title), 23f, KonatusColors.Text, FontWeight.Bold, letterSpacingPx = -0.6f)
        KText(stringResource(R.string.cancel_description), 15f, KonatusColors.Muted, FontWeight.Medium)
        VSpace(10f)
        PillButton(stringResource(R.string.start_over), a.onStartOver, PillStyle.Primary, 196f, 51f, icon = KonatusIcons.Repeat)
        VSpace(8f)
        PillButton(stringResource(R.string.not_today), a.onNotToday, PillStyle.Secondary, 180f, 45f, textSizePx = 17f)
        VSpace(4f)
        PillButton(stringResource(R.string.keep_paused), a.onKeepPaused, PillStyle.Quiet, 148f, 38f, textSizePx = 15f)
    }
}
