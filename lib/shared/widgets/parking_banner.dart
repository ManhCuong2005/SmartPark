import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'park_widgets.dart';

class ParkingBanner extends StatelessWidget {
  const ParkingBanner({
    super.key,
    required this.label,
    required this.title,
    this.tag,
    this.joined = false,
    this.icon = Icons.local_parking_rounded,
  });
  final String label, title;
  final String? tag;
  final bool joined;
  final IconData icon;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: joined ? BorderRadius.zero : BorderRadius.circular(15),
    child: Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: const Color(0xFF204BC9),
            child: Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: .62,
                heightFactor: 1,
                child: SvgPicture.asset(
                  'assets/figma/ticket_bridge.svg',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomRight,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xFF204BC9),
                  Color(0x99204BC9),
                  Color(0x00204BC9),
                ],
                stops: [.4, .67, .79],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: FractionallySizedBox(
            widthFactor: .74,
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: Colors.white, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Txt(
                        label,
                        size: 13,
                        weight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Txt(
                  title,
                  size: 21,
                  weight: FontWeight.w700,
                  color: Colors.white,
                ),
                if (tag != null) ...[
                  const SizedBox(height: 9),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Txt(
                        tag!,
                        size: 16,
                        color: ParkColors.navy,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class VehicleIcon extends StatelessWidget {
  const VehicleIcon(this.kind, {super.key});
  final String kind;

  @override
  Widget build(BuildContext context) {
    final car = kind == 'car';
    final color =
        car
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF62DBB6)
            : ParkColors.green;
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .11),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(
        car ? Icons.directions_car_rounded : Icons.two_wheeler_rounded,
        color: color,
        size: 28,
      ),
    );
  }
}
