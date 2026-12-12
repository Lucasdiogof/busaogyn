import 'package:busaogyn/src/features/fares/domain/fare_calculator.dart';
import 'package:busaogyn/src/features/fares/domain/fare_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bu = PaymentMethod.busaoCard;

  test('uma linha comum: tarifa integral de referência, sem condição', () {
    final f = estimateFare(['003'], bu);
    expect((f.status, f.cents), (FareStatus.conditional, 430));
    expect(f.notes, isEmpty);
  });

  test('vários ônibus com Bilhete Único: R\$ 4,30 só dentro de 2h30', () {
    final f = estimateFare(['003', '101', '012'], bu);
    expect(f.cents, 430, reason: 'não multiplica por ônibus');
    expect(f.notes, contains(FareNote.withinWindow));
    // A condição nunca é dispensada: a duração da viagem não é conhecida.
    for (final n in [2, 3, 4, 5]) {
      final ids = [for (var i = 1; i <= n; i++) '$i'];
      expect(estimateFare(ids, bu).notes, contains(FareNote.withinWindow));
    }
  });

  test('limite de 4 integrações: 5 ônibus condicionado, 6 indeterminado', () {
    expect(estimateFare(['1', '2', '3', '4', '5'], bu).cents, 430);
    final six = estimateFare(['1', '2', '3', '4', '5', '6'], bu);
    expect(six.status, FareStatus.undetermined);
    expect(six.cents, isNull);
    expect(six.notes, [FareNote.beyondIntegrationLimit]);
  });

  group('Meia Tarifa', () {
    test('alimentadora sozinha: R\$ 2,15 com a nota do complemento', () {
      final f = estimateFare(['032'], bu);
      expect(f.cents, 215);
      expect(f.notes, [FareNote.halfFareFeederCompletes]);
    });

    test('alimentadora + troca no terminal: R\$ 4,30 dentro da janela', () {
      final f = estimateFare(['32', '003'], bu, firstTransferAtTerminal: true);
      expect(f.cents, 430);
      expect(f.notes, [
        FareNote.halfFareFeederCompletes,
        FareNote.withinWindow,
      ]);
    });

    test('alimentadora + troca fora de terminal: indeterminado', () {
      final f = estimateFare(['032', '003'], bu);
      expect(f.status, FareStatus.undetermined);
      expect(f.cents, isNull);
      expect(f.notes, [FareNote.halfFareNeedsTerminal]);
    });

    test('alimentadora depois do 1º ônibus: regra não publicada', () {
      for (final terminal in [true, false]) {
        final f = estimateFare(
          ['003', '032'],
          bu,
          firstTransferAtTerminal: terminal,
        );
        expect(f.status, FareStatus.undetermined);
        expect(f.notes, [FareNote.halfFareAfterFirst]);
      }
      expect(
        estimateFare(['032', '340'], bu, firstTransferAtTerminal: true).status,
        FareStatus.undetermined,
        reason: 'duas alimentadoras em sequência',
      );
    });
  });

  for (final method in [
    PaymentMethod.contactlessBank,
    PaymentMethod.eventualCard,
    PaymentMethod.other,
  ]) {
    group('$method', () {
      test('integração não documentada: sem faixa, valor a confirmar', () {
        final f = estimateFare(['003', '101'], method);
        expect(f.status, FareStatus.undetermined);
        expect(f.cents, isNull);
        expect(f.notes, [FareNote.integrationNeedsBusaoCard]);
      });

      test('um ônibus comum: tarifa integral de referência', () {
        expect(estimateFare(['003'], method).cents, 430);
      });

      test('alimentadora: Meia Tarifa só documentada no Bilhete Único', () {
        expect(estimateFare(['032'], method).status, FareStatus.undetermined);
      });
    });
  }

  test('sem linhas: indeterminado', () {
    expect(estimateFare([], bu).status, FareStatus.undetermined);
  });

  test('regras: proveniência, data e 61 alimentadoras', () {
    expect(goianiaFareRules.halfFareFeederLines.length, 61);
    expect(goianiaFareRules.checkedOn, DateTime(2026, 12, 12));
    expect(goianiaFareRules.integrationWindow, const Duration(minutes: 150));
    expect(goianiaFareRules.maxIntegrations, 4);
    expect(
      goianiaFareRules.sources.every((s) => s.url.startsWith('https://')),
      isTrue,
    );
    expect(fareLineKey('7'), '007');
    expect(fareLineKey('MGP1'), 'MGP1');
    expect(formatReais(215), 'R\$ 2,15');
  });
}
