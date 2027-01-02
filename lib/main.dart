import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'video_generator_screen.dart';

void main() {
  runApp(const AiVideoMakerApp());
}

class AiVideoMakerApp extends StatelessWidget {
  const AiVideoMakerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'صانع الفيديو بالذكاء الاصطناعي',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar', 'SA'),
      supportedLocales: const [
        Locale('ar', 'SA'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        fontFamily: 'Roboto',
      ),
      home: const VideoGeneratorScreen(),
    );
  }
}
