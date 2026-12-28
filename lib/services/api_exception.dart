class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final bool isRetryable;

  ApiException({
    required this.message,
    this.statusCode,
    this.isRetryable = false,
  });

  @override
  String toString() => message;
}
