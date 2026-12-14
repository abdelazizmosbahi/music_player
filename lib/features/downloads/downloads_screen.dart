import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';

/// Downloads (opened from the icon next to Settings on Home).
/// Placeholder for now: its content is coming in a later update.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Downloads'), centerTitle: true),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.download_rounded, size: 48, color: AppColors.accent),
              ),
              const SizedBox(height: 20),
              Text('Downloads', style: AppTextStyles.headingMedium),
              const SizedBox(height: 8),
              Text('Coming soon', style: AppTextStyles.bodyMediumSecondary, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
