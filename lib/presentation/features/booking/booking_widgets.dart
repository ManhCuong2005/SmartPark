import 'package:flutter/material.dart';
import '../../../shared/widgets/park_widgets.dart';

class BookingOption extends StatelessWidget {
  const BookingOption({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.rate,
  });
  final Widget leading;
  final String title, subtitle;
  final String? rate;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: ParkCard(
        color:
            selected
                ? Color.alphaBlend(
                  colors.primary.withValues(alpha: .07),
                  colors.surface,
                )
                : colors.surface,
        borderColor: selected ? colors.primary : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        onTap: onTap,
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Txt(title, size: 17, weight: FontWeight.w700),
                  const SizedBox(height: 4),
                  Txt(subtitle, size: 13, color: ParkColors.muted),
                  if (rate != null) ...[
                    const SizedBox(height: 7),
                    Txt(rate!, weight: FontWeight.w700, color: ParkColors.blue),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? colors.primary : colors.outline,
            ),
          ],
        ),
      ),
    );
  }
}

class HourChoices extends StatelessWidget {
  const HourChoices({
    super.key,
    required this.minutes,
    required this.onSelect,
    this.options = const [1, 2, 4, 8],
  });
  final int minutes;
  final ValueChanged<int>? onSelect;
  final List<int> options;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns =
          constraints.maxWidth / options.length <
                  MediaQuery.textScalerOf(context).scale(62)
              ? 2
              : options.length;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final h in options)
            SizedBox(
              width: (constraints.maxWidth - 8 * (columns - 1)) / columns,
              child: Semantics(
                selected: minutes == h * 60,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 2,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    side:
                        minutes == h * 60
                            ? null
                            : BorderSide(color: Theme.of(context).dividerColor),
                    backgroundColor:
                        minutes == h * 60
                            ? ParkColors.blue
                            : Theme.of(context).colorScheme.surface,
                    foregroundColor:
                        minutes == h * 60
                            ? Colors.white
                            : Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: onSelect == null ? null : () => onSelect!(h),
                  child: Text(
                    '+$h giờ',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class BookingNote extends StatelessWidget {
  const BookingNote(
    this.message, {
    super.key,
    this.warning = false,
    this.title,
    this.action,
  });
  final String message;
  final bool warning;
  final String? title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent =
        !warning
            ? colors.primary
            : Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFFFFC878)
            : const Color(0xFF994600);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              warning ? Icons.event_busy_rounded : Icons.info_outline_rounded,
              color: accent,
              size: 20,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null) ...[
                    Txt(title!, weight: FontWeight.w700, color: accent),
                    const SizedBox(height: 5),
                  ],
                  Txt(
                    message,
                    size: 13,
                    height: 1.45,
                    color: warning ? ParkColors.ink : ParkColors.muted,
                  ),
                  if (action != null) action!,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
