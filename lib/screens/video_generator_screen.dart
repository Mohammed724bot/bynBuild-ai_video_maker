import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../models/video_generation_job.dart';
import '../services/api_exception.dart';
import '../services/video_service.dart';

class VideoGeneratorScreen extends StatefulWidget {
  const VideoGeneratorScreen({super.key});

  @override
  State<VideoGeneratorScreen> createState() => _VideoGeneratorScreenState();
}

class _VideoGeneratorScreenState extends State<VideoGeneratorScreen> {
  final VideoService _videoService = VideoService(baseUrl: 'https://api.yourdomain.com'); // استبدله برابط خادمك
  final TextEditingController _promptController = TextEditingController();
  
  bool _isLoading = false;
  String? _errorMessage;
  bool _canRetry = false;
  VideoGenerationJob? _currentJob;
  VideoPlayerController? _videoPlayerController;
  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    _videoPlayerController?.dispose();
    _videoService.dispose();
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _startGeneration() async {
    final text = _promptController.text.trim();
    if (text.isEmpty) return;

    if (_isDisposed) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _canRetry = false;
    });

    try {
      final submittedJob = await _videoService.submitPrompt(prompt: text);
      
      if (_isDisposed) return;

      final completedJob = await _videoService.pollJobStatus(
        submittedJob.id,
        onDispose: () => _isDisposed,
      );

      if (_isDisposed) return;

      if (completedJob.status == JobStatus.succeeded && completedJob.videoUrl != null) {
        _initializeVideoPlayer(completedJob.videoUrl!);
        setState(() {
          _currentJob = completedJob;
        });
      } else {
        setState(() {
          _errorMessage = completedJob.errorMessage ?? 'فشل إنشاء الفيديو.';
        });
      }
    } catch (e) {
      if (_isDisposed) return;
      if (e is ApiException) {
        setState(() {
          _errorMessage = e.message;
          _canRetry = e.isRetryable;
        });
      } else {
        setState(() {
          _errorMessage = 'حدث خطأ غير متوقع.';
        });
      }
    } finally {
      if (!_isDisposed) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _initializeVideoPlayer(String url) {
    _videoPlayerController?.dispose();
    _videoPlayerController = VideoPlayerController.networkUrl(Uri.parse(url))
      ..initialize().then((_) {
        if (!_isDisposed) setState(() {});
        _videoPlayerController?.play();
      });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('صانع الفيديو بالذكاء الاصطناعي'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              TextField(
                controller: _promptController,
                decoration: const InputDecoration(
                  labelText: 'صف الفيديو الذي تريده...',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.auto_awesome),
                ),
                maxLines: 3,
                enabled: !_isLoading,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _startGeneration,
                  child: _isLoading
                      ? const CircularProgressIndicator()
                      : const Text('إنشاء الفيديو'),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  color: Colors.red.withOpacity(0.1),
                  child: Row(
                    children: [
                      const Icon(Icons.error, color: Colors.red),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_errorMessage!, style: const TextStyle(color: Colors.red))),
                    ],
                  ),
                ),
                if (_canRetry) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _startGeneration,
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ],
              const SizedBox(height: 24),
              if (_videoPlayerController?.value.isInitialized ?? false)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: _videoPlayerController!.value.aspectRatio,
                    child: VideoPlayer(_videoPlayerController!),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
