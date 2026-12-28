import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../models/video_generation_job.dart';
import 'api_exception.dart';

class VideoService {
  final String baseUrl;
  final http.Client _client = http.Client();

  VideoService({required this.baseUrl});

  Future<VideoGenerationJob> submitPrompt({
    required String prompt,
    String duration = '5',
    String aspectRatio = '16:9',
  }) async {
    try {
      final response = await _client.post(
        Uri.parse('$baseUrl/api/videos/generate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'prompt': prompt,
          'duration': duration,
          'aspectRatio': aspectRatio,
        }),
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);
        return VideoGenerationJob.fromJson(data);
      } else {
        throw _handleError(response.statusCode, response.body);
      }
    } on SocketException {
      throw ApiException(
        message: 'لا يوجد اتصال بالإنترنت.',
        isRetryable: true,
      );
    } on TimeoutException {
      throw ApiException(
        message: 'انتهت مهلة الاتصال بالخادم.',
        isRetryable: true,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(message: 'حدث خطأ غير متوقع: $e');
    }
  }

  Future<VideoGenerationJob> pollJobStatus(String jobId, {required bool Function() onDispose}) async {
    int attempts = 0;
    const maxAttempts = 20;

    while (attempts < maxAttempts) {
      if (onDispose()) {
        throw ApiException(message: 'تم إلغاء الطلب.');
      }
      try {
        final response = await _client.get(
          Uri.parse('$baseUrl/api/videos/jobs/$jobId'),
        );

        if (response.statusCode >= 200 && response.statusCode < 300) {
          final data = jsonDecode(response.body);
          final job = VideoGenerationJob.fromJson(data);

          if (job.status == JobStatus.succeeded || job.status == JobStatus.failed) {
            return job;
          }
        }
      } catch (e) {
        // تجاهل أخطاء الشبكة المؤقتة أثناء الانتظار
      }

      await Future.delayed(const Duration(seconds: 5));
      attempts++;
    }

    throw ApiException(
      message: 'تجاوزت عملية الانتظار الوقت المحدد.',
      isRetryable: true,
    );
  }

  ApiException _handleError(int statusCode, String responseBody) {
    bool retryable = statusCode == 429 || statusCode >= 500;
    String message = 'خطأ في الخادم (رمز: $statusCode)';

    if (statusCode == 401 || statusCode == 403) {
      message = 'صلاحية الوصول مرفوضة.';
    } else if (statusCode == 429) {
      message = 'تم تجاوز الحد المسموح من الطلبات، يرجى المحاولة لاحقًا.';
    }

    return ApiException(
      message: message,
      statusCode: statusCode,
      isRetryable: retryable,
    );
  }

  void dispose() {
    _client.close();
  }
}
