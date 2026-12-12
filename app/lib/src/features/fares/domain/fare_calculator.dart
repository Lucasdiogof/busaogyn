import 'package:flutter/foundation.dart';

import 'fare_rules.dart';

/// Como o passageiro paga. O benefício de integração só está documentado
/// para o Cartão Bilhete Único.
enum PaymentMethod { busaoCard, eventualCard, contactlessBank, other }

enum FareStatus {
  /// Valor calculado pelas regras, ainda sujeito às condições em [FareNote].
  conditional,

  /// Faixa de valores: as regras não dizem qual vale.
  range,

  /// Não dá para calcular com segurança: confirmar com a RMTC.
  undetermined,
}

/// Condições e limites que o passageiro precisa ver junto do valor.
enum FareNote {
  /// Vale se todos os embarques ocorrerem dentro da janela de 2h30 do 1º.
  withinWindow,

  /// Integração gratuita só vale no Cartão Bilhete Único.
  integrationNeedsBusaoCard,

  /// Meia Tarifa na alimentadora; o restante da viagem completa R$ 4,30 no
  /// terminal.
  halfFareFeederCompletes,

  /// Alimentadora de Meia Tarifa depois do 1º ônibus: regra não publicada.
  halfFareAfterFirst,

  /// Mais embarques que o limite de integrações: regra não publicada.
  beyondIntegrationLimit,

  /// Meio de pagamento sem integração documentada: pior caso por embarque.
  worstCasePerBoarding,

  /// Sem linhas para calcular.
  noBoardings,
}

@immutable
class FareEstimate {
  const FareEstimate(
    this.status, {
    this.minCents,
    this.maxCents,
    this.notes = const [],
  });

  final FareStatus status;

  /// Valor (ou limite inferior da faixa). `null` quando indeterminado.
  final int? minCents;
  final int? maxCents;
  final List<FareNote> notes;

  bool get isRange => status == FareStatus.range && minCents != maxCents;
}

/// Calcula a tarifa de uma viagem a partir das linhas, na ordem dos embarques.
/// Não conhece rotas nem tempo: o roteamento só entrega os códigos de linha.
FareEstimate estimateFare(
  List<String> lineIds,
  PaymentMethod method, {
  FareRules? rules,
}) {
  final r = rules ?? goianiaFareRules;
  if (lineIds.isEmpty) {
    return const FareEstimate(
      FareStatus.undetermined,
      notes: [FareNote.noBoardings],
    );
  }
  final feeder = [
    for (final id in lineIds) r.halfFareFeederLines.contains(fareLineKey(id)),
  ];
  final n = lineIds.length;

  if (method != PaymentMethod.busaoCard) {
    // Sem integração garantida: cada embarque pode custar a tarifa cheia.
    // Uma alimentadora pode custar a Meia Tarifa, mas não está documentado
    // fora do Bilhete Único: o mínimo fica em aberto.
    final min = feeder.first ? r.halfFareCents : r.fullFareCents;
    return FareEstimate(
      FareStatus.range,
      minCents: n == 1 ? min : r.fullFareCents,
      maxCents: n * r.fullFareCents,
      notes: [
        FareNote.integrationNeedsBusaoCard,
        if (n > 1) FareNote.worstCasePerBoarding,
      ],
    );
  }

  if (n - 1 > r.maxIntegrations) {
    return const FareEstimate(
      FareStatus.undetermined,
      notes: [FareNote.beyondIntegrationLimit],
    );
  }
  if (feeder.skip(1).any((f) => f)) {
    return const FareEstimate(
      FareStatus.undetermined,
      notes: [FareNote.halfFareAfterFirst],
    );
  }
  if (n == 1) {
    return FareEstimate(
      FareStatus.conditional,
      minCents: feeder.first ? r.halfFareCents : r.fullFareCents,
      maxCents: feeder.first ? r.halfFareCents : r.fullFareCents,
      notes: [if (feeder.first) FareNote.halfFareFeederCompletes],
    );
  }
  // 2+ ônibus: uma tarifa cheia cobre a viagem (a Meia Tarifa da alimentadora
  // se completa no terminal até o mesmo valor).
  return FareEstimate(
    FareStatus.conditional,
    minCents: r.fullFareCents,
    maxCents: r.fullFareCents,
    notes: [
      if (feeder.first) FareNote.halfFareFeederCompletes,
      FareNote.withinWindow,
    ],
  );
}

/// "R$ 4,30" (sem depender do idioma: a moeda é a mesma nos três).
String formatReais(int cents) =>
    'R\$ ${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';
