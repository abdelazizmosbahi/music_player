import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'premium.dart';

/// Google Play Billing for Premium: one product, bought once, kept forever.
/// The product id must match the one made in Play Console (Monetize >
/// In-app products).
class PremiumStore {
  PremiumStore._();
  static const productId = 'premium_lifetime';

  static final price = ValueNotifier<String?>(null);
  static ProductDetails? _product;
  static StreamSubscription<List<PurchaseDetails>>? _sub;
  static final _iap = InAppPurchase.instance;

  /// At start: listen for purchases, get the price, and ask Play what this
  /// account owns (Premium comes back on a new phone; a refund takes it away).
  static Future<void> init() async {
    try {
      if (!await _iap.isAvailable()) return; // no Play Store (or offline): keep what we knew
      _sub ??= _iap.purchaseStream.listen(_onPurchases, onError: (Object _) {});
      final r = await _iap.queryProductDetails({productId});
      if (r.productDetails.isNotEmpty) {
        _product = r.productDetails.first;
        price.value = _product!.price;
      }
      final past = await _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>().queryPastPurchases();
      if (past.error == null) {
        final owns = past.pastPurchases.any((p) => p.productID == productId && p.status == PurchaseStatus.purchased);
        await Premium.set(owns);
        for (final p in past.pastPurchases) {
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
        }
      }
    } catch (e) {
      debugPrint('[Premium] $e');
    }
  }

  static Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.productID != productId) continue;
      if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
        await Premium.set(true);
      }
      if (p.pendingCompletePurchase) await _iap.completePurchase(p);
    }
  }

  static Future<void> buy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (_product == null) await init();
    final product = _product;
    if (product == null) {
      messenger.showSnackBar(const SnackBar(content: Text("Google Play isn't reachable right now. Try again in a moment.")));
      return;
    }
    await _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: product));
  }

  static Future<void> restore(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await init();
    messenger.showSnackBar(SnackBar(
        content: Text(Premium.active.value ? 'Premium restored' : 'No Premium purchase on this Google account')));
  }
}
