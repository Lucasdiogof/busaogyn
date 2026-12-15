import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/busao_tokens.dart';
import '../../../core/ui/busao_components.dart';

enum OnboardingArt { live, route, city }

/// Palco do onboarding: um recorte de mapa estilizado (ruas, quadras, praça)
/// com marcadores e um cartão de interface no estilo do app. Tudo desenhado
/// com os tokens do tema; os dados são ilustrativos (a legenda diz isso).
/// A animação toca uma vez e termina; com movimento reduzido já nasce pronta.
class OnboardingStage extends StatefulWidget {
  const OnboardingStage({
    required this.art,
    required this.height,
    this.planner = false,
    this.catalog = false,
    super.key,
  });

  final OnboardingArt art;
  final double height;

  /// Build com planejador: a tela da rota mostra origem e destino.
  final bool planner;

  /// Build com catálogo: a tela da rotina mostra "perto de mim".
  final bool catalog;

  @override
  State<OnboardingStage> createState() => _OnboardingStageState();
}

class _OnboardingStageState extends State<OnboardingStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ExcludeSemantics(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.panel + 4),
            border: Border.all(color: t.hairline),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.panel + 3),
            child: LayoutBuilder(
              builder: (context, box) => AnimatedBuilder(
                animation: _c,
                builder: (context, _) => _scene(context, t, box.biggest),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scene(BuildContext context, BusaoTokens t, Size s) {
    final p = _c.value;
    final art = widget.art;
    final layout = _Layout.of(art);
    Offset at(Offset f) => Offset(f.dx * s.width, f.dy * s.height);
    Widget anchored(
      Offset f,
      Widget child, {
      Alignment anchor = Alignment.center,
    }) {
      final o = at(f);
      return Positioned(
        left: o.dx,
        top: o.dy,
        child: FractionalTranslation(
          translation: Offset(-(anchor.x + 1) / 2, -(anchor.y + 1) / 2),
          child: child,
        ),
      );
    }

    final cardIn = Curves.easeOutCubic.transform(((p - 0.3) / 0.7).clamp(0, 1));
    final marks = <Widget>[];
    switch (art) {
      case OnboardingArt.live:
        final bus = Offset(
          ui.lerpDouble(0.42, 0.58, Curves.easeOutCubic.transform(p))!,
          layout.avenueY,
        );
        marks
          ..add(anchored(const Offset(0.86, 0.40), const _StopDot()))
          ..add(anchored(bus, _BusMarker(pulse: p)));
      case OnboardingArt.route:
        if (widget.planner) {
          marks
            ..add(anchored(layout.route.first, const _OriginDot()))
            ..add(
              anchored(
                layout.route.last,
                Opacity(
                  opacity: Curves.easeOut.transform(
                    ((p - 0.55) / 0.35).clamp(0, 1),
                  ),
                  child: Icon(
                    Icons.place_rounded,
                    size: 38,
                    color: t.accent,
                    shadows: const [
                      Shadow(
                        color: Color(0x55000000),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
                anchor: Alignment.bottomCenter,
              ),
            );
        } else {
          for (final f in layout.route) {
            marks.add(anchored(f, const _StopDot()));
          }
        }
      case OnboardingArt.city:
        marks
          ..add(
            anchored(const Offset(0.30, 0.30), _SavedMarker(big: true, pop: p)),
          )
          ..add(
            anchored(
              const Offset(0.72, 0.13),
              _SavedMarker(big: false, pop: p),
            ),
          );
        if (widget.catalog) {
          marks.add(anchored(const Offset(0.52, 0.48), _LocationDot(pulse: p)));
        }
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(painter: _MapPainter(art, t, p, layout)),
        ...marks,
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Opacity(
            opacity: cardIn,
            child: Transform.translate(
              offset: Offset(0, 14 * (1 - cardIn)),
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: switch (art) {
                  OnboardingArt.live => const _ArrivalCard(),
                  OnboardingArt.route => _RouteCard(planner: widget.planner),
                  OnboardingArt.city => const _SavedCard(),
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Geometria (em frações do palco) de cada composição.
class _Layout {
  const _Layout({
    required this.xs,
    required this.ys,
    this.avenue,
    this.avenueY = 0,
    this.parks = const [],
    this.route = const [],
    this.diagonal,
  });

  final List<double> xs;
  final List<double> ys;

  /// Índice, em [ys], da avenida larga.
  final int? avenue;
  final double avenueY;
  final List<Rect> parks;
  final List<Offset> route;

  /// Avenida em diagonal (frações), para quebrar a malha.
  final (Offset, Offset)? diagonal;

  static _Layout of(OnboardingArt art) => switch (art) {
    OnboardingArt.live => const _Layout(
      xs: [0.10, 0.28, 0.46, 0.66, 0.84],
      ys: [0.12, 0.40, 0.64, 0.88],
      avenue: 1,
      avenueY: 0.40,
      diagonal: (Offset(0.28, 1.0), Offset(0.84, 0.0)),
      parks: [
        Rect.fromLTWH(0.50, 0.03, 0.12, 0.06),
        Rect.fromLTWH(0.02, 0.45, 0.20, 0.15),
      ],
    ),
    OnboardingArt.route => const _Layout(
      xs: [0.15, 0.34, 0.52, 0.70, 0.88],
      ys: [0.12, 0.30, 0.48, 0.66],
      parks: [
        Rect.fromLTWH(0.74, 0.34, 0.12, 0.11),
        Rect.fromLTWH(0.18, 0.15, 0.14, 0.13),
      ],
      route: [
        Offset(0.15, 0.48),
        Offset(0.34, 0.48),
        Offset(0.34, 0.30),
        Offset(0.70, 0.30),
        Offset(0.70, 0.14),
      ],
    ),
    OnboardingArt.city => const _Layout(
      xs: [0.12, 0.30, 0.52, 0.72, 0.90],
      ys: [0.13, 0.31, 0.48, 0.66],
      avenue: 2,
      diagonal: (Offset(0.0, 0.2), Offset(0.52, 1.0)),
      parks: [
        Rect.fromLTWH(0.34, 0.34, 0.15, 0.11),
        Rect.fromLTWH(0.76, 0.34, 0.11, 0.11),
      ],
    ),
  };
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.art, this.t, this.p, this.layout);

  final OnboardingArt art;
  final BusaoTokens t;
  final double p;
  final _Layout layout;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final dark = t.background.computeLuminance() < 0.2;
    // No escuro: quadras âmbar fundo, ruas cinza-quente claras e parques
    // verdes mais vivos, para a malha não afundar no preto.
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..color = dark
            ? Color.lerp(t.background, t.accentSoft, 0.85)!
            : Color.lerp(t.background, t.accentSoft, 0.34)!,
    );
    for (final r in layout.parks) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(r.left * w, r.top * h, r.width * w, r.height * h),
          const Radius.circular(10),
        ),
        Paint()..color = t.realtimeContainer.withValues(alpha: 0.85),
      );
    }
    final streetFill = dark ? Color.lerp(t.card, t.strongText, 0.2)! : t.card;
    final casing = dark ? t.background : t.hairline;
    // Ruas: contorno primeiro, miolo depois, para os cruzamentos se fundirem.
    final street = <(Offset, Offset, double)>[
      if (layout.diagonal case final d?)
        (
          Offset(d.$1.dx * w, d.$1.dy * h),
          Offset(d.$2.dx * w, d.$2.dy * h),
          12,
        ),
      for (final x in layout.xs) (Offset(x * w, -4), Offset(x * w, h + 4), 7),
      for (var i = 0; i < layout.ys.length; i++)
        (
          Offset(-4, layout.ys[i] * h),
          Offset(w + 4, layout.ys[i] * h),
          layout.avenue == i ? 16 : 7,
        ),
    ];
    for (final (a, b, width) in street) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = casing
          ..strokeWidth = width + 2.4,
      );
    }
    for (final (a, b, width) in street) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = streetFill
          ..strokeWidth = width,
      );
    }
    switch (art) {
      case OnboardingArt.live:
        _live(canvas, s);
      case OnboardingArt.route:
        _route(canvas, s);
      case OnboardingArt.city:
        break;
    }
  }

  void _live(Canvas canvas, Size s) {
    final y = layout.avenueY * s.height;
    final busX =
        ui.lerpDouble(0.42, 0.58, Curves.easeOutCubic.transform(p))! * s.width;
    // Rastro percorrido (verde, sólido) e trecho estimado à frente (âmbar, tracejado).
    final trail = Path()
      ..moveTo(0.05 * s.width, y)
      ..lineTo(busX, y);
    canvas.drawPath(
      trail,
      Paint()
        ..color = t.card
        ..style = PaintingStyle.stroke
        ..strokeWidth = 11
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      trail,
      Paint()
        ..color = t.realtime
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round,
    );
    final ahead = Path()
      ..moveTo(busX, y)
      ..lineTo(0.95 * s.width, y);
    _dashed(
      canvas,
      ahead,
      Paint()
        ..color = t.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
  }

  void _route(Canvas canvas, Size s) {
    final pts = [
      for (final f in layout.route) Offset(f.dx * s.width, f.dy * s.height),
    ];
    const r = 14.0;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length - 1; i++) {
      final a = pts[i - 1], c = pts[i], b = pts[i + 1];
      final before = c + (a - c) / (a - c).distance * r;
      final after = c + (b - c) / (b - c).distance * r;
      path
        ..lineTo(before.dx, before.dy)
        ..quadraticBezierTo(c.dx, c.dy, after.dx, after.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    final drawn = Path();
    final k = Curves.easeInOutCubic.transform(((p - 0.05) / 0.75).clamp(0, 1));
    for (final m in path.computeMetrics()) {
      drawn.addPath(m.extractPath(0, m.length * k), Offset.zero);
    }
    canvas.drawPath(
      drawn,
      Paint()
        ..color = t.card
        ..style = PaintingStyle.stroke
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      drawn,
      Paint()
        ..color = t.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 15) {
        canvas.drawPath(m.extractPath(d, math.min(d + 8, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.p != p || old.t != t || old.art != art;
}

BoxDecoration _cardDeco(BusaoTokens t) => BoxDecoration(
  color: t.card,
  borderRadius: BorderRadius.circular(Radii.field),
  border: Border.all(color: t.hairline),
  boxShadow: const [
    BoxShadow(color: Color(0x26000000), blurRadius: 22, offset: Offset(0, 8)),
  ],
);

class _MarkerShadow {
  static const list = [
    BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 3)),
  ];
}

class _BusMarker extends StatelessWidget {
  const _BusMarker({required this.pulse});

  final double pulse;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ring = Curves.easeOut.transform(pulse);
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 44 + 40 * ring,
            height: 44 + 40 * ring,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.realtime.withValues(alpha: 0.22 * (1 - ring)),
            ),
          ),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.accent,
              border: Border.all(color: t.card, width: 3),
              boxShadow: _MarkerShadow.list,
            ),
            child: Icon(
              Icons.directions_bus_rounded,
              size: 22,
              color: t.onAccent,
            ),
          ),
        ],
      ),
    );
  }
}

class _StopDot extends StatelessWidget {
  const _StopDot();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.card,
        border: Border.all(color: t.strongText, width: 2.5),
      ),
    );
  }
}

class _OriginDot extends StatelessWidget {
  const _OriginDot();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.card,
        border: Border.all(color: t.strongText, width: 4),
        boxShadow: _MarkerShadow.list,
      ),
    );
  }
}

class _SavedMarker extends StatelessWidget {
  const _SavedMarker({required this.big, required this.pop});

  final bool big;
  final double pop;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = big ? 40.0 : 30.0;
    final k = Curves.elasticOut
        .transform((pop * 1.2).clamp(0, 1))
        .clamp(0.0, 1.2);
    return Transform.scale(
      scale: k,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: t.accent,
          border: Border.all(color: t.card, width: 3),
          boxShadow: _MarkerShadow.list,
        ),
        child: Icon(Icons.star_rounded, size: size * 0.55, color: t.onAccent),
      ),
    );
  }
}

class _LocationDot extends StatelessWidget {
  const _LocationDot({required this.pulse});

  final double pulse;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ring = Curves.easeOut.transform(pulse);
    return SizedBox(
      width: 72,
      height: 72,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 30 + 38 * ring,
            height: 30 + 38 * ring,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.strongText.withValues(alpha: 0.16 * (1 - ring) + 0.04),
            ),
          ),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.strongText,
              border: Border.all(color: t.card, width: 3),
              boxShadow: _MarkerShadow.list,
            ),
          ),
        ],
      ),
    );
  }
}

class _ArrivalCard extends StatelessWidget {
  const _ArrivalCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.all(Space.sm),
      decoration: _cardDeco(t),
      child: Row(
        children: [
          const RoutePlate('011', dense: true),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.minutesShort(3),
                  style: monoStyle(
                    TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: t.strongText,
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: t.realtime,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        l10n.trackingFollowing,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: t.softText),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: t.mutedText),
        ],
      ),
    );
  }
}

class _RouteCard extends StatelessWidget {
  const _RouteCard({required this.planner});

  final bool planner;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final small = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: t.strongText,
    );
    return Container(
      padding: const EdgeInsets.all(Space.sm),
      decoration: _cardDeco(t),
      child: planner
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.plannerBuses(1)} · ${l10n.plannerDirect}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: t.strongText,
                  ),
                ),
                const SizedBox(height: Space.xs),
                Row(
                  children: [
                    Icon(
                      Icons.trip_origin_rounded,
                      size: 18,
                      color: t.strongText,
                    ),
                    const SizedBox(width: 4),
                    Text(l10n.plannerOrigin, style: small),
                    const SizedBox(width: Space.xs),
                    Expanded(child: Container(height: 2, color: t.accent)),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: RoutePlate('011', dense: true),
                    ),
                    Expanded(child: Container(height: 2, color: t.accent)),
                    const SizedBox(width: Space.xs),
                    Text(l10n.plannerDestination, style: small),
                    const SizedBox(width: 2),
                    Icon(Icons.place_rounded, size: 20, color: t.accent),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                for (final id in const ['011', '033', '044']) ...[
                  RoutePlate(id, dense: true),
                  const SizedBox(width: Space.xs),
                ],
                const Spacer(),
                Icon(Icons.chevron_right_rounded, color: t.mutedText),
              ],
            ),
    );
  }
}

class _SavedCard extends StatelessWidget {
  const _SavedCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget row(String name, List<String> lines) => Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: t.accentSoft,
          ),
          child: Icon(Icons.star_rounded, size: 18, color: t.accentText),
        ),
        const SizedBox(width: Space.sm),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: t.strongText,
            ),
          ),
        ),
        for (final id in lines) ...[
          const SizedBox(width: 6),
          RoutePlate(id, dense: true),
        ],
      ],
    );
    return Container(
      padding: const EdgeInsets.all(Space.sm),
      decoration: _cardDeco(t),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.favoriteStopsSection,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: t.softText,
            ),
          ),
          const SizedBox(height: Space.xs),
          row(l10n.onboardingStopA, const ['011', '044']),
          const SizedBox(height: Space.xs),
          row(l10n.onboardingStopB, const ['033']),
        ],
      ),
    );
  }
}
