import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../providers/media_provider.dart';

const _native = MethodChannel('localwave/native');

/// Presets as a curve over frequency, so they fit any number of bands.
final Map<String, double Function(double hz)> eqPresets = {
  'Flat': (_) => 0,
  'Bass boost': (hz) => hz < 150 ? 6 : (hz < 500 ? 3 : 0),
  'Bass reducer': (hz) => hz < 150 ? -6 : (hz < 500 ? -3 : 0),
  'Treble boost': (hz) => hz > 5000 ? 6 : (hz > 2000 ? 3 : 0),
  'Vocal': (hz) => hz < 200 ? -2 : (hz < 4500 ? 4 : 1),
  'Rock': (hz) => hz < 250 ? 5 : (hz < 2000 ? -1 : 4),
  'Pop': (hz) => hz < 150 ? -1 : (hz < 4000 ? 3 : 1),
  'Hip-hop': (hz) => hz < 150 ? 6 : (hz < 1000 ? 2 : (hz < 5000 ? 0 : 3)),
  'Dance': (hz) => hz < 150 ? 6 : (hz < 2000 ? 0 : 4),
  'Jazz': (hz) => hz < 250 ? 3 : (hz < 2000 ? -1 : 3),
  'Classical': (hz) => hz < 250 ? 4 : (hz < 4000 ? 0 : 3),
  'Loudness': (hz) => hz < 250 ? 5 : (hz < 4000 ? 0 : 4),
};

Future<void> showEqualizerSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => const _EqualizerSheet(),
    );

class _EqualizerSheet extends ConsumerStatefulWidget {
  const _EqualizerSheet();

  @override
  ConsumerState<_EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends ConsumerState<_EqualizerSheet> {
  AndroidEqualizerParameters? _params;
  bool _loading = true;
  bool _on = false;
  List<double> _gains = [];
  String _preset = 'Custom';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final h = ref.read(audioServiceProvider).handler;
    final params = await h.equalizerParameters();
    if (!mounted) return;
    final n = params?.bands.length ?? 0;
    final saved = h.equalizerGains;
    setState(() {
      _params = params;
      _on = h.equalizerEnabled;
      _gains = List.generate(n, (i) => i < saved.length ? saved[i] : 0.0);
      _preset = h.eqPreset;
      _loading = false;
    });
  }

  Future<void> _apply({bool save = true}) =>
      ref.read(audioServiceProvider).handler.setEqualizer(enabled: _on, gains: _gains, preset: _preset);

  void _usePreset(String name) {
    final p = _params;
    if (p == null) return;
    final curve = eqPresets[name]!;
    setState(() {
      _preset = name;
      _on = true;
      _gains = [for (final b in p.bands) curve(b.centerFrequency).clamp(p.minDecibels, p.maxDecibels).toDouble()];
    });
    _apply();
  }

  static String _hz(double f) => f >= 1000 ? '${(f / 1000).toStringAsFixed(f >= 10000 ? 0 : 1)} kHz' : '${f.round()} Hz';

  Future<void> _openPhoneEffects() async {
    final session = ref.read(audioServiceProvider).handler.player.androidAudioSessionId;
    final res = await _native
        .invokeMethod<String>('openAudioEffects', {'session': session ?? 0})
        .catchError((_) => 'none');
    if (!mounted) return;
    if (res == 'none') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No sound-effects app found. Look in Settings → Sound for Dolby Atmos / DTS.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _params;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text('Equalizer', style: AppTextStyles.headingMedium),
                const Spacer(),
                Switch(
                  value: _on,
                  activeThumbColor: AppColors.accent,
                  onChanged: p == null
                      ? null
                      : (v) {
                          setState(() => _on = v);
                          _apply();
                        },
                ),
              ],
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(color: AppColors.accent),
              )
            else if (p == null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  Platform.isAndroid
                      ? 'Play a song first, then open the equalizer again.'
                      : 'The equalizer is only available on Android.',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.bodyMediumSecondary,
                ),
              )
            else ...[
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final name in eqPresets.keys)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(name),
                          selected: _on && _preset == name,
                          showCheckmark: false,
                          selectedColor: AppColors.accent,
                          labelStyle: TextStyle(
                            color: _on && _preset == name ? Colors.black : AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) => _usePreset(name),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: _on ? 1 : 0.45,
                child: Column(
                  children: [
                    for (var i = 0; i < p.bands.length; i++)
                      Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text(_hz(p.bands[i].centerFrequency), style: AppTextStyles.bodySmallSecondary),
                          ),
                          Expanded(
                            child: Slider(
                              value: _gains[i].clamp(p.minDecibels, p.maxDecibels),
                              min: p.minDecibels,
                              max: p.maxDecibels,
                              activeColor: AppColors.accent,
                              onChanged: (v) {
                                setState(() {
                                  _gains[i] = v;
                                  _on = true;
                                  _preset = 'Custom';
                                });
                                ref.read(audioServiceProvider).handler.setEqualizer(
                                      enabled: true,
                                      gains: _gains,
                                      preset: 'Custom',
                                    );
                              },
                            ),
                          ),
                          SizedBox(
                            width: 52,
                            child: Text(
                              '${_gains[i] > 0 ? '+' : ''}${_gains[i].toStringAsFixed(1)} dB',
                              textAlign: TextAlign.right,
                              style: AppTextStyles.bodySmallSecondary,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.surround_sound_rounded, color: AppColors.accent),
              title: const Text('Phone sound effects'),
              subtitle: const Text('Dolby Atmos, DTS or your phone\'s own effects, if it has them'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: _openPhoneEffects,
            ),
          ],
        ),
      ),
    );
  }
}
