import 'dart:io';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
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
  // ضع هنا رابط خادمك الخلفي (وليس مفتاح Replicate مباشرة)
  final VideoService _videoService = VideoService(baseUrl: 'https://api.yourdomain.com');
  final TextEditingController _promptController = TextEditingController();

  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  VideoGenerationJob? _currentJob;
  VideoPlayerController? _videoPlayerController;
  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    _videoPlayerController?.dispose();
    _promptController.dispose();
    _videoService.dispose();
    super.dispose();
  }

  Future<void> _startGeneration() async {
    final text = _promptController.text.trim();
    if (text.isEmpty || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentJob = null;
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
        _currentJob = completedJob;
        _initializeVideoPlayer(completedJob.videoUrl!);
      } else {
        setState(() {
          _errorMessage = completedJob.errorMessage ?? 'تعذر إنشاء الفيديو.';
        });
      }
    } catch (e) {
      if (_isDisposed) return;
      if (e is ApiException) {
        setState(() {
          _errorMessage = e.message;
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
        if (!_isDisposed) {
          setState(() {});
          _videoPlayerController?.play();
        }
      });
  }

  Future<void> _saveVideoToGallery(String videoUrl) async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
    });

    try {
      final hasAccess = await Gal.hasAccess();
      if (!hasAccess) {
        final requested = await Gal.requestAccess();
        if (!requested) {
          throw Exception('تم رفض صلاحية الوصول للمعرض.');
        }
      }

      final response = await http.get(Uri.parse(videoUrl));
      if (response.statusCode != 200) {
        throw Exception('فشل تحميل الفيديو من الرابط.');
      }

      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/video_${DateTime.now().millisecondsSinceEpoch}.mp4');
      await file.writeAsBytes(response.bodyBytes);

      await Gal.putVideo(file.path);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ الفيديو في المعرض بنجاح!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ أثناء الحفظ: $e')),
        );
      }
    } finally {
      if (!_isDisposed) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('صانع الفيديو'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              TextField(
                controller: _promptController,
                decoration: const InputDecoration(
                  labelText: 'صف المشهد الذي تريده...',
                  filled: true,
                  border: OutlineInputBorder(),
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
                      : const Text('إنشاء'),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.red),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 24),
              if (_videoPlayerController?.value.isInitialized ?? false) ...[
                AspectRatio(
                  aspectRatio: _videoPlayerController!.value.aspectRatio,
                  child: VideoPlayer(_videoPlayerController!),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: (_isSaving || _currentJob?.videoUrl == null)
                        ? null
                        : () => _saveVideoToGallery(_currentJob!.videoUrl!),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download),
                    label: Text(_isSaving ? 'جاري الحفظ...' : 'حفظ الفيديو في الجهاز'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
