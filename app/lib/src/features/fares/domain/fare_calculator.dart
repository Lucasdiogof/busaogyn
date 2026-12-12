import 'package:flutter/foundation.dart';

import 'fare_rules.dart';

/// Como o passageiro paga. O benefício de integração só está documentado
/// para o Cartão Bilhete Único.
enum PaymentMethod { busaoCard, eventualCard, contactlessBank, other }

enum FareStatus {
  /// Valor calculado pelas regras, ainda sujeito às condições em [FareNote].
  conditional,

  /// Não dá para calcular com segurança: confirmar com a RMTC.
  undetermined,
}

/// Condições e limites que o passageiro precisa ver junto do valor.
enum FareNote {
  /// Vale se todos os embarques ocorrerem dentro da janela de 2h30 do 1º. Como
  /// o app não sabe a duração da viagem, essa condição nunca é dispensada.
  withinWindow,

  /// Integração gratuita só está documentada para o Cartão Bilhete Único.
  integrationNeedsBusaoCard,

  /// Meia Tarifa na alimentadora; o restante da viagem completa R$ 4,30 no
  /// terminal.
  halfFareFeederCompletes,

  /// Alimentadora de Meia Tarifa seguida de troca fora de terminal.
  halfFareNeedsTerminal,

  /// Alimentadora de Meia Tarifa depois do 1º ônibus: regra não publicada.
  halfFareAfterFirst,

  /// Mais embarques que o limite de integrações: regra não publicada.
  beyondIntegrationLimit,

  /// Sem linhas para calcular.
  noBoardings,
}

@immutable
class FareEstimate {
  const FareEstimate(this.status, {this.cents, this.notes = const []});

  final FareStatus status;

  /// Valor condicionado às [notes]. `null` quando indeterminado.
  final int? cents;
  final List<FareNote> notes;
}

/// Calcula a tarifa de uma viagem a partir das linhas, na ordem dos embarques.
/// Não conhece rotas nem tempo: o roteamento só entrega os códigos de linha.
///
/// Só devolve valor onde as fontes oficiais o sustentam; no resto, indeterminado
/// (nunca uma faixa inventada). [firstTransferAtTerminal] diz se a 1ª troca é
/// num terminal (o complemento da Meia Tarifa é pago lá).
FareEstimate estimateFare(
  List<String> lineIds,
  PaymentMethod method, {
  bool firstTransferAtTerminal = false,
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
    // A Meia Tarifa e a integração só estão documentadas com o Bilhete Único.
    // Um único ônibus comum custa a tarifa integral de referência.
    if (n == 1 && !feeder.first) {
      return FareEstimate(FareStatus.conditional, cents: r.fullFareCents);
    }
    return const FareEstimate(
      FareStatus.undetermined,
      notes: [FareNote.integrationNeedsBusaoCard],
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
      cents: feeder.first ? r.halfFareCents : r.fullFareCents,
      notes: [if (feeder.first) FareNote.halfFareFeederCompletes],
    );
  }
  if (feeder.first && !firstTransferAtTerminal) {
    return const FareEstimate(
      FareStatus.undetermined,
      notes: [FareNote.halfFareNeedsTerminal],
    );
  }
  // 2+ ônibus: uma tarifa cobre a viagem só dentro da janela de 2h30, que o
  // app não consegue comprovar.
  return FareEstimate(
    FareStatus.conditional,
    cents: r.fullFareCents,
    notes: [
      if (feeder.first) FareNote.halfFareFeederCompletes,
      FareNote.withinWindow,
    ],
  );
}

/// "R$ 4,30" (sem depender do idioma: a moeda é a mesma nos três).
String formatReais(int cents) =>
    'R\$ ${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';
