import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Primary call-to-action: filled with the Aurora gradient. When
/// [onPressed] is null it renders as a flat, disabled surface (optionally with
/// a lock icon) instead of a gradient, so a gradient always means "tap me".
class GradientButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool busy;

  const GradientButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = AppColors.of(context);
    final enabled = onPressed != null && !busy;
    final fg = enabled ? colors.onGradient : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Material(
        color: enabled ? null : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.button),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: enabled ? colors.linearGradient : null,
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          child: InkWell(
            onTap: enabled ? onPressed : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Center(
                child: busy
                    ? SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: colors.onGradient),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (icon != null) ...[Icon(icon, size: 20, color: fg), const SizedBox(width: 8)],
                            Flexible(
                              child: Text(
                                label,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: fg, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A card whose 1.5 px edge is the Aurora gradient — reserved for the single
/// "what moves you forward" card on a screen (Next up).
class GradientBorderCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  const GradientBorderCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = AppColors.of(context);
    const border = 1.5;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors.gradient,
          stops: AppColors.gradientStops,
        ),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      padding: const EdgeInsets.all(border),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color ?? scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(AppRadius.card - border),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Small rounded status pill (NEXT UP / UPCOMING / DONE).
class StatusPill extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final Gradient? gradient;

  const StatusPill({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    this.gradient,
  });

  /// Gradient pill for the next workout.
  factory StatusPill.next(BuildContext context) {
    final colors = AppColors.of(context);
    return StatusPill(
      label: 'NEXT UP',
      background: Colors.transparent,
      foreground: colors.onGradient,
      gradient: colors.linearGradient,
    );
  }

  factory StatusPill.upcoming(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StatusPill(label: 'UPCOMING', background: scheme.surfaceContainerHighest, foreground: scheme.onSurfaceVariant);
  }

  factory StatusPill.done(BuildContext context) {
    final colors = AppColors.of(context);
    return StatusPill(label: 'DONE', background: colors.successContainer, foreground: colors.success);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: gradient == null ? background : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(
        label,
        style: TextStyle(color: foreground, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.0),
      ),
    );
  }
}
