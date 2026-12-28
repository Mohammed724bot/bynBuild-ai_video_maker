import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

class VideoGeneratorScreen extends StatefulWidget {
  const VideoGeneratorScreen({super.key});

  @override
  State<VideoGeneratorScreen> createState() => _VideoGeneratorScreenState();
}

class _VideoGeneratorScreenState extends State<VideoGeneratorScreen> {
  static const String baseUrl = 'https://video-generation-dhv5.onrender.com';

  final TextEditingController _promptController = TextEditingController();
  VideoPlayerController? _videoController;

  bool _isGenerating = false;
  bool _isSaving = false;
  String? _statusMessage;
  String? _errorMessage;
  String? _videoUrl;
  Timer? _pollingTimer;

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _videoController?.dispose();
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _generateVideo() async {
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() {
        _errorMessage = 'الرجاء كتابة وصف الفيديو أولاً';
      });
      return;
    }

    _pollingTimer?.cancel();
    await _videoController?.dispose();
    _videoController = null;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
      _videoUrl = null;
      _statusMessage = 'جاري فحص الاتصال وإرسال الطلب إلى الخادم...';
    });

    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/api/videos/generate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'prompt': prompt}),
          )
          .timeout(const Duration(seconds: 90));

      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

      if (response.statusCode != 200 && response.statusCode != 202) {
        throw Exception(data['error'] ?? data['detail'] ?? 'فشل بدء توليد الفيديو');
      }

      final jobId = data['jobId']?.toString();
      if (jobId == null || jobId.isEmpty) {
        throw Exception('لم يُرجع الخادم رقم الطلب (jobId)');
      }

      setState(() {
        _statusMessage = 'تم استلام الطلب، جاري إنشاء الفيديو...';
      });

      _startPolling(jobId);
    } on SocketException catch (e) {
      setState(() {
        _isGenerating = false;
        _statusMessage = null;
        _errorMessage =
            'تعذر حل اسم الخادم أو الوصول للشبكة (DNS/Internet): ${e.message}. جرّب بيانات الجوال أو تفعيل Private DNS (dns.google).';
      });
    } catch (e) {
      setState(() {
        _isGenerating = false;
        _statusMessage = null;
        _errorMessage = 'حدث خطأ أثناء الاتصال: $e';
      });
    }
  }

  void _startPolling(String jobId) {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      try {
        final response = await http
            .get(Uri.parse('$baseUrl/api/videos/jobs/$jobId'))
            .timeout(const Duration(seconds: 30));

        final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        if (response.statusCode != 200) {
          throw Exception(data['error'] ?? 'تعذر جلب حالة الطلب');
        }

        final status = data['status']?.toString() ?? 'unknown';

        if (status == 'succeeded') {
          timer.cancel();
          final url = data['videoUrl']?.toString();
          if (url == null || url.isEmpty) {
            setState(() {
              _isGenerating = false;
              _statusMessage = null;
              _errorMessage = 'اكتملت المعالجة لكن لم يتم العثور على رابط الفيديو';
            });
            return;
          }

          await _initializeVideoPlayer(url);
        } else if (status == 'failed' || status == 'canceled') {
          timer.cancel();
          setState(() {
            _isGenerating = false;
            _statusMessage = null;
            _errorMessage = data['error']?.toString() ?? 'فشل توليد الفيديو';
          });
        } else {
          setState(() {
            _statusMessage = 'حالة المعالجة: $status ...';
          });
        }
      } catch (e) {
        timer.cancel();
        setState(() {
          _isGenerating = false;
          _statusMessage = null;
          _errorMessage = 'خطأ أثناء التحقق من الحالة: $e';
        });
      }
    });
  }

  Future<void> _initializeVideoPlayer(String url) async {
    try {
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      await controller.initialize();
      controller.setLooping(true);
      await controller.play();

      if (!mounted) return;
      setState(() {
        _videoController = controller;
        _videoUrl = url;
        _isGenerating = false;
        _statusMessage = 'تم توليد الفيديو بنجاح!';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _videoUrl = url;
        _isGenerating = false;
        _statusMessage = null;
        _errorMessage = 'تم توليد الفيديو لكن تعذر تشغيله داخل التطبيق: $e';
      });
    }
  }

  Future<void> _saveVideoToGallery() async {
    if (_videoUrl == null) return;

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        await Gal.requestAccess(toAlbum: true);
      }

      final response = await http.get(Uri.parse(_videoUrl!));
      if (response.statusCode != 200) {
        throw Exception('تعذر تحميل ملف الفيديو للحفظ');
      }

      final tempDir = await getTemporaryDirectory();
      final filePath =
          '${tempDir.path}/ai_video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final file = File(filePath);
      await file.writeAsBytes(response.bodyBytes);

      await Gal.putVideo(file.path);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ الفيديو في معرض الصور بنجاح'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('فشل حفظ الفيديو: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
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
        title: const Text('صانع الفيديو بالذكاء الاصطناعي'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _promptController,
                maxLines: 4,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'وصف الفيديو',
                  hintText: 'مثال: قطة تمشي في شوارع طوكيو ليلاً تحت المطر...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _isGenerating ? null : _generateVideo,
                icon: _isGenerating
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.movie_creation_outlined),
                label: Text(_isGenerating ? 'جاري التوليد...' : 'توليد الفيديو'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(height: 16),
              if (_statusMessage != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.deepPurple.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _statusMessage!,
                    textAlign: TextAlign.center,
                  ),
                ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              ],
              if (_videoController != null && _videoController!.value.isInitialized) ...[
                const SizedBox(height: 24),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AspectRatio(
                    aspectRatio: _videoController!.value.aspectRatio,
                    child: VideoPlayer(_videoController!),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton.filledTonal(
                      onPressed: () {
                        setState(() {
                          if (_videoController!.value.isPlaying) {
                            _videoController!.pause();
                          } else {
                            _videoController!.play();
                          }
                        });
                      },
                      icon: Icon(
                        _videoController!.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isSaving ? null : _saveVideoToGallery,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.download_rounded),
                        label: Text(
                          _isSaving ? 'جاري الحفظ...' : 'حفظ الفيديو في المعرض',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
