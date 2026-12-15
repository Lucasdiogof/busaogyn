import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/busao_tokens.dart';
import '../../../core/ui/busao_components.dart';
import '../../catalog/presentation/catalog_access.dart';
import 'onboarding_art.dart';

/// Onboarding de três telas. O texto só cita o que esta build oferece:
/// "perto de mim" exige catálogo; [planner] fica desligado até o planejador
/// de viagens existir (e o catálogo, liberado).
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    required this.onFinish,
    this.planner = false,
    super.key,
  });

  final VoidCallback onFinish;
  final bool planner;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  static const _count = 3;
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToPage(page);
    } else {
      _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final last = _index == _count - 1;
    // O planejador só existe onde há catálogo.
    final planner = widget.planner || context.catalog != null;
    final titles = [
      l10n.onboardingTitle1,
      l10n.onboardingTitle2,
      l10n.onboardingTitle3,
    ];
    final bodies = [
      l10n.onboardingBody1,
      planner ? l10n.onboardingBody2Planner : l10n.onboardingBody2,
      context.catalog != null
          ? l10n.onboardingBody3Catalog
          : l10n.onboardingBody3,
    ];
    return Scaffold(
      key: const ValueKey('onboarding'),
      backgroundColor: tokens.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.md,
                    Space.xs,
                    Space.xs,
                    0,
                  ),
                  child: Row(
                    children: [
                      const Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: BrandMark(),
                        ),
                      ),
                      const Spacer(),
                      // Mantém a altura da linha na última tela.
                      Visibility(
                        visible: !last,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: TextButton(
                          key: const ValueKey('onboarding-skip'),
                          onPressed: widget.onFinish,
                          child: _Label(l10n.onboardingSkip),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _count,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (context, i) => _Slide(
                      art: OnboardingArt.values[i],
                      planner: planner,
                      catalog: context.catalog != null,
                      title: titles[i],
                      body: bodies[i],
                    ),
                  ),
                ),
                Semantics(
                  label: l10n.onboardingPageOf(_index + 1, _count),
                  excludeSemantics: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _count; i++)
                        AnimatedContainer(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _index ? 22 : 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: i == _index
                                ? tokens.accent
                                : tokens.hairline,
                            borderRadius: BorderRadius.circular(Radii.pill),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(Space.md),
                  child: Row(
                    children: [
                      Visibility(
                        visible: _index > 0,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: TextButton(
                          key: const ValueKey('onboarding-back'),
                          onPressed: () => _go(_index - 1),
                          child: _Label(l10n.onboardingBack),
                        ),
                      ),
                      const Spacer(),
                      Flexible(
                        child: FilledButton(
                          key: const ValueKey('onboarding-next'),
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.accent,
                            foregroundColor: tokens.onAccent,
                            minimumSize: const Size(0, 52),
                          ),
                          onPressed: last
                              ? widget.onFinish
                              : () => _go(_index + 1),
                          child: _Label(
                            last ? l10n.onboardingStart : l10n.onboardingNext,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rótulo numa linha só que reduz com fonte grande, em vez de estourar.
class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}

class _Slide extends StatelessWidget {
  const _Slide({
    required this.art,
    required this.planner,
    required this.catalog,
    required this.title,
    required this.body,
  });

  final OnboardingArt art;
  final bool planner;
  final bool catalog;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Space.xl),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              const SizedBox(height: Space.md),
              OnboardingStage(
                art: art,
                planner: planner,
                catalog: catalog,
                // Fonte ampliada: o texto ocupa mais, então o palco cede espaço.
                height:
                    (box.maxHeight *
                            (MediaQuery.textScalerOf(context).scale(10) > 11
                                ? 0.46
                                : 0.68))
                        .clamp(200.0, 440.0),
              ),
              const SizedBox(height: Space.xs),
              ExcludeSemantics(
                child: Text(
                  l10n.onboardingExample,
                  style: TextStyle(fontSize: 11, color: tokens.mutedText),
                ),
              ),
              const SizedBox(height: Space.lg),
              Semantics(
                header: true,
                child: _BalancedTitle(
                  title,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    height: 1.15,
                    color: tokens.strongText,
                  ),
                ),
              ),
              const SizedBox(height: Space.sm),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.5,
                  height: 1.45,
                  color: tokens.softText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Título centralizado que, ao quebrar, reparte as linhas por igual (sem
/// "órfã" de uma palavra) em vez de encolher a fonte.
class _BalancedTitle extends StatelessWidget {
  const _BalancedTitle(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final full = DefaultTextStyle.of(context).style.merge(style);
      int lines(double w) {
        final p = TextPainter(
          text: TextSpan(text: text, style: full),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout(maxWidth: w);
        return p.computeLineMetrics().length;
      }

      final n = lines(box.maxWidth);
      var lo = box.maxWidth / n, hi = box.maxWidth;
      if (n > 1) {
        for (var i = 0; i < 12; i++) {
          final mid = (lo + hi) / 2;
          if (lines(mid) > n) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
      }
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: n > 1 ? hi + 1 : box.maxWidth),
          child: Text(text, textAlign: TextAlign.center, style: style),
        ),
      );
    },
  );
}
