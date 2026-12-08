/// Resultado tipado para operações assíncronas e de I/O sem exceções não tratadas.
sealed class Result<T> {
  const Result();

  bool get isSuccess => this is Success<T>;
  bool get isFailure => this is Failure<T>;

  T? get dataOrNull => switch (this) {
    Success<T>(value: final v) => v,
    Failure<T>() => null,
  };

  String? get errorOrNull => switch (this) {
    Success<T>() => null,
    Failure<T>(message: final m) => m,
  };

  /// Transforma o valor de sucesso preservando a falha original.
  Result<R> map<R>(R Function(T value) transform) => switch (this) {
    Success<T>(value: final v) => Success<R>(transform(v)),
    Failure<T>(message: final m, cause: final c) => Failure<R>(m, c),
  };
}

final class Success<T> extends Result<T> {
  final T value;
  const Success(this.value);
}

final class Failure<T> extends Result<T> {
  final String message;
  final Object? cause;
  const Failure(this.message, [this.cause]);
}

