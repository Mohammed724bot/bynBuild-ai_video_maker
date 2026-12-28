enum JobStatus {
  queued,
  processing,
  succeeded,
  failed,
}

class VideoGenerationJob {
  final String id;
  final JobStatus status;
  final String? videoUrl;
  final String? errorMessage;

  VideoGenerationJob({
    required this.id,
    required this.status,
    this.videoUrl,
    this.errorMessage,
  });

  factory VideoGenerationJob.fromJson(Map<String, dynamic> json) {
    return VideoGenerationJob(
      id: json['jobId'] as String,
      status: _parseStatus(json['status'] as String),
      videoUrl: json['videoUrl'] as String?,
      errorMessage: json['error'] as String?,
    );
  }

  static JobStatus _parseStatus(String status) {
    switch (status) {
      case 'queued':
        return JobStatus.queued;
      case 'processing':
        return JobStatus.processing;
      case 'succeeded':
        return JobStatus.succeeded;
      case 'failed':
      default:
        return JobStatus.failed;
    }
  }
}
