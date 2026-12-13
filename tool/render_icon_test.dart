// One-off: renders the LocalWave icon (same shapes as the Android vector
// drawables) into PNG files. Run: flutter test tool/render_icon_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void _background(Canvas c, double s) {
  final k = s / 108;
  final rect = Rect.fromLTWH(0, 0, s, s);
  c.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(Offset(18 * k, 12 * k), Offset(92 * k, 100 * k),
          const [Color(0xFF2AF08A), Color(0xFF12A867), Color(0xFF07403F)], const [0, 0.5, 1]),
  );
  c.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.radial(
          Offset(34 * k, 28 * k), 46 * k, const [Color(0x40FFFFFF), Color(0x00FFFFFF)]),
  );
}

void _foreground(Canvas c, double s, {bool mono = false}) {
  final k = s / 108;
  c.save();
  c.scale(k);
  c.translate(54, 54);
  c.scale(0.96);
  c.translate(-54 - 1.4, -54);
  final tri = Path()
    ..moveTo(33, 40)
    ..lineTo(33, 68)
    ..lineTo(54, 54)
    ..close();
  void arc(double r, Color color) {
    const a = 42 * pi / 180;
    c.drawArc(Rect.fromCircle(center: const Offset(54, 54), radius: r), -a, 2 * a, false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.5
          ..strokeCap = StrokeCap.round);
  }

  void shape(Color tc, List<Color> arcs) {
    c.drawPath(tri, Paint()..color = tc);
    c.drawPath(
        tri,
        Paint()
          ..color = tc
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeJoin = StrokeJoin.round);
    arc(10, arcs[0]);
    arc(17, arcs[1]);
    arc(24, arcs[2]);
  }

  if (!mono) {
    c.save();
    c.translate(0, 1.6);
    shape(const Color(0x38000000), const [Color(0x2E000000), Color(0x2E000000), Color(0x2E000000)]);
    c.restore();
  }
  shape(const Color(0xFFFFFFFF),
      mono ? const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF)] : const [Color(0xFFFFFFFF), Color(0xD9FFFFFF), Color(0xA6FFFFFF)]);
  c.restore();
}

Future<void> _save(String path, int size, void Function(Canvas c, double s) paint) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  paint(c, size.toDouble());
  final img = await rec.endRecording().toImage(size, size);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  test('render icon', () async {
    // Full square icon (iOS / store / README) and the adaptive foreground layer.
    await _save('assets/icon/app_icon.png', 1024, (c, s) {
      _background(c, s);
      // The square icon shows the whole canvas: enlarge the 66dp safe zone a bit.
      c.save();
      c.translate(-s * 0.09, -s * 0.09);
      c.scale(1.18);
      _foreground(c, s);
      c.restore();
    });
    await _save('assets/icon/app_icon_foreground.png', 1024, (c, s) => _foreground(c, s));

    // Legacy launcher PNGs (rounded square), and a preview of the adaptive icon as a circle.
    const sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
    for (final e in sizes.entries) {
      await _save('android/app/src/main/res/mipmap-${e.key}/ic_launcher.png', e.value, (c, s) {
        c.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(s * 0.22)));
        c.save();
        c.translate(-s * 0.09, -s * 0.09);
        c.scale(1.18);
        _background(c, s);
        _foreground(c, s);
        c.restore();
      });
    }
    final preview = Platform.environment['ICON_PREVIEW'];
    if (preview != null) {
      await _save(preview, 512, (c, s) {
        c.drawRect(Rect.fromLTWH(0, 0, s, s), Paint()..color = const Color(0xFF202124));
        c.clipPath(Path()..addOval(Rect.fromLTWH(s * 0.05, s * 0.05, s * 0.9, s * 0.9)));
        // A launcher shows the middle 72dp of the 108dp canvas.
        c.translate(-s * 0.25 + s * 0.05, -s * 0.25 + s * 0.05);
        c.scale(1.5 * 0.9);
        _background(c, s);
        _foreground(c, s);
      });
    }
  });
}
