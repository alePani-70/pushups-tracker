package com.apanizza.pushups_tracker.wear.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import com.apanizza.pushups_tracker.wear.BuildConfig
import com.apanizza.pushups_tracker.wear.R
import com.apanizza.pushups_tracker.wear.core.model.Format
import com.apanizza.pushups_tracker.wear.core.model.WorkoutPayload
import com.apanizza.pushups_tracker.wear.core.ui.CompletionSummary
import com.apanizza.pushups_tracker.wear.core.ui.EmptyKind
import com.apanizza.pushups_tracker.wear.core.ui.SyncStatus
import com.apanizza.pushups_tracker.wear.ui.KIcon
import com.apanizza.pushups_tracker.wear.ui.KText
import com.apanizza.pushups_tracker.wear.ui.LocalDesign
import com.apanizza.pushups_tracker.wear.ui.PillButton
import com.apanizza.pushups_tracker.wear.ui.PillStyle
import com.apanizza.pushups_tracker.wear.ui.RoundScrollColumn
import com.apanizza.pushups_tracker.wear.ui.StatusLine
import com.apanizza.pushups_tracker.wear.ui.VSpace
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusColors
import com.apanizza.pushups_tracker.wear.ui.theme.KonatusIcons

/** Screen 01: the single workout sent by the phone; START is the only primary action. */
@Composable
fun ReadyScreen(workout: WorkoutPayload, voiceAvailable: Boolean, onStart: () -> Unit) {
    RoundScrollColumn {
        KText(stringResource(R.string.ready_kicker), 12f, KonatusColors.Primary, FontWeight.Bold, letterSpacingPx = 2.1f, maxLines = 1)
        VSpace(6f)
        KText(workout.title?.takeIf { it.isNotBlank() } ?: stringResource(R.string.default_title), 28f, KonatusColors.Text, FontWeight.Bold, letterSpacingPx = -1f)
        KText(Format.subtitle(workout), 19f, KonatusColors.Text, FontWeight.Medium, letterSpacingPx = -0.35f)
        KText(workout.summary?.takeIf { it.isNotBlank() } ?: Format.summary(workout), 15f, KonatusColors.Muted, FontWeight.Medium)
        VSpace(12f)
        PillButton(
            text = stringResource(R.string.start),
            onClick = onStart,
            style = PillStyle.Primary,
            widthPx = 198f,
            heightPx = 62f,
            icon = KonatusIcons.Play,
            textSizePx = 22f,
        )
        VSpace(12f)
        StatusLine(
            icon = KonatusIcons.CheckCircle,
            iconTint = KonatusColors.Walk,
            text = stringResource(R.string.status_synced),
            second = KonatusIcons.Audio to stringResource(if (voiceAvailable) R.string.status_voice_es else R.string.status_no_voice),
            secondTint = if (voiceAvailable) KonatusColors.Primary else KonatusColors.Muted,
        )
    }
}

/** Screen 07: quiet success, total time and sync state; waits for the phone's next workout. */
@Composable
fun CompleteScreen(summary: CompletionSummary, sync: SyncStatus, hasNext: Boolean, onNext: () -> Unit) {
    RoundScrollColumn {
        val ds = LocalDesign.current
        Box(Modifier.size(ds.d(49f)).background(KonatusColors.CompleteBadge, CircleShape), contentAlignment = Alignment.Center) {
            KIcon(KonatusIcons.Check, KonatusColors.Walk, ds.d(29f))
        }
        VSpace(10f)
        KText(stringResource(R.string.complete_title), 23f, KonatusColors.Text, FontWeight.Bold, letterSpacingPx = -0.8f)
        KText(stringResource(R.string.complete_intervals, summary.completedIntervals, summary.totalIntervals), 16f, KonatusColors.Muted, FontWeight.Medium)
        KText(Format.clock(summary.totalSeconds.toLong()), 49f, KonatusColors.Text, FontWeight.Bold, letterSpacingPx = -2f, maxLines = 1, tabular = true)
        KText(stringResource(R.string.total_time), 13f, KonatusColors.Muted, FontWeight.Medium)
        VSpace(10f)
        val (text, color) = when (sync) {
            SyncStatus.SYNCING -> R.string.sync_saved_syncing to KonatusColors.Primary
            SyncStatus.DELIVERED -> R.string.sync_delivered to KonatusColors.Primary
            SyncStatus.APPLIED -> R.string.sync_applied to KonatusColors.Walk
            SyncStatus.RECORDED_ONLY -> R.string.sync_recorded_only to KonatusColors.Primary
            SyncStatus.REJECTED -> R.string.sync_rejected to KonatusColors.Warning
        }
        StatusLine(KonatusIcons.Sync, color, stringResource(text), textColor = color)
        if (hasNext) {
            VSpace(10f)
            PillButton(stringResource(R.string.continue_next), onNext, PillStyle.Secondary, 160f, 44f, textSizePx = 16f)
        }
    }
}

/** Screen 08: no workout (or a gate the phone must handle); the watch only waits. */
@Composable
fun EmptyScreen(kind: EmptyKind, onDebugSample: ((String) -> Unit)?) {
    RoundScrollColumn {
        val ds = LocalDesign.current
        Box(Modifier.size(ds.d(65f)).background(KonatusColors.PhoneBadge, CircleShape), contentAlignment = Alignment.Center) {
            KIcon(KonatusIcons.Phone, KonatusColors.Primary, ds.d(34f))
        }
        VSpace(12f)
        KText(
            stringResource(if (kind == EmptyKind.GATE) R.string.gate_title else R.string.empty_title),
            25f, KonatusColors.Text, FontWeight.Bold, letterSpacingPx = -0.8f,
        )
        VSpace(4f)
        KText(
            stringResource(if (kind == EmptyKind.GATE) R.string.gate_copy else R.string.empty_copy),
            17f, KonatusColors.Muted, maxLines = 4,
        )
        VSpace(12f)
        StatusLine(KonatusIcons.Sync, KonatusColors.Primary, stringResource(R.string.waiting_for_phone), textColor = KonatusColors.Primary)
        if (BuildConfig.DEBUG && onDebugSample != null) {
            VSpace(14f)
            PillButton(stringResource(R.string.debug_load_sample), { onDebugSample("w1d1") }, PillStyle.Secondary, 180f, 40f, textSizePx = 13f)
            VSpace(6f)
            PillButton(stringResource(R.string.debug_load_quick), { onDebugSample("quick") }, PillStyle.Secondary, 180f, 40f, textSizePx = 13f)
        }
    }
}
