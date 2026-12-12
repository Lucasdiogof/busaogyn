import 'dart:async';
import 'dart:math' show Point;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../../../core/platform/map_attribution_offset.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/busao_tokens.dart';
import '../../../../core/ui/busao_components.dart';
import '../../../catalog/domain/network_geojson.dart';
import '../../../catalog/domain/route_geometry.dart';
import '../../domain/entities/map_vehicle.dart';
import '../../domain/entities/tracked_vehicle.dart';
import 'camera_follow.dart';
import 'map_follow_controller.dart';
import 'network_map_layers.dart';
import '../../domain/models/observed_movement.dart';
import 'vehicle_map_data.dart';
import 'vehicle_marker_image.dart';
import 'vehicle_motion.dart';

/// Distância da atribuição até a base do mapa. O MapLibre iOS já desloca os
/// ornamentos pelo `contentInset` (o [cameraBottom] da câmera); somar o
/// painel de novo jogava o botão para o topo, sob a barra de status.
@visibleForTesting
double attributionMarginBottom({
  required double coveredBottom,
  required double cameraBottom,
  TargetPlatform? platform,
  bool isWeb = kIsWeb,
}) {
  final ios =
      !isWeb && (platform ?? defaultTargetPlatform) == TargetPlatform.iOS;
  final covered = ios ? coveredBottom - cameraBottom : coveredBottom;
  return (covered < 0 ? 0.0 : covered) + Space.xs;
}

/// Parâmetros que a superfície nativa do mapa precisa receber.
class MapSurfaceParams {
  const MapSurfaceParams({
    required this.initialCameraPosition,
    required this.onMapCreated,
    required this.onStyleLoaded,
    required this.onCameraMove,
    required this.onCameraIdle,
  });

  final CameraPosition initialCameraPosition;
  final MapCreatedCallback onMapCreated;
  final OnStyleLoadedCallback onStyleLoaded;
  final OnCameraMoveCallback onCameraMove;
  final OnCameraIdleCallback onCameraIdle;
}

/// Constrói a superfície do mapa nativo; substituível em testes.
typedef VehicleMapBuilder =
    Widget Function(BuildContext context, MapSurfaceParams params);

/// Mapa principal, montado uma única vez. Recebe só a posição real do ônibus
/// acompanhado (ou nada) e nunca é reconstruído por mudanças de estado.
class TransitMap extends StatefulWidget {
  const TransitMap({
    required this.vehicleNumber,
    required this.position,
    required this.stale,
    this.observedHeading,
    this.observedTrail = const [],
    required this.styleString,
    required this.fallbackStyleString,
    this.followController,
    this.styleLoadTimeout = const Duration(seconds: 12),
    this.cameraPadding = EdgeInsets.zero,
    this.controlsPadding = EdgeInsets.zero,
    this.attributionBottom = 0,
    this.showControls = true,
    this.secondaryVehicles = const [],
    this.onSecondaryTap,
    this.onTrackedTap,
    this.onMapTap,
    this.onMapPoint,
    this.network,
    this.onStopTap,
    this.mapBuilder,
    super.key,
  });

  /// Ônibus acompanhado; `null` quando não há tracking.
  final String? vehicleNumber;

  /// Última coordenada recebida da API para [vehicleNumber].
  final GeoPosition? position;

  /// Posição antiga ou com falha recente: o marcador fica esmaecido.
  final bool stale;

  /// Direção observada do último deslocamento real do acompanhado (graus a
  /// partir do norte); `null` mantém o desenho com a frente para cima.
  final double? observedHeading;

  /// Posições reais recentes do acompanhado, desenhadas atrás dele.
  final List<GeoPosition> observedTrail;

  /// Estilo do tema atual (URL ou asset). Trocar recarrega o estilo; o
  /// marcador é recriado em `onStyleLoaded`.
  final String styleString;

  /// Usado quando [styleString] não termina de carregar em
  /// [styleLoadTimeout] (por exemplo, o Liberty noturno empacotado).
  final String fallbackStyleString;
  final Duration styleLoadTimeout;

  /// Expõe o follow para o botão "Centralizar" do painel.
  final MapFollowController? followController;

  /// Área coberta por painéis; a câmera centraliza no espaço visível.
  final EdgeInsets cameraPadding;

  /// Onde ficam os controles flutuantes do mapa.
  final EdgeInsets controlsPadding;

  /// Altura coberta por painéis na base do mapa; o controle nativo de
  /// atribuição do MapLibre fica logo acima dela.
  final double attributionBottom;

  /// Falso quando não há espaço de mapa visível para os controles.
  final bool showControls;

  /// Outros ônibus em tempo real do ponto, com posição real. Nunca movem a
  /// câmera nem roubam o foco do ônibus acompanhado.
  final List<MapVehicle> secondaryVehicles;

  /// Toque num ônibus secundário (recebe o número do veículo).
  final ValueChanged<String>? onSecondaryTap;

  /// Toque no ônibus acompanhado (abre os detalhes dele).
  final VoidCallback? onTrackedTap;

  /// Toque no mapa fora de qualquer ônibus.
  final VoidCallback? onMapTap;

  /// Coordenada tocada que não é um ponto da rede (origem/destino livres do
  /// planejador). Só dispara se nenhum ponto da rede foi tocado junto.
  final ValueChanged<GeoPosition>? onMapPoint;

  /// Pontos e trajetos da rede (catálogo de desenvolvimento). `null` = o
  /// mapa de sempre, sem nenhuma camada extra.
  final NetworkOverlay? network;

  /// Toque num ponto da rede (recebe o código do ponto).
  final ValueChanged<String>? onStopTap;
  final VehicleMapBuilder? mapBuilder;

  /// Contexto inicial: centro de Goiânia. Não representa ponto nem ônibus.
  static const initialCamera = CameraPosition(
    target: LatLng(-16.6869, -49.2648),
    zoom: 11.5,
  );

  static const trackingZoom = 16.0;

  @override
  State<TransitMap> createState() => _TransitMapState();
}

class _TransitMapState extends State<TransitMap>
    with SingleTickerProviderStateMixin {
  static const _cameraDuration = Duration(milliseconds: 700);
  static const _insetsDebounce = Duration(milliseconds: 150);

  /// Ônibus acompanhado maior que os demais; a frente gira conforme a
  /// direção observada.
  static const _trackedIconSize = 0.42;
  static const _secondaryIconSize = 0.26;

  /// Intervalo mínimo entre envios ao mapa durante a transição (~28 fps).
  static const _pushInterval = Duration(milliseconds: 36);

  final _follow = CameraFollow();
  final _motion = VehicleMotion();
  final _clock = Stopwatch()..start();
  late final Ticker _ticker;
  Duration _lastPush = Duration.zero;
  MapLibreMapController? _controller;
  bool _styleReady = false;

  /// Direção exibida do acompanhado e sua transição pelo menor arco.
  double? _shownHeading;
  double _headingFrom = 0;
  double? _headingTarget;
  Duration? _headingStart;

  /// Incrementado a cada carga de estilo; uma carga anterior que ainda
  /// estava esperando não adiciona sources/layers duplicados no estilo novo.
  int _styleLoad = 0;
  bool _wasCameraMoving = false;
  bool _following = true;
  Timer? _insetsTimer;
  double _attributionBottom = 0;

  /// Estilos que não carregaram nesta sessão; caem no [fallbackStyleString].
  final _failedStyles = <String>{};
  Timer? _styleWatchdog;

  String get _activeStyle => _failedStyles.contains(widget.styleString)
      ? widget.fallbackStyleString
      : widget.styleString;

  /// O próximo centralizar deve aproximar (primeira posição de um ônibus).
  bool _zoomOnNextCenter = true;

  LatLng? get _vehicleCenter {
    final position = widget.position;
    if (position == null) return null;
    return LatLng(position.latitude, position.longitude);
  }

  @override
  void didUpdateWidget(covariant TransitMap oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.followController != oldWidget.followController) {
      oldWidget.followController?.attach(null);
      widget.followController?.attach(_recenter);
      _report();
    }

    if (widget.styleString != oldWidget.styleString) {
      // O estilo novo apaga imagem, source e layers do ônibus; nada é
      // sincronizado até o próximo onStyleLoaded.
      _invalidateStyle();
      _armStyleWatchdog();
    }

    if (widget.vehicleNumber != oldWidget.vehicleNumber) {
      _follow.resume();
      _zoomOnNextCenter = true;
      _setFollowing(true);
      // Outro ônibus: a direção do anterior não vale para ele.
      _shownHeading = null;
      _headingTarget = null;
      _headingStart = null;
    }

    if (widget.observedHeading != oldWidget.observedHeading ||
        widget.vehicleNumber != oldWidget.vehicleNumber) {
      _setHeadingTarget(widget.observedHeading);
    }
    if (!identical(widget.observedTrail, oldWidget.observedTrail)) {
      unawaited(_pushTrail());
    }

    final positionChanged = vehiclePositionChanged(
      oldWidget.position,
      widget.position,
    );
    if (positionChanged ||
        widget.stale != oldWidget.stale ||
        widget.vehicleNumber != oldWidget.vehicleNumber ||
        !identical(widget.secondaryVehicles, oldWidget.secondaryVehicles)) {
      unawaited(_syncVehicle(follow: positionChanged && _follow.following));
      _report();
    }

    _syncNetwork(oldWidget.network, widget.network);

    if (widget.cameraPadding != oldWidget.cameraPadding ||
        widget.attributionBottom != oldWidget.attributionBottom) {
      // Debounce: arrastar o sheet não gera uma chamada nativa por frame.
      _insetsTimer?.cancel();
      _insetsTimer = Timer(_insetsDebounce, () {
        unawaited(_applyInsetsAndRefollow());
        _applyAttribution();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _attributionBottom = widget.attributionBottom;
    setWebMapAttributionOffset(_attributionBottom);
    widget.followController?.attach(_recenter);
    _armStyleWatchdog();
  }

  /// Só o mapa real carrega estilo; a superfície de teste não.
  void _armStyleWatchdog() {
    _styleWatchdog?.cancel();
    if (widget.mapBuilder != null) return;
    final style = _activeStyle;
    if (style == widget.fallbackStyleString) return;
    _styleWatchdog = Timer(widget.styleLoadTimeout, () {
      if (!mounted || _activeStyle != style) return;
      debugPrint('BusãoGyn: estilo "$style" não carregou; usando o padrão.');
      _invalidateStyle();
      setState(() => _failedStyles.add(style));
    });
  }

  /// O estilo vai mudar: a carga em curso deixa de valer já, antes de o
  /// estilo novo existir, e não cria nada nele.
  void _invalidateStyle() {
    _styleReady = false;
    _styleLoad++;
  }

  void _report() {
    widget.followController?.report(
      following: _following,
      hasVehicle: _vehicleCenter != null,
    );
  }

  void _applyAttribution() {
    if (!mounted || _attributionBottom == widget.attributionBottom) return;
    setState(() => _attributionBottom = widget.attributionBottom);
    setWebMapAttributionOffset(_attributionBottom);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _controller?.onFeatureTapped.remove(_onFeatureTapped);
    _insetsTimer?.cancel();
    _pointTimer?.cancel();
    _styleWatchdog?.cancel();
    widget.followController?.attach(null);
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onMapCreated(MapLibreMapController controller) {
    // Controller novo (mapa recriado): nada do estilo anterior existe nele.
    _controller?.removeListener(_onControllerChanged);
    _controller?.onFeatureTapped.remove(_onFeatureTapped);
    _controller = controller;
    controller.onFeatureTapped.add(_onFeatureTapped);
    _invalidateStyle();
    _wasCameraMoving = false;
    controller.addListener(_onControllerChanged);
  }

  /// Borda de subida de `isCameraMoving` = `movestart` nativo.
  void _onControllerChanged() {
    final moving = _controller?.isCameraMoving ?? false;
    if (moving && !_wasCameraMoving) _onCameraMovement();
    _wasCameraMoving = moving;
  }

  void _onCameraMovement() {
    // Antes da primeira posição não há o que seguir; mexer no mapa nesse
    // intervalo não impede a centralização inicial.
    if (_vehicleCenter == null) return;
    if (_follow.onCameraMovement()) _setFollowing(false);
  }

  void _onUserPointer() {
    // O passageiro mexeu no mapa: o enquadramento dele vale.
    _recentBounds = null;
    if (_vehicleCenter == null) return;
    if (_follow.onUserInteraction()) _setFollowing(false);
  }

  void _setFollowing(bool value) {
    if (_following == value || !mounted) return;
    setState(() => _following = value);
    _report();
  }

  /// Chamado a cada carga de estilo, inclusive após troca/recarga: imagens,
  /// sources e layers pertencem ao estilo e precisam ser recriados aqui.
  Future<void> _onStyleLoaded() async {
    _styleWatchdog?.cancel();
    final controller = _controller;
    if (controller == null) return;
    _styleReady = false;
    final load = ++_styleLoad;
    bool superseded() =>
        !mounted || !identical(controller, _controller) || load != _styleLoad;

    // Cada chamada nativa só sai se esta carga ainda vale. Uma carga
    // anterior que continuasse criaria source/layer no estilo novo, e a
    // carga nova falharia por id repetido, deixando o mapa sem ônibus.
    Future<bool> step(Future<void> Function() call) async {
      if (superseded()) return false;
      await call();
      return !superseded();
    }

    final tokens = context.tokens;
    final brightness = Theme.of(context).brightness;
    try {
      final images = <String, Uint8List>{};
      for (final variant in MarkerVariant.values) {
        images[busImageIds[variant]!] = await renderBusMarker(
          busMarkerStyle(variant, tokens: tokens, brightness: brightness),
        );
      }
      images[trackedHeadingImageId] = await renderBusMarker(
        busMarkerStyle(
          MarkerVariant.tracked,
          tokens: tokens,
          brightness: brightness,
        ),
        headingArrow: true,
      );
      for (final entry in images.entries) {
        if (!await step(() => controller.addImage(entry.key, entry.value))) {
          return;
        }
      }

      // Rede (pontos e trajetos) no fundo, só com o catálogo de dev.
      final network = widget.network;
      if (network != null &&
          !await addNetworkLayers(
            controller: controller,
            overlay: network,
            tokens: tokens,
            brightness: brightness,
            step: step,
          )) {
        return;
      }
      _shownNetwork = network;

      // Rastro observado no fundo, depois os secundários; o acompanhado
      // (halo + ônibus) sempre por cima.
      if (!await step(
            () => controller.addGeoJsonSource(
              observedTrailSourceId,
              observedTrailFeatureCollection(widget.observedTrail),
            ),
          ) ||
          !await step(
            () => controller.addLineLayer(
              observedTrailSourceId,
              observedTrailLayerId,
              LineLayerProperties(
                lineColor: _hex(_trailColor(tokens, brightness)),
                lineWidth: 2.5,
                lineOpacity: brightness == Brightness.dark ? 0.5 : 0.48,
                lineCap: 'round',
                lineJoin: 'round',
              ),
              enableInteraction: false,
            ),
          ) ||
          !await step(
            () => controller.addGeoJsonSource(
              secondarySourceId,
              secondaryFeatureCollection(
                widget.secondaryVehicles,
                (number) => _motion.shown(_secondaryKey(number)),
              ),
              promoteId: 'vehicleNumber',
            ),
          ) ||
          !await step(
            () => controller.addSymbolLayer(
              secondarySourceId,
              secondaryLayerId,
              SymbolLayerProperties(
                iconImage: _variantImageExpression,
                iconSize: _secondaryIconSize,
                iconAllowOverlap: true,
                iconIgnorePlacement: true,
                iconOpacity: const [
                  'case',
                  ['get', 'stale'],
                  0.65,
                  0.85,
                ],
              ),
            ),
          ) ||
          !await step(
            () => controller.addGeoJsonSource(
              vehicleSourceId,
              vehicleFeatureCollection(
                _motion.shown(_trackedKey),
                stale: widget.stale,
                heading: _shownHeading,
              ),
            ),
          ) ||
          !await step(
            () => controller.addCircleLayer(
              vehicleSourceId,
              vehicleHaloLayerId,
              CircleLayerProperties(
                circleRadius: 40,
                circleColor: _hex(tokens.accent),
                circleOpacity: const [
                  'case',
                  ['get', 'stale'],
                  0.04,
                  0.13,
                ],
                circleStrokeColor: _hex(tokens.accent),
                circleStrokeWidth: 1.25,
                circleStrokeOpacity: const [
                  'case',
                  ['get', 'stale'],
                  0.22,
                  0.5,
                ],
              ),
              enableInteraction: false,
            ),
          ) ||
          !await step(
            () => controller.addSymbolLayer(
              vehicleSourceId,
              vehicleLayerId,
              SymbolLayerProperties(
                iconImage: _variantImageExpression,
                iconSize: _trackedIconSize,
                // Frente do desenho = topo da imagem = norte; gira pela
                // direção observada, alinhado ao mapa.
                iconRotate: const ['get', 'heading'],
                iconRotationAlignment: 'map',
                iconAllowOverlap: true,
                iconIgnorePlacement: true,
                iconOpacity: const [
                  'case',
                  ['get', 'stale'],
                  0.75,
                  1.0,
                ],
              ),
            ),
          )) {
        return;
      }
    } catch (error) {
      if (!superseded()) {
        debugPrint('BusãoGyn: falha ao preparar o estilo do mapa: $error');
      }
      return;
    }
    _styleReady = true;
    await _applyInsets();
    // A rede pode ter mudado enquanto o estilo carregava.
    _syncNetwork(_shownNetwork, widget.network);
    // As posições podem ter mudado enquanto o estilo carregava.
    await _syncVehicle(follow: _follow.following);
    _applyPendingFocus();
  }

  /// Última versão da rede enviada ao estilo atual.
  NetworkOverlay? _shownNetwork;

  /// Tamanho do mapa no último layout (para enquadrar trajetos).
  Size _mapSize = Size.zero;
  int? _appliedFocus;
  MapFocus? _pendingFocus;

  /// Último enquadramento de trajeto/viagem: se o painel mudar de altura logo
  /// depois (teclado fechando, painel recolhendo), ele é refeito com os
  /// insets novos. No iOS, trocar o contentInset interrompe a animação de
  /// câmera em curso e o mapa parava perto de um dos extremos.
  MapFocus? _recentBounds;
  final _recentBoundsAge = Stopwatch();

  /// Reenvia ao nativo só as coleções que mudaram (mesma identidade = nada).
  void _syncNetwork(NetworkOverlay? previous, NetworkOverlay? next) {
    if (next == null) return;
    if (_styleReady && _shownNetwork != null) {
      final shown = _shownNetwork!;
      void push(String id, Map<String, dynamic> a, Map<String, dynamic> b) {
        if (!identical(a, b)) unawaited(_setSource(id, b));
      }

      push(netStopsSourceId, shown.stops, next.stops);
      push(netRouteSourceId, shown.route, next.route);
      push(netRouteEndsSourceId, shown.routeEnds, next.routeEnds);
      push(netRouteStopsSourceId, shown.routeStops, next.routeStops);
      push(netSelectedSourceId, shown.selectedStop, next.selectedStop);
      push(netTrackSourceId, shown.trackRoute, next.trackRoute);
      push(netPlanSourceId, shown.plan, next.plan);
      push(netMeSourceId, shown.me, next.me);
      _shownNetwork = next;
    }
    final focus = next.focus;
    if (focus != null && focus.serial != _appliedFocus) {
      _pendingFocus = focus;
      _applyPendingFocus();
    }
  }

  /// Leva a câmera ao ponto ou ao trajeto pedido. Com ônibus acompanhado, o
  /// seguir é pausado (o botão Centralizar volta a ele).
  void _applyPendingFocus() {
    final focus = _pendingFocus;
    final controller = _controller;
    if (focus == null || controller == null || !_styleReady) return;
    _pendingFocus = null;
    _appliedFocus = focus.serial;
    if (_vehicleCenter != null && _follow.onUserInteraction()) {
      _setFollowing(false);
    }
    final CameraUpdate update;
    final bounds = focus.bounds;
    final point = focus.point;
    _recentBounds = bounds == null ? null : focus;
    _recentBoundsAge
      ..reset()
      ..start();
    if (bounds != null) {
      // Centro + zoom calculados aqui: o fitBounds do Web, somado aos
      // insets do painel, deixava a câmera num estado inválido.
      final size = _mapSize;
      final padding = widget.cameraPadding;
      const margin = 48.0;
      final zoom = fitZoom(
        bounds,
        widthPx: size.width - padding.horizontal - margin * 2,
        heightPx: size.height - padding.vertical - margin * 2,
      );
      final center = bounds.center;
      update = CameraUpdate.newLatLngZoom(
        LatLng(center.latitude, center.longitude),
        zoom,
      );
    } else if (point != null) {
      final zoom = controller.cameraPosition?.zoom ?? 0;
      update = CameraUpdate.newLatLngZoom(
        LatLng(point.latitude, point.longitude),
        zoom > focus.zoom ? zoom : focus.zoom,
      );
    } else {
      return;
    }
    _follow.beginProgrammaticMove(_cameraDuration);
    unawaited(controller.animateCamera(update, duration: _cameraDuration));
  }

  static final _variantImageExpression = [
    'match',
    ['get', 'variant'],
    MarkerVariant.stale.name,
    busImageIds[MarkerVariant.stale]!,
    MarkerVariant.tracked.name,
    busImageIds[MarkerVariant.tracked]!,
    trackedHeadingVariant,
    trackedHeadingImageId,
    busImageIds[MarkerVariant.secondary]!,
  ];

  String? get _trackedNumber => widget.vehicleNumber;
  String get _trackedKey => 'T:${widget.vehicleNumber}';
  static String _secondaryKey(String number) => 'S:$number';

  /// Novos insets (painel mudou de altura): no Web isso corta a animação de
  /// câmera em curso; seguindo o ônibus, recentraliza no espaço visível.
  Future<void> _applyInsetsAndRefollow() async {
    await _applyInsets();
    if (!mounted || !_styleReady) return;
    if (_follow.following && _vehicleCenter != null) {
      await _centerOnVehicle();
    } else if (_recentBounds case final focus?
        when _recentBoundsAge.elapsed < const Duration(seconds: 3)) {
      _pendingFocus = focus;
      _applyPendingFocus();
    }
  }

  Future<void> _applyInsets() async {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _follow.beginProgrammaticMove(Duration.zero);
    await controller.updateContentInsets(widget.cameraPadding);
  }

  /// Registra as últimas posições reais; a transição A → B é visual e só
  /// acontece entre duas coordenadas recebidas.
  void _applyTargets() {
    final now = _clock.elapsed;
    _motion.retainOnly({
      if (_trackedNumber != null) _trackedKey,
      for (final vehicle in widget.secondaryVehicles)
        _secondaryKey(vehicle.vehicleNumber),
    });
    if (_trackedNumber != null) {
      _motion.setTarget(_trackedKey, widget.position, now);
    }
    for (final vehicle in widget.secondaryVehicles) {
      _motion.setTarget(
        _secondaryKey(vehicle.vehicleNumber),
        vehicle.position,
        now,
      );
    }
    if (_motion.animating && !_ticker.isActive) _ticker.start();
  }

  Future<void> _syncVehicle({required bool follow}) async {
    final controller = _controller;
    if (controller == null || !_styleReady) return;

    _applyTargets();
    // Sem posição o source fica vazio: nenhum marcador fictício.
    await _pushVehicles(tracked: true, secondary: true);
    if (follow) await _centerOnVehicle();
  }

  Future<void> _pushVehicles({
    required bool tracked,
    required bool secondary,
  }) async {
    _lastPush = _clock.elapsed;
    if (tracked) {
      await _setSource(
        vehicleSourceId,
        vehicleFeatureCollection(
          _motion.shown(_trackedKey),
          stale: widget.stale,
          heading: _shownHeading,
        ),
      );
    }
    if (secondary) {
      await _setSource(
        secondarySourceId,
        secondaryFeatureCollection(
          widget.secondaryVehicles,
          (number) => _motion.shown(_secondaryKey(number)),
        ),
      );
    }
  }

  /// Atualiza um source no lugar. Se o estilo trocou no meio da chamada, a
  /// falha é esperada: o próximo `onStyleLoaded` recria tudo.
  Future<void> _setSource(String id, Map<String, dynamic> data) async {
    final controller = _controller;
    if (controller == null || !_styleReady) return;
    final load = _styleLoad;
    try {
      await controller.setGeoJsonSource(id, data);
    } catch (error) {
      if (mounted && load == _styleLoad && _styleReady) {
        debugPrint('BusãoGyn: falha ao atualizar "$id" no mapa: $error');
      }
    }
  }

  /// Nova direção observada: gira do ângulo exibido até ela pelo menor
  /// arco, no mesmo tempo da transição de posição.
  void _setHeadingTarget(double? target) {
    if (target == null) {
      _shownHeading = null;
      _headingTarget = null;
      _headingStart = null;
      return;
    }
    if (_headingTarget == target) return;
    _headingFrom = _shownHeading ?? 0;
    _headingTarget = target;
    _headingStart = _clock.elapsed;
    if (!_ticker.isActive) _ticker.start();
  }

  /// Avança a rotação; `true` enquanto ainda gira.
  bool _tickHeading(Duration now) {
    final start = _headingStart;
    final target = _headingTarget;
    if (start == null || target == null) return false;
    final t =
        (now - start).inMicroseconds / markerTransitionDuration.inMicroseconds;
    _shownHeading = interpolateAngle(_headingFrom, target, t);
    if (t >= 1) {
      _shownHeading = target;
      _headingStart = null;
      return false;
    }
    return true;
  }

  Future<void> _pushTrail() => _setSource(
    observedTrailSourceId,
    observedTrailFeatureCollection(widget.observedTrail),
  );

  static Color _trailColor(BusaoTokens tokens, Brightness brightness) =>
      brightness == Brightness.dark
      ? tokens.accent
      : Color.lerp(tokens.accent, tokens.accentText, 0.35)!;

  void _onTick(Duration _) {
    final now = _clock.elapsed;
    final animatingBefore = _motion.animatingIds.toList();
    final headingBefore = _headingStart != null;
    final headingAnimating = _tickHeading(now);
    final stillAnimating = _motion.tick(now) || headingAnimating;
    if (!stillAnimating) _ticker.stop();
    // Durante a transição limita o ritmo; o quadro final (exatamente em B)
    // sempre é enviado.
    if (stillAnimating && now - _lastPush < _pushInterval) return;
    unawaited(
      _pushVehicles(
        tracked: animatingBefore.contains(_trackedKey) || headingBefore,
        secondary: animatingBefore.any((id) => id.startsWith('S:')),
      ),
    );
  }

  DateTime? _stopTapAt;
  Timer? _pointTimer;

  /// O plugin pode avisar o toque no mapa antes ou depois do toque no ponto:
  /// espera um instante e só emite a coordenada se nenhum ponto foi tocado.
  void _emitMapPoint(LatLng at) {
    final handler = widget.onMapPoint;
    if (handler == null) return;
    final started = DateTime.now();
    _pointTimer?.cancel();
    _pointTimer = Timer(const Duration(milliseconds: 80), () {
      final stopTap = _stopTapAt;
      if (stopTap != null &&
          stopTap.isAfter(
            started.subtract(const Duration(milliseconds: 200)),
          )) {
        return;
      }
      handler(GeoPosition(latitude: at.latitude, longitude: at.longitude));
    });
  }

  void _onFeatureTapped(
    Point<double> point,
    LatLng coordinates,
    String id,
    String layerId,
    Annotation? annotation,
  ) {
    if (layerId == secondaryLayerId) widget.onSecondaryTap?.call(id);
    if (layerId == vehicleLayerId) widget.onTrackedTap?.call();
    if (layerId == netStopsLayerId ||
        layerId == netRouteStopsLayerId ||
        layerId == netPlanPointsLayerId) {
      // Feição sem identificador (o plugin manda "null") não abre ponto.
      if (id.isNotEmpty && id != 'null') {
        _stopTapAt = DateTime.now();
        widget.onStopTap?.call(id);
      }
    }
    if (layerId == netClusterLayerId) unawaited(_zoomInto(coordinates));
  }

  /// Toque num grupo de pontos: aproxima ali para abrir o grupo.
  Future<void> _zoomInto(LatLng target) async {
    final controller = _controller;
    if (controller == null) return;
    final zoom = controller.cameraPosition?.zoom ?? netClusterMaxZoom;
    _follow.beginProgrammaticMove(_cameraDuration);
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(target, zoom + 2),
      duration: _cameraDuration,
    );
  }

  Future<void> _centerOnVehicle() async {
    final controller = _controller;
    final center = _vehicleCenter;
    if (controller == null || center == null) return;

    final zoom = controller.cameraPosition?.zoom ?? 0;
    final needsZoom = _zoomOnNextCenter && zoom < TransitMap.trackingZoom - 1;
    final update = needsZoom
        ? CameraUpdate.newLatLngZoom(center, TransitMap.trackingZoom)
        : CameraUpdate.newLatLng(center);
    // Só deixa de aproximar quando o zoom já chegou: uma animação cortada
    // (por exemplo, por insets do painel mudando) aproxima de novo.
    if (!needsZoom) _zoomOnNextCenter = false;
    _follow.beginProgrammaticMove(_cameraDuration);
    await controller.animateCamera(update, duration: _cameraDuration);
  }

  void _recenter() {
    _follow.resume();
    _setFollowing(true);
    unawaited(_centerOnVehicle());
  }

  static String _hex(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Widget _buildSurface(BuildContext context) {
    final params = MapSurfaceParams(
      initialCameraPosition: TransitMap.initialCamera,
      onMapCreated: _onMapCreated,
      onStyleLoaded: _onStyleLoaded,
      onCameraMove: (_) => _onCameraMovement(),
      onCameraIdle: () {},
    );
    final builder = widget.mapBuilder;
    if (builder != null) return builder(context, params);

    return MapLibreMap(
      styleString: _activeStyle,
      initialCameraPosition: params.initialCameraPosition,
      minMaxZoomPreference: const MinMaxZoomPreference(9, 19),
      compassEnabled: false,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      trackCameraPosition: true,
      logoViewPosition: LogoViewPosition.topLeft,
      attributionButtonPosition: AttributionButtonPosition.bottomRight,
      attributionButtonMargins: Point(
        Space.xs,
        attributionMarginBottom(
          coveredBottom: _attributionBottom,
          cameraBottom: widget.cameraPadding.bottom,
        ),
      ),
      onMapCreated: params.onMapCreated,
      onStyleLoadedCallback: params.onStyleLoaded,
      onCameraMove: params.onCameraMove,
      onCameraIdle: params.onCameraIdle,
      onMapClick: (_, coordinates) {
        widget.onMapTap?.call();
        _emitMapPoint(coordinates);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasVehicle = _vehicleCenter != null;
    final label = switch ((widget.vehicleNumber, hasVehicle)) {
      (final number?, true) =>
        widget.stale ? l10n.mapPositionStale(number) : l10n.mapPosition(number),
      (final number?, false) => l10n.mapPositionPending(number),
      _ => l10n.mapNoBus,
    };
    final others = widget.secondaryVehicles.length;
    final fullLabel = others == 0 ? label : '$label. ${l10n.mapOthers(others)}';

    // Tamanho lido depois do layout (sem envolver a platform view do mapa,
    // que no Web deixou de carregar o estilo dentro de um LayoutBuilder).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize) _mapSize = box.size;
    });
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          label: fullLabel,
          container: true,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _onUserPointer(),
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) _onUserPointer();
            },
            child: _buildSurface(context),
          ),
        ),
        if (hasVehicle && widget.showControls)
          Positioned(
            top: widget.controlsPadding.top,
            right: widget.controlsPadding.right,
            child: _RecenterButton(following: _following, onPressed: _recenter),
          ),
      ],
    );
  }
}

class _RecenterButton extends StatelessWidget {
  const _RecenterButton({required this.following, required this.onPressed});

  final bool following;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Seguindo: discreto. Pausado: âmbar e com rótulo, para o usuário saber
    // como voltar.
    final background = following ? tokens.glass : tokens.accent;
    final foreground = following ? tokens.accentText : tokens.onAccent;

    return Tooltip(
      message: l10n.centerBus,
      excludeFromSemantics: true,
      child: FocusLink(
        onTap: onPressed,
        builder: (_, focus) => Semantics(
          button: true,
          label: following ? l10n.centerBusFollowing : l10n.centerBusPaused,
          excludeSemantics: true,
          // Toque e foco no próprio nó: o excludeSemantics esconde os do
          // InkWell, e sem eles leitor de tela e Tab no Web não alcançam o botão.
          onTap: onPressed,
          focusable: true,
          focused: focus.focused,
          onFocus: focus.request,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(Radii.field),
              border: Border.all(
                color: following ? tokens.glassBorder : tokens.accent,
              ),
              boxShadow: [
                BoxShadow(
                  color: tokens.shadow,
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.field),
                onTap: onPressed,
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: SizedBox(
                    height: 48,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: following ? Space.sm : Space.md,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.my_location_rounded,
                            size: 22,
                            color: foreground,
                          ),
                          if (!following) ...[
                            const SizedBox(width: Space.xs),
                            Text(
                              l10n.center,
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
