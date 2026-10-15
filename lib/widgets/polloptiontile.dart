import 'package:flutter/material.dart';
import 'package:wepree_beta_3/model/polloption.dart';



class PollOptionTile extends StatelessWidget {
  final PollOption option;
  final bool isSelected;
  final bool showResults;
  final double percent;
  final VoidCallback onTap;
  final bool disabled;

  const PollOptionTile({
    Key? key,
    required this.option,
    required this.isSelected,
    required this.showResults,
    required this.percent,
    required this.onTap,
    this.disabled = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: isSelected ? theme.primaryColor : Colors.grey.shade400,
                      width: 2,
                    ),
                    shape: BoxShape.circle,
                    color: isSelected ? theme.primaryColor : Colors.transparent,
                  ),
                  child: isSelected
                      ? Icon(Icons.check, size: 16, color: Colors.white)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    option.text,
                    style: TextStyle(
                      fontSize: 16,
                      color: disabled ? Colors.grey.shade600 : Colors.black87,
                    ),
                  ),
                ),
                if (showResults)
                  Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: Text('${option.votes}', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            if (showResults) ...[
              const SizedBox(height: 8),
              Stack(
                children: [
                  Container(
                    height: 8,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth * (percent.clamp(0.0, 1.0));
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeInOut,
                        width: width,
                        height: 8,
                        decoration: BoxDecoration(
                          color: theme.primaryColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text('${(percent * 100).toStringAsFixed(0)}%'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
