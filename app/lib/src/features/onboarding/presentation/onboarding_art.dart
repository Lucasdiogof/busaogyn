import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/busao_tokens.dart';

enum OnboardingArt { live, route, city }

/// Ilustrações do onboarding, desenhadas com as cores do tema (âmbar da marca,
/// verde de tempo real). Sem imagens: acompanham tema claro e escuro.
class OnboardingArtPainter extends CustomPainter {
  OnboardingArtPainter(this.art, this.t);

  final OnboardingArt art;
  final BusaoTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final line = Paint()
      ..color = t.hairline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final fill = Paint();
    // Disco de fundo.
    canvas.drawCircle(
      Offset(w / 2, h / 2),
      h * 0.46,
      fill..color = t.accentSoft,
    );
    switch (art) {
      case OnboardingArt.live:
        _road(canvas, w, h, line);
        _bus(canvas, Offset(w / 2, h * 0.52), fill);
        // Ondas de sinal em tempo real.
        final wave = Paint()
          ..color = t.realtime
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round;
        for (var i = 1; i <= 2; i++) {
          canvas.drawArc(
            Rect.fromCircle(center: Offset(w / 2, h * 0.22), radius: 14.0 * i),
            3.6,
            2.0,
            false,
            wave,
          );
        }
        canvas.drawCircle(Offset(w / 2, h * 0.22), 5, fill..color = t.realtime);
      case OnboardingArt.route:
        final path = Path()
          ..moveTo(w * 0.24, h * 0.72)
          ..cubicTo(w * 0.24, h * 0.35, w * 0.5, h * 0.8, w * 0.62, h * 0.45)
          ..lineTo(w * 0.76, h * 0.3);
        canvas.drawPath(
          path,
          Paint()
            ..color = t.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(Offset(w * 0.24, h * 0.72), 11, fill..color = t.card);
        canvas.drawCircle(
          Offset(w * 0.24, h * 0.72),
          11,
          Paint()
            ..color = t.strongText
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4,
        );
        _pin(canvas, Offset(w * 0.76, h * 0.3), fill);
        _bus(canvas, Offset(w * 0.5, h * 0.62), fill, scale: 0.5);
      case OnboardingArt.city:
        final block = Paint()..color = t.card;
        for (final r in [
          Rect.fromLTWH(w * 0.28, h * 0.22, w * 0.18, h * 0.22),
          Rect.fromLTWH(w * 0.52, h * 0.22, w * 0.2, h * 0.3),
          Rect.fromLTWH(w * 0.28, h * 0.5, w * 0.18, h * 0.26),
          Rect.fromLTWH(w * 0.52, h * 0.58, w * 0.2, h * 0.18),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(r, const Radius.circular(8)),
            block,
          );
        }
        _pin(canvas, Offset(w * 0.49, h * 0.46), fill);
        _star(canvas, Offset(w * 0.72, h * 0.2), 15, fill..color = t.accent);
    }
  }

  void _road(Canvas c, double w, double h, Paint line) {
    c.drawLine(
      Offset(w * 0.2, h * 0.52 + 39),
      Offset(w * 0.8, h * 0.52 + 39),
      line,
    );
  }

  void _bus(Canvas c, Offset o, Paint p, {double scale = 1}) {
    c.save();
    c.translate(o.dx, o.dy);
    c.scale(scale);
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-56, -30, 112, 58),
      const Radius.circular(14),
    );
    c.drawRRect(body, p..color = t.accent);
    for (var i = 0; i < 3; i++) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(-46 + i * 32.0, -20, 26, 20),
          const Radius.circular(5),
        ),
        p..color = t.card,
      );
    }
    for (final x in [-30.0, 30.0]) {
      c.drawCircle(Offset(x, 30), 9, p..color = t.strongText);
      c.drawCircle(Offset(x, 30), 3.5, p..color = t.card);
    }
    c.restore();
  }

  void _pin(Canvas c, Offset o, Paint p) {
    final path = Path()
      ..moveTo(o.dx, o.dy + 4)
      ..cubicTo(o.dx - 30, o.dy - 24, o.dx - 22, o.dy - 46, o.dx, o.dy - 46)
      ..cubicTo(o.dx + 22, o.dy - 46, o.dx + 30, o.dy - 24, o.dx, o.dy + 4);
    c.drawPath(path, p..color = t.strongText);
    c.drawCircle(Offset(o.dx, o.dy - 26), 8, p..color = t.accent);
  }

  void _star(Canvas c, Offset o, double r, Paint p) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final rad = i.isEven ? r : r * 0.45;
      final a = -1.5708 + i * 0.62832;
      final pt = Offset(o.dx + rad * math.cos(a), o.dy + rad * math.sin(a));
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    c.drawPath(path..close(), p);
  }

  @override
  bool shouldRepaint(OnboardingArtPainter old) => old.art != art || old.t != t;
}
