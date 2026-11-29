import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

/// Short DJ sound effects, synthesized once on the phone (no downloads):
/// a rising "riser" sweep and a deep "impact" for the drop.
class TransitionFx {
  TransitionFx._();
  static const _rate = 44100;
  static String? _riser;
  static String? _impact;

  static Future<String> riser() async => _riser ??= await _ensure('fx_riser_v1.wav', _makeRiser);
  static Future<String> impact() async => _impact ??= await _ensure('fx_impact_v1.wav', _makeImpact);

  static Future<String> _ensure(String name, Float64List Function() synth) async {
    final dir = await getApplicationSupportDirectory();
    final f = File('${dir.path}/$name');
    if (!f.existsSync()) await f.writeAsBytes(_wav(synth()), flush: true);
    return f.path;
  }

  /// 4.5 s: a pitch sweep plus noise that gets brighter and louder.
  static Float64List _makeRiser() {
    const seconds = 4.5;
    final n = (_rate * seconds).round();
    final out = Float64List(n);
    final rnd = Random(7);
    var phase = 0.0, prevNoise = 0.0, hp = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / n; // 0..1
      final freq = 220 + 2600 * t * t;
      phase += 2 * pi * freq / _rate;
      final noise = rnd.nextDouble() * 2 - 1;
      // One-pole high-pass: the noise gets brighter as the riser builds.
      final a = 0.55 + 0.42 * t;
      hp = a * (hp + noise - prevNoise);
      prevNoise = noise;
      final tremolo = 0.75 + 0.25 * sin(2 * pi * (2 + 14 * t * t) * i / _rate);
      final env = pow(t, 2.2).toDouble() * tremolo;
      final fadeOut = i > n - 2000 ? (n - i) / 2000 : 1.0;
      out[i] = env * fadeOut * (0.35 * sin(phase) + 0.5 * hp);
    }
    return out;
  }

  /// 0.7 s: a deep pitched-down boom with a short noisy click.
  static Float64List _makeImpact() {
    const seconds = 0.7;
    final n = (_rate * seconds).round();
    final out = Float64List(n);
    final rnd = Random(11);
    var phase = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / _rate;
      final freq = 38 + 90 * exp(-t * 18); // pitch drops fast
      phase += 2 * pi * freq / _rate;
      final body = sin(phase) * exp(-t * 5.5);
      final click = (rnd.nextDouble() * 2 - 1) * exp(-t * 60) * 0.5;
      out[i] = (body * 0.95 + click).clamp(-1.0, 1.0);
    }
    return out;
  }

  /// Mono 16-bit PCM WAV.
  static Uint8List _wav(Float64List s) {
    final data = ByteData(44 + s.length * 2);
    void str(int o, String v) {
      for (var i = 0; i < v.length; i++) {
        data.setUint8(o + i, v.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    data.setUint32(4, 36 + s.length * 2, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, _rate, Endian.little);
    data.setUint32(28, _rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, s.length * 2, Endian.little);
    for (var i = 0; i < s.length; i++) {
      data.setInt16(44 + i * 2, (s[i].clamp(-1.0, 1.0) * 32000).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }
}
