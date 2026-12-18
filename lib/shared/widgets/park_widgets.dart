import 'package:flutter/material.dart';
import '../../core/auth_error_handler.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../core/theme/park_theme.dart';
export '../../core/theme/park_theme.dart';

class FigmaAsset extends StatelessWidget {
  const FigmaAsset(
    this.screen,
    this.name, {
    super.key,
    this.size = 22,
    this.width,
    this.height,
  });
  final String screen, name;
  final double size;
  final double? width, height;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width ?? size,
    height: height ?? size,
    child: SvgPicture.asset(
      'assets/figma/${screen.replaceAll(':', '_')}_img$name.svg',
      fit: BoxFit.contain,
    ),
  );
}

class Txt extends StatelessWidget {
  const Txt(
    this.text, {
    super.key,
    this.size = 14,
    this.color = ParkColors.ink,
    this.weight = FontWeight.w400,
    this.height = 1.3,
    this.align,
  });
  final String text;
  final double size, height;
  final Color color;
  final FontWeight weight;
  final TextAlign? align;
  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: align,
    style: TextStyle(
      fontSize: size,
      color:
          Theme.of(context).brightness == Brightness.dark
              ? switch (color) {
                ParkColors.ink => Theme.of(context).colorScheme.onSurface,
                ParkColors.navy => Theme.of(context).colorScheme.onSurface,
                ParkColors.muted => const Color(0xFFB0C0D4),
                ParkColors.blue => const Color(0xFF91B9FF),
                ParkColors.green => const Color(0xFF62DBB6),
                _ => color,
              }
              : color,
      fontWeight: weight,
      height: height,
    ),
  );
}

class ParkButton extends StatelessWidget {
  const ParkButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.secondary = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool secondary;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        backgroundColor:
            secondary
                ? Theme.of(context).colorScheme.surface
                : Theme.of(context).colorScheme.primary,
        foregroundColor:
            secondary
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side:
              secondary
                  ? BorderSide(color: Theme.of(context).dividerColor)
                  : BorderSide.none,
        ),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

class ParkCard extends StatelessWidget {
  const ParkCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color = Colors.white,
    this.borderColor,
    this.onTap,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final Color? borderColor;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color:
        Theme.of(context).brightness == Brightness.dark && color == Colors.white
            ? Theme.of(context).colorScheme.surface
            : color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: borderColor ?? Theme.of(context).dividerColor),
    ),
    clipBehavior: Clip.hardEdge,
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class ParkPage extends StatelessWidget {
  const ParkPage({
    super.key,
    required this.child,
    this.bottom,
    this.floatingActionButton,
    this.itemBuilder,
    this.itemCount = 0,
    this.color = ParkColors.light,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final Widget? bottom;
  final Widget? floatingActionButton;
  final IndexedWidgetBuilder? itemBuilder;
  final int itemCount;
  final Color color;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Material(
          color:
              Theme.of(context).brightness == Brightness.dark &&
                      (color == ParkColors.light || color == Colors.white)
                  ? Theme.of(context).scaffoldBackgroundColor
                  : color,
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.passthrough,
                    children: [
                      if (itemBuilder == null)
                        SingleChildScrollView(padding: padding, child: child)
                      else
                        CustomScrollView(
                          slivers: [
                            SliverToBoxAdapter(child: child),
                            SliverPadding(
                              padding: padding,
                              sliver: SliverList.builder(
                                itemCount: itemCount,
                                itemBuilder: itemBuilder!,
                              ),
                            ),
                          ],
                        ),
                      if (floatingActionButton != null)
                        PositionedDirectional(
                          end: 16,
                          bottom: 18,
                          child: floatingActionButton!,
                        ),
                    ],
                  ),
                ),
                if (bottom != null) bottom!,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.trailing,
    this.back = true,
    this.screen = '16:73',
  });
  final String title, screen;
  final String? subtitle;
  final Widget? trailing;
  final bool back;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (back) ...[
              IconButton.filledTonal(
                style: IconButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                  backgroundColor: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .1),
                ),
                tooltip: 'Quay lại',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: Txt(title, size: 20, weight: FontWeight.w700),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 14),
          Txt(subtitle!, size: 13, color: ParkColors.muted),
        ],
      ],
    ),
  );
}

class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value, {super.key, this.last = false});
  final String label, value;
  final bool last;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Txt(label, size: 13, color: ParkColors.muted),
            ),
            Expanded(
              flex: 6,
              child: Txt(value, size: 13, weight: FontWeight.w600),
            ),
          ],
        ),
      ),
      if (!last) Divider(height: 1, color: Theme.of(context).dividerColor),
    ],
  );
}

class Pill extends StatelessWidget {
  const Pill(
    this.label, {
    super.key,
    this.selected = false,
    this.onTap,
    this.color,
    this.icon,
  });
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? color;
  final Widget? icon;
  @override
  Widget build(BuildContext context) => Material(
    color:
        color ??
        (selected
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.surface),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color:
            selected
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).dividerColor,
      ),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 7)],
              Txt(
                label,
                size: 12,
                color: selected ? Colors.white : ParkColors.ink,
                weight: FontWeight.w600,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ParkBottomNav extends StatelessWidget {
  const ParkBottomNav({super.key, required this.active, this.staff = false});
  final int active;
  final bool staff;
  @override
  Widget build(BuildContext context) {
    final labels =
        staff
            ? ['Trang chủ', 'Biển số', 'Sức chứa', 'Tài khoản']
            : ['Trang chủ', 'Tìm bãi', 'Vé xe', 'Cá nhân'];
    final icons =
        staff
            ? [
              Icons.home_outlined,
              Icons.document_scanner_outlined,
              Icons.grid_view_rounded,
              Icons.person_outline_rounded,
            ]
            : [
              Icons.home_outlined,
              Icons.map_outlined,
              Icons.confirmation_number_outlined,
              Icons.person_outline_rounded,
            ];
    final routes =
        staff
            ? [
              '/staff/home',
              '/staff/scan',
              '/staff/capacity',
              '/staff/account',
            ]
            : ['/home', '/parking/map', '/tickets', '/profile'];
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: 72,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Row(
        children: List.generate(
          4,
          (i) => Expanded(
            child: InkWell(
              onTap:
                  () => Navigator.pushNamedAndRemoveUntil(
                    context,
                    routes[i],
                    (r) => false,
                  ),
              child: Semantics(
                selected: active == i,
                button: true,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icons[i],
                      size: 25,
                      color:
                          active == i
                              ? colors.primary
                              : colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Txt(
                          labels[i],
                          size: 12,
                          weight:
                              active == i ? FontWeight.w700 : FontWeight.w500,
                          color:
                              active == i
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BottomAction extends StatelessWidget {
  const BottomAction({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      child: child,
    ),
  );
}

void showMessage(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));

Future<bool> confirmAction(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder:
          (c) => AlertDialog(
            title: const Text('Xác nhận SmartPark'),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Xác nhận'),
              ),
            ],
          ),
    ) ??
    false;

Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
  String Function()? successMessage,
}) async {
  try {
    await action();
    final message = successMessage?.call() ?? success;
    if (context.mounted && message != null) showMessage(context, message);
    return true;
  } catch (e) {
    if (context.mounted) {
      showMessage(context, AuthErrorHandler.message(e));
    }
    return false;
  }
}

class AsyncParkButton extends StatefulWidget {
  const AsyncParkButton(
    this.label, {
    super.key,
    required this.action,
    this.onSuccess,
    this.enabled = true,
    this.secondary = false,
  });
  final String label;
  final Future<void> Function() action;
  final VoidCallback? onSuccess;
  final bool enabled;
  final bool secondary;
  @override
  State<AsyncParkButton> createState() => _AsyncParkButtonState();
}

class _AsyncParkButtonState extends State<AsyncParkButton> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => ParkButton(
    busy ? 'Đang xử lý…' : widget.label,
    secondary: widget.secondary,
    onPressed:
        busy || !widget.enabled
            ? null
            : () async {
              setState(() => busy = true);
              final success = await runAction(context, widget.action);
              if (!mounted) return;
              setState(() => busy = false);
              if (success) widget.onSuccess?.call();
            },
  );
}
