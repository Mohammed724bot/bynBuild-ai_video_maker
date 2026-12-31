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
  static const String _defaultApiToken =
      'R8_O5MeZ0md3rGkhL8Re5xMBYVr6laYuCF2vug0B';
  static const String _envApiToken = String.fromEnvironment(
    'REPLICATE_API_TOKEN',
    defaultValue: _defaultApiToken,
  );
  static const String _predictionsUrl =
      'https://api.replicate.com/v1/predictions';

  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _apiTokenController =
      TextEditingController(text: _envApiToken);
  final TextEditingController _modelSlugController =
      TextEditingController(text: 'minimax/video-01');
  final TextEditingController _versionController = TextEditingController();

  VideoPlayerController? _videoController;

  bool _isGenerating = false;
  bool _isSaving = false;
  bool _obscureToken = true;
  String? _statusMessage;
  String? _errorMessage;
  String? _videoUrl;
  Timer? _pollingTimer;

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _videoController?.dispose();
    _promptController.dispose();
    _apiTokenController.dispose();
    _modelSlugController.dispose();
    _versionController.dispose();
    super.dispose();
  }

  Map<String, String> _replicateHeaders(String token, {bool preferWait = false}) {
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
    if (preferWait) {
      headers['Prefer'] = 'wait=60';
    }
    return headers;
  }

  Uri _buildCreatePredictionUri(String modelSlug, String version) {
    if (version.isNotEmpty) {
      return Uri.parse(_predictionsUrl);
    }
    final cleanSlug = modelSlug.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    if (cleanSlug.contains('/')) {
      return Uri.parse(
        'https://api.replicate.com/v1/models/$cleanSlug/predictions',
      );
    }
    return Uri.parse(_predictionsUrl);
  }

  String? _extractVideoUrl(Map<String, dynamic> data) {
    final output = data['output'];
    if (output is String && output.isNotEmpty) return output;
    if (output is List && output.isNotEmpty) {
      final first = output.first;
      if (first is String && first.isNotEmpty) return first;
    }
    final direct = data['videoUrl'] ?? data['output_url'] ?? data['url'];
    if (direct is String && direct.isNotEmpty) return direct;
    return null;
  }

  Future<void> _generateVideo() async {
    final prompt = _promptController.text.trim();
    final token = _apiTokenController.text.trim();
    final modelSlug = _modelSlugController.text.trim();
    final version = _versionController.text.trim();

    if (prompt.isEmpty) {
      setState(() => _errorMessage = 'الرجاء كتابة وصف الفيديو أولاً');
      return;
    }
    if (token.isEmpty) {
      setState(() => _errorMessage = 'الرجاء إدخال Replicate API Token');
      return;
    }
    if (version.isEmpty && !modelSlug.contains('/')) {
      setState(() {
        _errorMessage =
            'أدخل Model Slug بصيغة owner/model أو أدخل Version Hash';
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
      _statusMessage = 'جاري إرسال الطلب مباشرة إلى Replicate...';
    });

    try {
      final uri = _buildCreatePredictionUri(modelSlug, version);
      final body = <String, dynamic>{
        'input': {'prompt': prompt},
      };
      if (version.isNotEmpty) {
        body['version'] = version;
      }

      final response = await http
          .post(
            uri,
            headers: _replicateHeaders(token, preferWait: true),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 90));

      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          data['detail'] ??
              data['error'] ??
              'فشل إنشاء Prediction (${response.statusCode})',
        );
      }

      final status = data['status']?.toString().toLowerCase() ?? '';
      final immediateUrl = _extractVideoUrl(data);
      if (status == 'succeeded' && immediateUrl != null) {
        await _initializeVideoPlayer(immediateUrl);
        return;
      }
      if (status == 'failed' || status == 'canceled') {
        throw Exception(data['error']?.toString() ?? 'فشلت عملية التوليد');
      }

      final urls = data['urls'] as Map<String, dynamic>?;
      final getUrl = urls?['get']?.toString();
      final predictionId = data['id']?.toString();

      final pollUri = Uri.parse(
        getUrl ?? '$_predictionsUrl/$predictionId',
      );

      setState(() {
        _statusMessage = 'تم إنشاء المهمة، جاري انتظار اكتمال الفيديو...';
      });

      _startPolling(pollUri, token);
    } on SocketException catch (e) {
      setState(() {
        _isGenerating = false;
        _statusMessage = null;
        _errorMessage =
            'تعذر الوصول للشبكة (DNS/Internet): ${e.message}. جرّب بيانات الجوال أو Private DNS.';
      });
    } catch (e) {
      setState(() {
        _isGenerating = false;
        _statusMessage = null;
        _errorMessage = 'حدث خطأ أثناء الاتصال بـ Replicate: $e';
      });
    }
  }

  void _startPolling(Uri pollUri, String token) {
    _pollingTimer?.cancel();
    var attempts = 0;

    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      attempts++;
      if (attempts > 120) {
        timer.cancel();
        if (!mounted) return;
        setState(() {
          _isGenerating = false;
          _statusMessage = null;
          _errorMessage = 'انتهت مهلة انتظار توليد الفيديو';
        });
        return;
      }

      try {
        final response = await http
            .get(pollUri, headers: {'Authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 30));

        final data =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw Exception(
            data['detail'] ?? data['error'] ?? 'تعذر جلب حالة Prediction',
          );
        }

        final status = data['status']?.toString().toLowerCase() ?? 'unknown';

        if (status == 'succeeded') {
          timer.cancel();
          final url = _extractVideoUrl(data);
          if (url == null || url.isEmpty) {
            if (!mounted) return;
            setState(() {
              _isGenerating = false;
              _statusMessage = null;
              _errorMessage = 'اكتملت المعالجة لكن لم يُعثر على رابط الفيديو';
            });
            return;
          }
          await _initializeVideoPlayer(url);
        } else if (status == 'failed' || status == 'canceled') {
          timer.cancel();
          if (!mounted) return;
          setState(() {
            _isGenerating = false;
            _statusMessage = null;
            _errorMessage = data['error']?.toString() ?? 'فشل توليد الفيديو';
          });
        } else {
          if (!mounted) return;
          setState(() {
            _statusMessage = 'حالة Replicate: $status ...';
          });
        }
      } catch (e) {
        timer.cancel();
        if (!mounted) return;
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
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('صانع الفيديو (Replicate مباشر)'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _modelSlugController,
                decoration: InputDecoration(
                  labelText: 'Model Slug (owner/model)',
                  hintText: 'مثال: minimax/video-01',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _versionController,
                decoration: InputDecoration(
                  labelText: 'Version Hash (اختياري)',
                  hintText: 'اتركه فارغاً لاستخدام النموذج الرسمي أعلاه',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _apiTokenController,
                obscureText: _obscureToken,
                decoration: InputDecoration(
                  labelText: 'Replicate API Token (r8_...)',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureToken ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
              ),
              const SizedBox(height: 16),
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
                  child: Text(_statusMessage!, textAlign: TextAlign.center),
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
              if (_videoController != null &&
                  _videoController!.value.isInitialized) ...[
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
