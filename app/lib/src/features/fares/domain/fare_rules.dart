import 'package:flutter/foundation.dart';

/// Regras de tarifa da RMTC de Goiânia, separadas do roteamento.
///
/// Proveniência: páginas públicas oficiais lidas em 2026-12-12. NENHUMA
/// informa data de vigência; o que vale aqui é "conferido em", e o app mostra
/// essa data. Nada disto vem do catálogo da CMTC (licença pendente).
@immutable
class FareSource {
  const FareSource(this.url, this.facts);

  final String url;
  final String facts;
}

@immutable
class FareRules {
  const FareRules({
    required this.checkedOn,
    required this.fullFareCents,
    required this.halfFareCents,
    required this.maxIntegrations,
    required this.integrationWindow,
    required this.halfFareFeederLines,
    required this.sources,
  });

  /// Quando as regras foram conferidas nas fontes (não é vigência oficial).
  final DateTime checkedOn;
  final int fullFareCents;
  final int halfFareCents;

  /// Integrações gratuitas depois do primeiro embarque (Cartão Bilhete Único).
  final int maxIntegrations;
  final Duration integrationWindow;

  /// Linhas alimentadoras com Meia Tarifa (R$ 2,15 no embarque; o restante
  /// da viagem completa R$ 4,30 no terminal). Códigos com 3 dígitos.
  final Set<String> halfFareFeederLines;
  final List<FareSource> sources;
}

/// Código de linha no formato da lista oficial: numérico vira 3 dígitos.
String fareLineKey(String lineId) {
  final id = lineId.trim();
  return RegExp(r'^\d{1,3}$').hasMatch(id) ? id.padLeft(3, '0') : id;
}

final goianiaFareRules = FareRules(
  checkedOn: DateTime(2026, 12, 12),
  fullFareCents: 430,
  halfFareCents: 215,
  maxIntegrations: 4,
  integrationWindow: const Duration(hours: 2, minutes: 30),
  halfFareFeederLines: const {
    // Araguaia
    '340', '506', '508', '509', '522', '550', '555', '563', '569',
    // Cruzeiro
    '107', '211', '520', '523', '526', '527', '592',
    // Garavelo
    '032', '133', '186', '199', '282', '326', '333', '339', '501', '521',
    '572',
    // Goianira
    '332', '350', '351',
    // Maranata
    '570', '571', '576',
    // Nerópolis
    '957', '958',
    // Recanto do Bosque
    '597', '718',
    // Senador Canedo
    '299', '327', '328', '329', '331', '335', '336', '337', '342',
    // Trindade
    '729', '730', '731', '732', '733', '734', '736',
    // Veiga Jardim
    '502', '503', '514', '515', '516', '519', '525', '562',
  },
  sources: const [
    FareSource(
      'https://bilheteunico.rmtcgoiania.com.br/',
      'Tarifa R\$ 4,30; até 4 integrações após o 1º embarque em 2h30; só com o '
          'Cartão Bilhete Único (ex-Cartão Fácil); integração só em ônibus diferentes.',
    ),
    FareSource(
      'https://meiatarifa.rmtcgoiania.com.br/',
      'R\$ 2,15 nas alimentadoras dos terminais listados; para seguir viagem, '
          'mais R\$ 2,15 no terminal (total R\$ 4,30).',
    ),
    FareSource(
      'https://sistemabrt.rmtcgoiania.com.br/',
      'BRT: R\$ 4,30, mesmas regras de integração; pagamento com Bilhete Único, '
          'Sitpass Eventual ou cartão por aproximação.',
    ),
    FareSource(
      'https://sat.redemobconsorcio.com.br/paravoce/bilheteunico',
      'R\$ 4,30; até 4 integrações após o 1º embarque em 2h30 (conta a partir '
          'do 1º embarque); integração só para o Bilhete Único, não para outros '
          'cartões Sitpass; não informa o que ocorre fora do limite ou da janela.',
    ),
    FareSource(
      'https://www.sitpass.com.br/paravoce/bilheteunico',
      'Endereço antigo: respondeu 403 e não foi lido.',
    ),
  ],
);
