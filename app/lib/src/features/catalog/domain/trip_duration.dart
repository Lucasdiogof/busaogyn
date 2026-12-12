/// Duração total de uma viagem: arquitetura SEM estimativa.
///
/// Uma duração só pode ser calculada somando espera + ônibus + baldeações +
/// caminhadas, cada parcela com dado medido e vigente. Hoje nenhuma parcela
/// tem fonte confiável, então o único estimador existente devolve
/// [TripDurationUnavailable] com os motivos. Nada é inventado (velocidade
/// média, por exemplo) e a interface não exibe tempo.
enum DurationGap {
  /// A previsão da API é só a chegada ao primeiro ponto, não o trajeto todo.
  firstStopForecastOnly,

  /// Horários programados sem vigência confirmada (quadros possivelmente
  /// antigos).
  timetableNotValidated,

  /// Sem tempos observados entre pontos (histórico de GPS não é coletado).
  noObservedSegmentTimes,

  /// Sem espera de baldeação: depende de frequência/horário vigentes.
  noTransferWait,

  /// Velocidade de caminhada não validada e percurso real desconhecido (só
  /// há distância em linha reta).
  walkingNotMeasurable,

  /// Sem variação por dia da semana e horário do dia.
  noTimeOfDayProfile,
}

sealed class TripDuration {
  const TripDuration();
}

class TripDurationUnavailable extends TripDuration {
  const TripDurationUnavailable(this.gaps);

  final List<DurationGap> gaps;
}

/// Ponto de extensão: um estimador futuro só pode devolver [TripDuration]
/// estimada quando TODAS as lacunas de [currentDurationGaps] estiverem
/// resolvidas por dados medidos e com proveniência.
abstract interface class TripDurationEstimator {
  TripDuration estimate(Object trip);
}

const currentDurationGaps = [
  DurationGap.firstStopForecastOnly,
  DurationGap.timetableNotValidated,
  DurationGap.noObservedSegmentTimes,
  DurationGap.noTransferWait,
  DurationGap.walkingNotMeasurable,
  DurationGap.noTimeOfDayProfile,
];

class UnavailableDurationEstimator implements TripDurationEstimator {
  const UnavailableDurationEstimator();

  @override
  TripDuration estimate(Object trip) =>
      const TripDurationUnavailable(currentDurationGaps);
}
