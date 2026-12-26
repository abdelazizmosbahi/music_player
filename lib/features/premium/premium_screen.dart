import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../services/app_features.dart';
import '../../services/premium.dart';

/// The crown on a locked feature.
const premiumCrown = Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFC94D), size: 20);

Future<void> openPremium(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PremiumScreen()));

/// What Premium gives, and Buy / Restore.
class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Premium'), centerTitle: true),
      body: ValueListenableBuilder<bool>(
        valueListenable: Premium.active,
        builder: (context, has, _) => ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
          const Center(child: Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFC94D), size: 72)),
          const SizedBox(height: 8),
          Text(has ? 'You have Premium. Thank you!' : 'LocalWave Player Premium',
              textAlign: TextAlign.center, style: AppTextStyles.headingMedium),
          const SizedBox(height: 6),
          Text(has ? 'Every feature is unlocked and there are no ads.' : 'Pay once, keep it forever: every feature below, and no ads.',
              textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
          const SizedBox(height: 20),
          for (final f in premiumFeatures)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(f.icon, color: AppColors.accent),
              title: Text(f.title, style: AppTextStyles.bodyLarge),
              subtitle: f.subtitle == null ? null : Text(f.subtitle!, style: AppTextStyles.bodySmallSecondary),
            ),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.block_rounded, color: AppColors.accent),
            title: Text('No ads'),
          ),
          const SizedBox(height: 20),
          if (!has) ...[
            FilledButton.icon(
              onPressed: () => PremiumStore.buy(context),
              icon: const Icon(Icons.lock_open_rounded),
              label: ValueListenableBuilder<String?>(
                valueListenable: PremiumStore.price,
                builder: (_, p, __) => Text(p == null ? 'Get Premium' : 'Get Premium · $p'),
              ),
            ),
            TextButton(onPressed: () => PremiumStore.restore(context), child: const Text('Restore purchase')),
          ],
        ]),
      ),
    );
  }
}

/// Google Play Billing (wired in the next step).
class PremiumStore {
  static final price = ValueNotifier<String?>(null);
  static Future<void> buy(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Buying opens Google Play (coming soon)')));
  }

  static Future<void> restore(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Restoring asks Google Play (coming soon)')));
  }
}
