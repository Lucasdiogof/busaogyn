import 'package:busaogyn/src/features/fares/domain/fare_calculator.dart';
import 'package:busaogyn/src/features/fares/domain/fare_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bu = PaymentMethod.busaoCard;

  test('uma linha comum: tarifa cheia, sem condição de integração', () {
    final f = estimateFare(['003'], bu);
    expect(
      (f.status, f.minCents, f.maxCents),
      (FareStatus.conditional, 430, 430),
    );
    expect(f.notes, isEmpty);
  });

  test('vários ônibus com Bilhete Único NÃO multiplicam a tarifa', () {
    final f = estimateFare(['003', '101', '012'], bu);
    expect((f.minCents, f.maxCents), (430, 430));
    expect(f.notes, contains(FareNote.withinWindow));
  });

  test('limite de 4 integrações: 5 ônibus ok, 6 indeterminado', () {
    expect(estimateFare(['1', '2', '3', '4', '5'], bu).minCents, 430);
    final six = estimateFare(['1', '2', '3', '4', '5', '6'], bu);
    expect(six.status, FareStatus.undetermined);
    expect(six.minCents, isNull);
    expect(six.notes, [FareNote.beyondIntegrationLimit]);
  });

  test(
    'Meia Tarifa: alimentadora sozinha R\$ 2,15; com continuação R\$ 4,30',
    () {
      final alone = estimateFare(['032'], bu);
      expect((alone.minCents, alone.maxCents), (215, 215));
      expect(alone.notes, [FareNote.halfFareFeederCompletes]);
      final trip = estimateFare(['32', '003'], bu);
      expect((trip.minCents, trip.maxCents), (430, 430));
      expect(trip.notes, contains(FareNote.halfFareFeederCompletes));
    },
  );

  test('alimentadora depois do 1º ônibus: regra não publicada', () {
    final f = estimateFare(['003', '032'], bu);
    expect(f.status, FareStatus.undetermined);
    expect(f.notes, [FareNote.halfFareAfterFirst]);
  });

  for (final method in [
    PaymentMethod.contactlessBank,
    PaymentMethod.eventualCard,
    PaymentMethod.other,
  ]) {
    test('$method: integração não garantida, faixa até o pior caso', () {
      final f = estimateFare(['003', '101'], method);
      expect(f.status, FareStatus.range);
      expect((f.minCents, f.maxCents), (430, 860));
      expect(f.notes, contains(FareNote.integrationNeedsBusaoCard));
      expect(f.notes, contains(FareNote.worstCasePerBoarding));
      expect(estimateFare(['003'], method).maxCents, 430);
    });
  }

  test('sem linhas: indeterminado', () {
    expect(estimateFare([], bu).status, FareStatus.undetermined);
  });

  test('regras: proveniência, data e 61 alimentadoras', () {
    expect(goianiaFareRules.halfFareFeederLines.length, 61);
    expect(goianiaFareRules.checkedOn, DateTime(2026, 12, 12));
    expect(goianiaFareRules.integrationWindow, const Duration(minutes: 150));
    expect(
      goianiaFareRules.sources.every((s) => s.url.startsWith('https://')),
      isTrue,
    );
    expect(fareLineKey('7'), '007');
    expect(fareLineKey('MGP1'), 'MGP1');
    expect(formatReais(215), 'R\$ 2,15');
  });
}
