import 'package:flutter/material.dart';
import 'package:wepree_beta_3/model/polloption.dart';
import 'package:wepree_beta_3/providers/theme_provider.dart';

class PollOptionTile extends StatelessWidget {
  final PollOption option;
  final bool isSelected;
  final bool showResults;
  final double percent;
  final VoidCallback onTap;
  final bool disabled;

  const PollOptionTile({
    super.key,
    required this.option,
    required this.isSelected,
    required this.showResults,
    required this.percent,
    required this.onTap,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const accent = ThemeProvider.peach;
    final primaryText = isDark ? Colors.white : const Color(0xFF202024);
    final secondaryText = isDark ? Colors.white70 : const Color(0xFF65656B);
    final tileColor = isSelected
        ? accent.withOpacity(isDark ? 0.17 : 0.14)
        : (isDark ? const Color(0xFF303033) : const Color(0xFFF6F6F7));
    final outlineColor = isSelected
        ? accent.withOpacity(0.9)
        : (isDark ? Colors.white24 : Colors.black12);
    final trackColor = isDark ? Colors.white12 : const Color(0xFFE0E0E3);
    final fraction = percent.clamp(0.0, 1.0).toDouble();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
        color: tileColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: disabled ? null : onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: outlineColor, width: isSelected ? 1.5 : 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected ? accent : Colors.transparent,
                        border: Border.all(
                          color: isSelected ? accent : (isDark ? Colors.white54 : Colors.black38),
                          width: 1.8,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(Icons.check_rounded, size: 15, color: Colors.black87)
                          : null,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        option.text,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.3,
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: disabled && !showResults
                              ? secondaryText
                              : primaryText,
                        ),
                      ),
                    ),
                    if (showResults) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${option.votes}',
                        style: TextStyle(
                          color: primaryText,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
                if (showResults) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return Stack(
                          children: [
                            Container(height: 7, color: trackColor),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 350),
                              curve: Curves.easeInOutCubic,
                              width: constraints.maxWidth * fraction,
                              height: 7,
                              decoration: const BoxDecoration(
                                color: accent,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '${(fraction * 100).toStringAsFixed(0)}%',
                      style: TextStyle(
                        color: secondaryText,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
