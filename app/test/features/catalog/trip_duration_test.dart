import 'package:busaogyn/src/features/catalog/domain/trip_duration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sem dados confiáveis a duração fica indisponível, com os motivos', () {
    final d = const UnavailableDurationEstimator().estimate(Object());
    expect(d, isA<TripDurationUnavailable>());
    expect((d as TripDurationUnavailable).gaps, DurationGap.values);
  });
}
