import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/location/location_service.dart';
import '../../../core/share/share_text.dart';
import '../../../core/theme/busao_tokens.dart';
import '../../../core/ui/busao_components.dart';
import '../../saved_stops/domain/saved_stop.dart';
import '../../saved_stops/presentation/cubit/saved_stops_cubit.dart';
import '../../fares/domain/fare_calculator.dart';
import '../../fares/domain/fare_rules.dart';
import '../../transit/domain/entities/tracked_vehicle.dart';
import '../domain/network_geojson.dart';
import '../domain/point_trip.dart';
import '../domain/route_geometry.dart';
import '../domain/transit_catalog.dart';
import '../domain/trip_planner.dart';
import 'catalog_widgets.dart';
import 'share_texts.dart';

enum PlannerField { origin, destination }

/// Acima disto (linha reta) o cartão avisa para conferir o acesso.
const _farWalkM = 400;

/// Estado do planejador (fica com a página para sobreviver à troca de aba).
/// Tudo local: os textos digitados não saem do aparelho.
class TripPlannerController extends ChangeNotifier {
  TripPlannerController(this.catalog, {this.location});

  final TransitCatalog catalog;

  /// Posição do aparelho, só quando o passageiro toca em "minha localização".
  final LocationService? location;

  /// Origem por coordenada (localização). Exclusiva com [origin]; vive só em
  /// memória e nunca é gravada nem enviada.
  GeoPosition? originPoint;
  double? originAccuracyM;

  /// `true`: a origem por coordenada veio da localização do aparelho (senão,
  /// do toque no mapa).
  bool originIsMyLocation = false;

  /// Destino por coordenada (toque no mapa).
  GeoPosition? destinationPoint;
  bool locating = false;
  LocationProblem? locationProblem;

  /// Resultado da busca por coordenada (explica falhas e pontos candidatos).
  PointTripPlan? pointPlan;

  /// Alternativas na ordem exibida, uma por item de [plan].options.
  List<PointTripOption> shown = const [];
  PlanCriterion criterion = PlanCriterion.recommended;
  PaymentMethod payment = PaymentMethod.busaoCard;

  /// Grafo montado no primeiro uso (~2 ms com a base real).
  late final TripPlanner planner = TripPlanner(catalog);

  bool active = false;
  String? origin;
  String? destination;

  /// Campo que o próximo toque num ponto do mapa vai preencher.
  PlannerField? picking;
  TripPlan? plan;
  int? selected;

  TripOption? get selectedOption {
    final i = selected;
    final options = plan?.options;
    return i == null || options == null || i >= options.length
        ? null
        : options[i];
  }

  bool get hasOrigin => origin != null || originPoint != null;
  bool get hasDestination => destination != null || destinationPoint != null;
  bool get canSearch => hasOrigin && hasDestination;

  /// Viagens salvas guardam pontos do catálogo, não coordenadas.
  bool get canSave => origin != null && destination != null;

  /// A viagem só aparece no mapa e o toque no mapa só preenche campos com
  /// Planejar aberto. Origem, destino e resultados ficam guardados.
  void setActive(bool value) {
    if (active == value) return;
    active = value;
    if (!value) picking = null;
    notifyListeners();
  }

  /// Limpa origem, destino e resultados.
  void clear() {
    origin = null;
    originPoint = null;
    locationProblem = null;
    destination = null;
    destinationPoint = null;
    picking = null;
    _invalidate();
    notifyListeners();
  }

  /// A alternativa atual foi escolhida pelo passageiro (não pela busca).
  bool selectionByUser = false;

  void _invalidate() {
    pointPlan = null;
    shown = const [];
    plan = null;
    selected = null;
    selectionByUser = false;
  }

  void set(PlannerField field, String? stopId) {
    if (field == PlannerField.origin) {
      origin = stopId;
      originPoint = null;
      originIsMyLocation = false;
      locationProblem = null;
    } else {
      destination = stopId;
      destinationPoint = null;
    }
    picking = null;
    _invalidate();
    notifyListeners();
  }

  Future<void> useMyLocation() async {
    final service = location;
    if (service == null || locating) return;
    locating = true;
    locationProblem = null;
    notifyListeners();
    try {
      final fix = await service.current();
      origin = null;
      originPoint = fix.position;
      originAccuracyM = fix.accuracyM;
      originIsMyLocation = true;
      picking = null;
      _invalidate();
    } on LocationFailure catch (e) {
      locationProblem = e.problem;
    }
    locating = false;
    notifyListeners();
  }

  void swap() {
    // A precisão e o rótulo "minha localização" não passam para o destino.
    final fromPoint = originPoint;
    final previous = origin;
    origin = destination;
    originPoint = destinationPoint;
    originIsMyLocation = false;
    originAccuracyM = null;
    destination = previous;
    destinationPoint = fromPoint;
    _invalidate();
    notifyListeners();
  }

  void startPicking(PlannerField? field) {
    picking = field;
    notifyListeners();
  }

  /// Toque num ponto do mapa: preenche o campo pendente. `false` quando não
  /// há campo esperando (o toque segue o fluxo normal do mapa).
  /// Toque numa coordenada livre do mapa: preenche o campo pendente.
  bool pickPoint(GeoPosition point) {
    final field = picking;
    if (!active || field == null) return false;
    if (field == PlannerField.origin) {
      origin = null;
      originPoint = point;
      originIsMyLocation = false;
      originAccuracyM = null;
    } else {
      destination = null;
      destinationPoint = point;
    }
    picking = null;
    _invalidate();
    notifyListeners();
    return true;
  }

  bool pickFromMap(String stopId) {
    final field = picking;
    if (!active || field == null) return false;
    set(field, stopId);
    return true;
  }

  void search() {
    if (!canSearch) return;
    if (origin case final from? when destination != null) {
      final result = planner.plan(from, destination!);
      pointPlan = null;
      plan = result;
      shown = result.status == TripPlanStatus.ok
          ? [for (final t in result.options) PointTripOption(t, 0, 0)]
          : const [];
    } else {
      GeoPosition? positionOf(String? id, GeoPosition? point) {
        if (point != null) return point;
        final stop = id == null ? null : catalog.stop(id);
        return stop == null ? null : stopPosition(stop);
      }

      final source = positionOf(origin, originPoint);
      final target = positionOf(destination, destinationPoint);
      if (source == null || target == null) {
        pointPlan = null;
        plan = const TripPlan(TripPlanStatus.unknownStop);
        shown = const [];
      } else {
        final result = planBetweenPoints(planner, source, target);
        pointPlan = result;
        shown = result.options;
        plan = switch (result.status) {
          PointTripStatus.ok => TripPlan(
            TripPlanStatus.ok,
            const [],
            result.truncated,
          ),
          PointTripStatus.samePlace => const TripPlan(TripPlanStatus.sameStop),
          PointTripStatus.noStopNearOrigin => const TripPlan(
            TripPlanStatus.noCoverageOrigin,
          ),
          PointTripStatus.noStopNearDestination => const TripPlan(
            TripPlanStatus.noCoverageDestination,
          ),
          PointTripStatus.noRoute => TripPlan(
            TripPlanStatus.noRoute,
            const [],
            result.truncated,
          ),
        };
      }
    }
    _applyOrder();
    selected = shown.isEmpty ? null : 0;
    selectionByUser = false;
    searchSerial++;
    notifyListeners();
  }

  /// Ordena [shown] pelo critério e deixa [plan] com as mesmas alternativas.
  void _applyOrder() {
    final current = plan;
    if (current == null || current.status != TripPlanStatus.ok) return;
    shown = [...shown]
      ..sort((a, b) => PointTripOption.compare(a, b, criterion));
    plan = TripPlan(current.status, [
      for (final o in shown) o.trip,
    ], current.truncated);
  }

  void setCriterion(PlanCriterion value) {
    if (value == criterion) return;
    criterion = value;
    if (shown.isNotEmpty) {
      _applyOrder();
      selected = 0;
      selectionByUser = false;
    }
    notifyListeners();
  }

  void setPayment(PaymentMethod value) {
    if (value == payment) return;
    payment = value;
    notifyListeners();
  }

  /// Critérios em que a alternativa vence (só com 2+ alternativas).
  Set<PlanCriterion> winners(PointTripOption option) => {
    if (shown.length > 1)
      for (final c in PlanCriterion.values.skip(1))
        if (option.metric(c) == shown.map((o) => o.metric(c)).reduce(_min) &&
            shown.any((o) => o.metric(c) != option.metric(c)))
          c,
  };

  static num _min(num a, num b) => a < b ? a : b;

  /// Conta os toques em "Ver no mapa": tocar de novo na alternativa já
  /// mostrada reenquadra (o passageiro pode ter movido o mapa).
  int selectionSerial = 0;

  /// Conta as buscas feitas (a tela usa para recolher o formulário e mostrar
  /// as alternativas).
  int searchSerial = 0;

  void select(int index) {
    selected = index;
    selectionByUser = true;
    selectionSerial++;
    notifyListeners();
  }
}

/// Enquadramento de uma alternativa (todos os trechos desenhados).
GeoBounds tripBounds(TripOption option) =>
    GeoBounds.of([for (final leg in option.legs) ...leg.path]);

String _km(BuildContext context, int meters) => NumberFormat(
  '0.0',
  Localizations.localeOf(context).toString(),
).format(meters / 1000);

/// Planejador: origem, destino, inverter, buscar, alternativas.
class TripPlannerPanel extends StatefulWidget {
  const TripPlannerPanel({
    required this.controller,
    required this.onOpenStop,
    this.saved = false,
    this.onToggleSave,
    super.key,
  });

  final TripPlannerController controller;
  final ValueChanged<String> onOpenStop;

  /// Origem → destino atuais já estão nas viagens salvas.
  final bool saved;

  /// Salvar/remover o par atual; `null` esconde o botão.
  final VoidCallback? onToggleSave;

  @override
  State<TripPlannerPanel> createState() => _TripPlannerPanelState();
}

class _TripPlannerPanelState extends State<TripPlannerPanel> {
  final _queries = {
    PlannerField.origin: TextEditingController(),
    PlannerField.destination: TextEditingController(),
  };

  TripPlannerController get _c => widget.controller;

  /// Depois da busca o formulário vira um resumo; `true` = campos de volta.
  bool _editing = false;
  int _seenSearch = 0;

  @override
  void dispose() {
    for (final q in _queries.values) {
      q.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final plan = _c.plan;
        if (_seenSearch != _c.searchSerial) {
          _seenSearch = _c.searchSerial;
          _editing = false;
        }
        final summary = plan != null && !_editing;
        return Column(
          key: const ValueKey('trip-planner'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (summary)
              _summaryCard(context)
            else ...[
              // O título fica no cabeçalho da tela; aqui só salvar e limpar.
              if (_c.hasOrigin || _c.hasDestination)
                // Wrap: com fonte grande os botões descem em vez de transbordar.
                Wrap(
                  alignment: _c.canSave && widget.onToggleSave != null
                      ? WrapAlignment.spaceBetween
                      : WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_c.canSave && widget.onToggleSave != null)
                      TextButton.icon(
                        key: const ValueKey('planner-save'),
                        onPressed: widget.onToggleSave,
                        icon: Icon(
                          widget.saved
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_add_outlined,
                        ),
                        label: Text(
                          widget.saved ? l10n.tripSaved : l10n.tripSave,
                        ),
                      ),
                    TextButton(
                      key: const ValueKey('planner-clear'),
                      onPressed: _c.clear,
                      child: Text(l10n.plannerClear),
                    ),
                  ],
                ),
              // Contêiner próprio (e o do cartão em `_field`): sem eles, o leitor
              // de tela juntava o aviso e o cartão da origem ao nome do campo
              // Destino. O TextField fica de fora: envolvê-lo quebra a edição no
              // Web.
              // Com resultados na tela o aviso só ocupa o painel intermediário.
              if (_c.plan == null && _c.pointPlan == null) ...[
                Semantics(
                  container: true,
                  child: FootNote(child: Text(l10n.plannerIntro)),
                ),
                const SizedBox(height: Space.sm),
              ],
              _field(context, PlannerField.origin),
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  key: const ValueKey('planner-swap'),
                  tooltip: l10n.plannerSwap,
                  onPressed: !_c.hasOrigin && !_c.hasDestination
                      ? null
                      : _c.swap,
                  icon: const Icon(Icons.swap_vert_rounded),
                ),
              ),
              _field(context, PlannerField.destination),
              const SizedBox(height: Space.sm),
              FilledButton.icon(
                key: const ValueKey('planner-search'),
                onPressed: _c.canSearch ? _c.search : null,
                icon: const Icon(Icons.search_rounded),
                label: Text(l10n.plannerSearch),
              ),
            ],
            const SizedBox(height: Space.sm),
            if (plan != null) ..._results(context, plan),
          ],
        );
      },
    );
  }

  String _endText(PlannerField field) {
    final origin = field == PlannerField.origin;
    final point = origin ? _c.originPoint : _c.destinationPoint;
    if (point != null) {
      return origin && _c.originIsMyLocation
          ? l10n.plannerMyLocation
          : l10n.plannerMapPoint;
    }
    final id = origin ? _c.origin : _c.destination;
    final stop = id == null ? null : _c.catalog.stop(id);
    return stop?.address ?? (id == null ? '' : stopCode(stop, id));
  }

  /// Origem e destino da busca em duas linhas, com a volta aos campos: deixa
  /// as alternativas à vista no painel intermediário do celular.
  Widget _summaryCard(BuildContext context) {
    final tokens = context.tokens;
    Widget line(IconData icon, String label, String value) => Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Icon(icon, size: 18, color: tokens.accentText),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.strongText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey('planner-summary'),
        padding: const EdgeInsets.fromLTRB(
          Space.sm,
          Space.xxs,
          Space.xxs,
          Space.xxs,
        ),
        decoration: BoxDecoration(
          color: tokens.card,
          borderRadius: BorderRadius.circular(Radii.field),
          border: Border.all(color: tokens.hairline),
        ),
        child: Builder(
          builder: (context) {
            final narrow =
                MediaQuery.sizeOf(context).width < 360 ||
                MediaQuery.textScalerOf(context).scale(10) > 12;
            final actions = <Widget>[
              IconButton(
                key: const ValueKey('planner-swap'),
                tooltip: l10n.plannerSwap,
                onPressed: _c.swap,
                icon: const Icon(Icons.swap_vert_rounded),
              ),
              if (_c.canSave && widget.onToggleSave != null)
                IconButton(
                  key: const ValueKey('planner-save'),
                  tooltip: widget.saved ? l10n.tripSaved : l10n.tripSave,
                  onPressed: widget.onToggleSave,
                  icon: Icon(
                    widget.saved
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_add_outlined,
                  ),
                ),
              if (MediaQuery.sizeOf(context).width < 600)
                IconButton(
                  key: const ValueKey('planner-edit'),
                  tooltip: l10n.plannerEditSearch,
                  onPressed: () => setState(() => _editing = true),
                  icon: const Icon(Icons.edit_outlined),
                )
              else
                TextButton.icon(
                  key: const ValueKey('planner-edit'),
                  onPressed: () => setState(() => _editing = true),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(l10n.plannerEditSearch),
                ),
            ];
            final texts = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line(
                  Icons.trip_origin_rounded,
                  l10n.plannerOrigin,
                  _endText(PlannerField.origin),
                ),
                line(
                  Icons.place_rounded,
                  l10n.plannerDestination,
                  _endText(PlannerField.destination),
                ),
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  texts,
                  Wrap(alignment: WrapAlignment.end, children: actions),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: texts),
                ...actions,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _field(BuildContext context, PlannerField field) {
    final tokens = context.tokens;
    final id = field == PlannerField.origin ? _c.origin : _c.destination;
    final label = field == PlannerField.origin
        ? l10n.plannerOrigin
        : l10n.plannerDestination;
    final picking = _c.picking == field;
    final point = field == PlannerField.origin
        ? _c.originPoint
        : _c.destinationPoint;
    if (point != null) {
      return Semantics(
        container: true,
        child: Container(
          key: ValueKey('planner-${field.name}-point'),
          padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, 0, Space.xs),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(Radii.field),
            border: Border.all(color: tokens.hairline),
          ),
          child: Row(
            children: [
              Icon(
                field == PlannerField.origin && _c.originIsMyLocation
                    ? Icons.my_location_rounded
                    : Icons.location_searching_rounded,
                color: tokens.accentText,
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 12, color: tokens.mutedText),
                    ),
                    Text(
                      field == PlannerField.origin && _c.originIsMyLocation
                          ? l10n.plannerMyLocation
                          : l10n.plannerMapPoint,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: tokens.strongText,
                      ),
                    ),
                    if (field == PlannerField.origin &&
                        _c.originIsMyLocation &&
                        _c.originAccuracyM != null)
                      Text(
                        l10n.plannerLocationAccuracy(
                          _c.originAccuracyM!.round(),
                        ),
                        style: TextStyle(fontSize: 12, color: tokens.mutedText),
                      ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('planner-clear-${field.name}'),
                tooltip: l10n.clearCode,
                onPressed: () => _c.set(field, null),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      );
    }
    if (id != null) {
      final stop = _c.catalog.stop(id);
      final covered = _c.planner.covers(id);
      return Semantics(
        container: true,
        child: Container(
          key: ValueKey('planner-${field.name}-$id'),
          padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, 0, Space.xs),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(Radii.field),
            border: Border.all(color: tokens.hairline),
          ),
          child: Row(
            children: [
              Icon(
                field == PlannerField.origin
                    ? Icons.trip_origin_rounded
                    : Icons.place_rounded,
                color: tokens.accentText,
              ),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 12, color: tokens.mutedText),
                    ),
                    Text(
                      stop?.address ?? l10n.catalogStation,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: tokens.strongText,
                      ),
                    ),
                    Text(
                      [
                        stopCode(stop, id),
                        ?stop?.place,
                        if (!covered) l10n.plannerNotCovered,
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: tokens.mutedText),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('planner-clear-${field.name}'),
                tooltip: l10n.clearCode,
                onPressed: () => _c.set(field, null),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      );
    }
    final query = _queries[field]!;
    final results = query.text.trim().isEmpty
        ? const <CatalogStop>[]
        : _c.catalog.searchStops(query.text, limit: 5);
    // Ao digitar, o campo sobe para o topo do painel: as sugestões aparecem
    // logo abaixo, acima do teclado (no celular o painel já se expande).
    return Builder(
      builder: (fieldContext) => _fieldInput(
        fieldContext,
        field,
        label,
        picking,
        query,
        results,
        tokens,
      ),
    );
  }

  Widget _fieldInput(
    BuildContext fieldContext,
    PlannerField field,
    String label,
    bool picking,
    TextEditingController query,
    List<CatalogStop> results,
    BusaoTokens tokens,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: ValueKey('planner-input-${field.name}'),
          controller: query,
          textInputAction: TextInputAction.search,
          onChanged: (_) {
            setState(() {});
            // Depois do ajuste do cursor do próprio TextField, que
            // cancelaria a rolagem se viesse antes.
            Future<void>.delayed(const Duration(milliseconds: 250), () {
              if (!fieldContext.mounted) return;
              Scrollable.ensureVisible(
                fieldContext,
                // Folga para o rótulo flutuante do campo.
                alignment: 0.04,
                duration: motion(
                  fieldContext,
                  const Duration(milliseconds: 200),
                ),
              );
            });
          },
          decoration: InputDecoration(
            labelText: label,
            hintText: l10n.plannerSearchHint,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: Space.sm,
              vertical: Space.sm,
            ),
            filled: true,
            fillColor: tokens.card,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(Radii.field),
              borderSide: BorderSide(color: tokens.hairline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(Radii.field),
              borderSide: BorderSide(color: tokens.hairline),
            ),
            suffixIcon: IconButton(
              key: ValueKey('planner-pick-${field.name}'),
              tooltip: l10n.plannerPickOnMap,
              isSelected: picking,
              onPressed: () => _c.startPicking(picking ? null : field),
              icon: const Icon(Icons.ads_click_rounded),
            ),
          ),
        ),
        if (field == PlannerField.origin && _c.location != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('planner-my-location'),
              onPressed: _c.locating ? null : _c.useMyLocation,
              icon: const Icon(Icons.my_location_rounded, size: 18),
              label: Text(
                _c.locating ? l10n.nearbyLocating : l10n.plannerUseMyLocation,
              ),
            ),
          ),
          if (_c.locationProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xxs),
              child: FootNote(
                key: const ValueKey('planner-location-problem'),
                child: Text(switch (problem) {
                  LocationProblem.denied => l10n.nearbyDenied,
                  LocationProblem.deniedForever => l10n.nearbyDeniedForever,
                  LocationProblem.serviceOff => l10n.nearbyServiceOff,
                  LocationProblem.timeout => l10n.nearbyTimeout,
                  LocationProblem.unavailable => l10n.nearbyUnavailable,
                }),
              ),
            ),
        ],
        if (picking)
          Padding(
            padding: const EdgeInsets.only(top: Space.xxs),
            child: FootNote(
              key: ValueKey('planner-picking-${field.name}'),
              child: Text(l10n.plannerPicking(label)),
            ),
          ),
        for (final stop in results)
          InkWell(
            key: ValueKey('planner-result-${field.name}-${stop.id}'),
            onTap: () {
              query.clear();
              FocusScope.of(context).unfocus();
              _c.set(field, stop.id);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.xs,
                vertical: Space.xs,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    size: 18,
                    color: tokens.mutedText,
                  ),
                  const SizedBox(width: Space.xs),
                  Expanded(
                    child: Text(
                      [
                        stop.address ?? l10n.catalogStation,
                        stopCode(stop, stop.id),
                        if (!_c.planner.covers(stop.id)) l10n.plannerNotCovered,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: tokens.softText),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _results(BuildContext context, TripPlan plan) {
    final point = _c.pointPlan;
    final message = point != null && point.status != PointTripStatus.ok
        ? switch (point.status) {
            PointTripStatus.samePlace => l10n.plannerPointSamePlace,
            PointTripStatus.noStopNearOrigin => l10n.plannerPointNoStopOrigin,
            PointTripStatus.noStopNearDestination =>
              l10n.plannerPointNoStopDestination,
            _ => l10n.plannerNoRoute,
          }
        : switch (plan.status) {
            TripPlanStatus.ok => null,
            TripPlanStatus.sameStop => l10n.plannerSameStop,
            TripPlanStatus.unknownStop => l10n.plannerUnknownStop,
            TripPlanStatus.noCoverageOrigin => l10n.plannerNoCoverageOrigin,
            TripPlanStatus.noCoverageDestination =>
              l10n.plannerNoCoverageDestination,
            TripPlanStatus.noRoute => l10n.plannerNoRoute,
          };
    if (message != null) {
      return [
        MessageView(
          key: ValueKey('planner-status-${plan.status.name}'),
          icon: Icons.wrong_location_outlined,
          title: l10n.plannerNoResultTitle,
          body: message,
        ),
      ];
    }
    final fareDate = DateFormat.yMd(
      Localizations.localeOf(context).toString(),
    ).format(goianiaFareRules.checkedOn);
    return [
      // Região viva: o leitor de tela anuncia quantas alternativas a busca
      // achou, sem mover o foco.
      if (MediaQuery.sizeOf(context).width >= Breakpoints.panel) ...[
        Semantics(
          liveRegion: true,
          child: SectionLabel(
            icon: Icons.format_list_bulleted_rounded,
            label: l10n.plannerResultsTitle(plan.options.length),
          ),
        ),
        const SizedBox(height: Space.xs),
      ] else
        // O cabeçalho do painel já diz "N alternativas": aqui só anuncia.
        Semantics(
          liveRegion: true,
          label: l10n.plannerResultsTitle(plan.options.length),
          child: const SizedBox.shrink(),
        ),
      if (plan.options.length > 1) ...[
        _ChoiceRow<PlanCriterion>(
          keyPrefix: 'planner-sort',
          title: l10n.plannerSortTitle,
          showTitle: MediaQuery.sizeOf(context).width >= Breakpoints.panel,
          values: PlanCriterion.values,
          selected: _c.criterion,
          label: _criterionLabel,
          onSelected: _c.setCriterion,
        ),
        const SizedBox(height: Space.xs),
      ],
      _ChoiceRow<PaymentMethod>(
        keyPrefix: 'planner-pay',
        title: l10n.plannerPaymentTitle,
        values: PaymentMethod.values,
        selected: _c.payment,
        label: (m) => switch (m) {
          PaymentMethod.busaoCard => l10n.payBusaoCard,
          PaymentMethod.contactlessBank => l10n.payContactless,
          PaymentMethod.eventualCard => l10n.payEventual,
          PaymentMethod.other => l10n.payOther,
        },
        onSelected: _c.setPayment,
      ),
      const SizedBox(height: Space.xs),
      for (var i = 0; i < plan.options.length; i++) ...[
        _OptionCard(
          key: ValueKey('planner-option-$i'),
          catalog: _c.catalog,
          option: plan.options[i],
          point: i < _c.shown.length ? _c.shown[i] : null,
          winners: i < _c.shown.length
              ? _c.winners(_c.shown[i])
              : const <PlanCriterion>{},
          fare: estimateFare(
            [for (final l in plan.options[i].legs) l.shape.lineId],
            _c.payment,
            firstTransferAtTerminal:
                plan.options[i].legs.length > 1 &&
                _c.catalog
                        .stop(plan.options[i].legs.first.alight.stopId)
                        ?.kind ==
                    CatalogStopKind.terminal,
          ),
          selected: _c.selected == i,
          onSelect: () => _c.select(i),
          onOpenStop: widget.onOpenStop,
        ),
        const SizedBox(height: Space.xs),
      ],
      if (_c.selectedOption case final option?)
        Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (button) => TextButton.icon(
              key: const ValueKey('planner-share'),
              onPressed: () =>
                  shareText(button, tripShareText(_c.catalog, option)),
              icon: Icon(Icons.adaptive.share),
              label: Text(l10n.shareTripAction),
            ),
          ),
        ),
      if (_c.hasOrigin && _c.originPoint != null ||
          _c.destinationPoint != null ||
          (_c.pointPlan?.options.any((o) => o.walkM > 0) ?? false))
        FootNote(child: Text(l10n.plannerWalkNote)),
      FootNote(child: Text(l10n.fareReference(fareDate))),
      if (plan.truncated) FootNote(child: Text(l10n.plannerTruncated)),
      FootNote(child: Text(l10n.plannerNoTimes)),
    ];
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.catalog,
    required this.option,
    required this.fare,
    this.point,
    this.winners = const {},
    required this.selected,
    required this.onSelect,
    required this.onOpenStop,
    super.key,
  });

  final TransitCatalog catalog;
  final TripOption option;
  final PointTripOption? point;
  final Set<PlanCriterion> winners;
  final FareEstimate fare;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<String> onOpenStop;

  String _caution(TripCaution c) => switch (c) {
    TripCaution.orderNotCrossChecked => l10n.plannerCautionOrder,
    TripCaution.uncertainStop => l10n.plannerCautionUncertain,
    TripCaution.repeatedPass => l10n.plannerCautionRepeated,
    TripCaution.walkUnverified => l10n.plannerCautionWalk,
    TripCaution.inferredHub => l10n.plannerCautionHub,
    TripCaution.sameStation => l10n.plannerCautionSameStation,
  };

  Widget _noteRow(BusaoTokens tokens, IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: tokens.mutedText),
        const SizedBox(width: Space.xs),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12.5, color: tokens.softText),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final reliable = option.reliability == TripReliability.reliable;
    Widget stopLine(
      IconData icon,
      String label,
      String stopId, {
      String? extra,
    }) {
      final stop = catalog.stop(stopId);
      // Estação e terminal com ícone próprio (associação inferida).
      final shown = switch (stop?.kind) {
        CatalogStopKind.station => Icons.directions_transit_rounded,
        CatalogStopKind.terminal => Icons.hub_outlined,
        _ => icon,
      };
      return InkWell(
        onTap: () => onOpenStop(stopId),
        child: ConstrainedBox(
          // Alvo de toque mínimo (Android/TalkBack): a linha era mais baixa.
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(shown, size: 18, color: tokens.accentText),
                const SizedBox(width: Space.xs),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$label: ',
                          style: TextStyle(color: tokens.mutedText),
                        ),
                        TextSpan(
                          text: stop?.address ?? l10n.catalogStation,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: tokens.strongText,
                          ),
                        ),
                        TextSpan(text: ' · ${stopCode(stop, stopId)}'),
                        if (extra != null) TextSpan(text: ' · $extra'),
                      ],
                    ),
                    style: TextStyle(fontSize: 13, color: tokens.softText),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget legLine(TripLeg leg) => Padding(
      padding: const EdgeInsets.only(left: 26, top: 2, bottom: 2),
      child: Row(
        children: [
          IntrinsicWidth(child: RoutePlate(leg.shape.lineId, dense: true)),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Text(
              l10n.plannerLeg(
                directionLabel(leg.shape.direction),
                _km(context, leg.distanceM),
                leg.stops,
                leg.shape.variantId,
              ),
              style: TextStyle(fontSize: 12.5, color: tokens.softText),
            ),
          ),
        ],
      ),
    );

    final legs = option.legs;
    return Material(
      color: selected ? tokens.accentSoft : tokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(
          color: selected ? tokens.accent : tokens.hairline,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.all(Space.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xxs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    key: ValueKey(
                      'planner-reliability-${option.reliability.name}',
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: reliable
                          ? tokens.accent
                          : tokens.unconfirmedContainer,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          reliable
                              ? Icons.verified_rounded
                              : Icons.info_outline_rounded,
                          size: 14,
                          color: reliable
                              ? tokens.onAccent
                              : tokens.unconfirmed,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          reliable
                              ? l10n.plannerReliable
                              : l10n.plannerEstimated,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: reliable
                                ? tokens.onAccent
                                : tokens.unconfirmed,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    [
                      l10n.plannerBuses(legs.length),
                      if (option.transfers == 0)
                        l10n.plannerDirect
                      else
                        l10n.plannerTransfers(option.transfers),
                    ].join(' · '),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: tokens.strongText,
                    ),
                  ),
                ],
              ),
              if (winners.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xxs),
                  child: Text(
                    winners.map(_criterionLabel).join(' · '),
                    key: ValueKey('planner-winners-${option.key}'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tokens.accentText,
                    ),
                  ),
                ),
              if (point case final p?)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xxs),
                  child: Text(
                    p.walkM == 0
                        ? l10n.plannerRideOnly(_km(context, p.rideM))
                        : l10n.plannerSummary(_km(context, p.rideM), p.walkM),
                    style: TextStyle(fontSize: 12.5, color: tokens.softText),
                  ),
                ),
              const SizedBox(height: Space.xxs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _FareLine(
                      fare: fare,
                      key: ValueKey('planner-fare-${option.key}'),
                    ),
                  ),
                  TextButton.icon(
                    key: ValueKey('planner-show-${option.key}'),
                    onPressed: onSelect,
                    icon: Icon(
                      selected ? Icons.map_rounded : Icons.map_outlined,
                      size: 18,
                    ),
                    label: Text(
                      selected ? l10n.plannerOnMap : l10n.plannerShowOnMap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.xxs),
              if (point != null && point!.accessM > 0)
                _noteRow(
                  tokens,
                  Icons.directions_walk_rounded,
                  l10n.plannerWalkTo(point!.accessM),
                ),
              stopLine(
                Icons.trip_origin_rounded,
                l10n.plannerBoard,
                legs.first.board.stopId,
              ),
              legLine(legs.first),
              for (var i = 1; i < legs.length; i++) ...[
                stopLine(
                  Icons.transfer_within_a_station_rounded,
                  l10n.plannerTransfer,
                  legs[i - 1].alight.stopId,
                  extra: option.walkM > 0
                      ? l10n.plannerWalk(option.walkM)
                      : null,
                ),
                if (legs[i].board.stopId != legs[i - 1].alight.stopId)
                  stopLine(
                    Icons.directions_bus_outlined,
                    l10n.plannerBoard,
                    legs[i].board.stopId,
                  ),
                legLine(legs[i]),
              ],
              stopLine(
                Icons.place_rounded,
                l10n.plannerAlight,
                legs.last.alight.stopId,
              ),
              if (point != null && point!.egressM > 0)
                _noteRow(
                  tokens,
                  Icons.directions_walk_rounded,
                  l10n.plannerWalkFrom(point!.egressM),
                ),
              if (point != null &&
                  (point!.accessM > _farWalkM || point!.egressM > _farWalkM))
                _noteRow(
                  tokens,
                  Icons.info_outline_rounded,
                  l10n.plannerWalkFar,
                ),
              if (option.cautions.isNotEmpty) ...[
                const SizedBox(height: Space.xxs),
                for (final c in option.cautions)
                  Text(
                    '• ${_caution(c)}',
                    style: TextStyle(fontSize: 12, color: tokens.mutedText),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Viagens salvas (aba Salvos). Tocar recalcula o itinerário agora; o
/// menu renomeia ou remove. Ponto que não está mais no catálogo é avisado.
class SavedTripsSection extends StatelessWidget {
  const SavedTripsSection({
    required this.catalog,
    required this.onOpen,
    super.key,
  });

  final TransitCatalog catalog;
  final ValueChanged<SavedTrip> onOpen;

  String _end(String id) {
    final stop = catalog.stop(id);
    return stop?.address ?? stopCode(stop, id);
  }

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SavedStopsCubit, SavedStopsState, List<SavedTrip>>(
      selector: (state) => state.trips,
      builder: (context, trips) {
        if (trips.isEmpty) return const SizedBox.shrink();
        final tokens = context.tokens;
        return Column(
          key: const ValueKey('saved-trips'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(
              icon: Icons.alt_route_rounded,
              label: l10n.savedTripsTitle,
              trailing: Text(
                '${trips.length}',
                style: monoStyle(
                  TextStyle(fontSize: 12, color: tokens.mutedText),
                ),
              ),
            ),
            const SizedBox(height: Space.xs),
            for (final trip in trips) ...[
              _SavedTripTile(
                key: ValueKey('saved-trip-${trip.from}-${trip.to}'),
                trip: trip,
                route: '${_end(trip.from)} → ${_end(trip.to)}',
                missing:
                    catalog.stop(trip.from) == null ||
                    catalog.stop(trip.to) == null,
                onOpen: () => onOpen(trip),
              ),
              const SizedBox(height: Space.xs),
            ],
            const SizedBox(height: Space.sm),
          ],
        );
      },
    );
  }
}

enum _TripAction { rename, remove }

class _SavedTripTile extends StatelessWidget {
  const _SavedTripTile({
    required this.trip,
    required this.route,
    required this.missing,
    required this.onOpen,
    super.key,
  });

  final SavedTrip trip;
  final String route;
  final bool missing;
  final VoidCallback onOpen;

  Future<void> _rename(BuildContext context) async {
    final cubit = context.read<SavedStopsCubit>();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameTripDialog(initial: trip.name, hint: route),
    );
    if (name != null) await cubit.renameTrip(trip.from, trip.to, name);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final title = trip.name ?? route;
    return Material(
      color: tokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: tokens.hairline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card),
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, 0, Space.xs),
            child: Row(
              children: [
                Icon(Icons.alt_route_rounded, color: tokens.accentText),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: tokens.strongText,
                        ),
                      ),
                      if (trip.name != null || missing) ...[
                        const SizedBox(height: 2),
                        Text(
                          missing ? l10n.tripMissingStop : route,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: missing
                                ? tokens.unconfirmed
                                : tokens.mutedText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                PopupMenuButton<_TripAction>(
                  key: ValueKey('saved-trip-menu-${trip.from}-${trip.to}'),
                  tooltip: l10n.tripMenu,
                  onSelected: (action) => switch (action) {
                    _TripAction.rename => _rename(context),
                    _TripAction.remove =>
                      context.read<SavedStopsCubit>().removeTrip(
                        trip.from,
                        trip.to,
                      ),
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: _TripAction.rename,
                      child: Text(l10n.tripRename),
                    ),
                    PopupMenuItem(
                      value: _TripAction.remove,
                      child: Text(l10n.tripRemove),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// O diálogo é dono do campo: o controlador só é descartado quando o diálogo
/// termina de sair (descartar logo após o `pop` quebra a animação de saída).
class _RenameTripDialog extends StatefulWidget {
  const _RenameTripDialog({required this.initial, required this.hint});

  final String? initial;
  final String hint;

  @override
  State<_RenameTripDialog> createState() => _RenameTripDialogState();
}

class _RenameTripDialogState extends State<_RenameTripDialog> {
  late final _field = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.tripRenameTitle),
    content: TextField(
      key: const ValueKey('trip-name-field'),
      controller: _field,
      autofocus: true,
      maxLength: maxTripNameLength,
      decoration: InputDecoration(hintText: widget.hint),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(
        key: const ValueKey('trip-name-save'),
        onPressed: () => Navigator.pop(context, _field.text),
        child: Text(l10n.tripRenameSave),
      ),
    ],
  );
}

String _criterionLabel(PlanCriterion c) => switch (c) {
  PlanCriterion.recommended => l10n.sortRecommended,
  PlanCriterion.fewestTransfers => l10n.sortTransfers,
  PlanCriterion.leastWalk => l10n.sortWalk,
  PlanCriterion.shortestDistance => l10n.sortDistance,
  PlanCriterion.mostReliable => l10n.sortReliable,
};

/// Linha de opções (ordenação, pagamento): rótulo e chips que quebram linha.
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.keyPrefix,
    required this.title,
    this.showTitle = true,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final String keyPrefix;
  final String title;
  final bool showTitle;
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitle) ...[
          Text(title, style: TextStyle(fontSize: 12, color: tokens.mutedText)),
          const SizedBox(height: Space.xxs),
        ],
        // Uma linha rolável: várias linhas de opções empurrariam os
        // resultados para fora do painel intermediário.
        Semantics(
          container: !showTitle,
          label: showTitle ? null : title,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final v in values)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.xs),
                    child: ChoiceChip(
                      key: ValueKey('$keyPrefix-${(v as Enum).name}'),
                      label: Text(label(v)),
                      selected: v == selected,
                      onSelected: (_) => onSelected(v),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Tarifa estimada com as condições que a limitam, em palavras simples.
class _FareLine extends StatelessWidget {
  const _FareLine({required this.fare, super.key});

  final FareEstimate fare;

  String _note(FareNote n) => switch (n) {
    FareNote.withinWindow => l10n.fareNoteWithinWindow,
    FareNote.integrationNeedsBusaoCard => l10n.fareNoteNeedsBusaoCard,
    FareNote.halfFareFeederCompletes => l10n.fareNoteHalfFeeder,
    FareNote.halfFareAfterFirst => l10n.fareNoteHalfAfterFirst,
    FareNote.beyondIntegrationLimit => l10n.fareNoteBeyondLimit,
    FareNote.halfFareNeedsTerminal => l10n.fareNoteHalfNeedsTerminal,
    FareNote.noBoardings => l10n.fareUndetermined,
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final cents = fare.cents;
    final value = cents == null ? l10n.fareUndetermined : formatReais(cents);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${l10n.fareLabel}: ',
                style: TextStyle(color: tokens.mutedText),
              ),
              TextSpan(
                text: value,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: tokens.strongText,
                ),
              ),
            ],
          ),
          style: const TextStyle(fontSize: 13.5),
        ),
        // A condição fica logo abaixo do valor, com destaque.
        for (final n in fare.notes)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: tokens.unconfirmed,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _note(n),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: tokens.softText,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
