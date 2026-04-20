import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

class AiService {
  // Override with: --dart-define=API_BASE_URL=http://<host>:8000
  static const String _apiBaseUrlOverride =
      String.fromEnvironment('API_BASE_URL', defaultValue: '');

  static String get _baseUrl {
    if (_apiBaseUrlOverride.isNotEmpty) {
      return _apiBaseUrlOverride;
    }
    if (kIsWeb) {
      return 'http://localhost:8000';
    }
    return defaultTargetPlatform == TargetPlatform.android
        ? 'http://10.0.2.2:8000'
        : 'http://127.0.0.1:8000';
  }

  final Dio _dio = Dio();

  String _jlptLevel = 'N5';
  bool _isJft = false;

  // Unique session ID — remembers this student's conversation
  final String _sessionId;

  AiService({String? sessionId})
      : _sessionId = sessionId ??
            'session_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';

  String get sessionId => _sessionId;

  void setJlptLevel(String level) => _jlptLevel = level;
  void setJftMode(bool isJft) => _isJft = isJft;

  Future<Map<String, dynamic>> sendMessage(String userMessage) async {
    _dio.options.validateStatus = (status) => true;

    try {
      final response = await _dio.post(
        '$_baseUrl/ask',
        options: Options(
          headers: {'Content-Type': 'application/json'},
        ),
        data: jsonEncode({
          'question':   userMessage,
          'jlpt_level': _jlptLevel,
          'is_jft':     _isJft,
          'session_id': _sessionId,
        }),
      );

      print('=== STATUS: ${response.statusCode} ===');
      print('=== SESSION: $_sessionId ===');
      print('=== BODY: ${response.data} ===');

      if (response.statusCode != 200) {
        return _errorResponse('Server error: ${response.statusCode}');
      }

      final rawData = response.data;
      Map<String, dynamic> data;

      if (rawData is Map<String, dynamic>) {
        data = rawData;
      } else if (rawData is Map) {
        data = Map<String, dynamic>.from(rawData);
      } else if (rawData is String && rawData.trim().isNotEmpty) {
        final decoded = jsonDecode(rawData);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        } else if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        } else {
          return _errorResponse('Invalid server response format');
        }
      } else {
        return _errorResponse('Empty response from server');
      }

      data = _normalizePayload(data);

      // Handle extra_examples — could be List or null
      List<Map<String, dynamic>> extraExamples = [];
      if (data['extra_examples'] != null) {
        try {
          extraExamples = List<Map<String, dynamic>>.from(
            (data['extra_examples'] as List).map(
              (e) => Map<String, dynamic>.from(e),
            ),
          );
        } catch (_) {
          extraExamples = [];
        }
      }

      return {
        'answer':         data['answer']        ?? '',
        'furigana':       data['furigana']       ?? '',
        'romaji':         data['romaji']         ?? '',
        'jlpt_level':     data['jlpt_level']     ?? _jlptLevel,
        'example_jp':     data['example_jp']     ?? '',
        'example_en':     data['example_en']     ?? '',
        'extra_examples': extraExamples,
        'grammar_note':   data['grammar_note']   ?? '',
        'correction':     data['correction']     ?? '',
        'encouragement':  data['encouragement']  ?? '',
        'follow_up':      data['follow_up']      ?? '',
        'stroke_hint':    data['stroke_hint']    ?? '',
        'from_notes':     data['from_notes']     ?? false,
      };
    } catch (e) {
      print('=== ERROR: $e ===');
      return _errorResponse('Connection error: $e');
    }
  }

  Future<String> generateChatTitle({
    required String firstMessage,
    String? jlptLevel,
    bool? isJft,
  }) async {
    final cleaned = firstMessage.trim();
    if (cleaned.isEmpty) return 'New chat';

    final fallback = _fallbackTitle(cleaned);
    final tempSessionId =
        'title_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';

    _dio.options.validateStatus = (status) => true;

    try {
      final response = await _dio.post(
        '$_baseUrl/ask',
        options: Options(headers: {'Content-Type': 'application/json'}),
        data: jsonEncode({
          'question':
              'Create a short chat title (max 6 words) for this message: "$cleaned". Return title only, no quotes, no punctuation at ends.',
          'jlpt_level': jlptLevel ?? _jlptLevel,
          'is_jft': isJft ?? _isJft,
          'session_id': tempSessionId,
        }),
      );

      if (response.statusCode != 200) return fallback;

      Map<String, dynamic> data;
      if (response.data is Map<String, dynamic>) {
        data = response.data as Map<String, dynamic>;
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data as Map);
      } else {
        return fallback;
      }

      final normalized = _normalizePayload(data);
      var title = normalized['answer']?.toString().trim() ?? '';
      if (title.isEmpty) return fallback;

      title = title
          .replaceAll('\n', ' ')
          .replaceAll(RegExp(r'^"+|"+$'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      if (title.isEmpty) return fallback;
      if (title.length > 42) {
        title = title.substring(0, 42).trimRight();
      }
      return title;
    } catch (_) {
      return fallback;
    }
  }

  String _fallbackTitle(String message) {
    final normalized = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= 42) return normalized;
    return '${normalized.substring(0, 42).trimRight()}...';
  }

  Map<String, dynamic> _normalizePayload(Map<String, dynamic> data) {
    final normalized = Map<String, dynamic>.from(data);
    final answer = normalized['answer']?.toString() ?? '';

    // Some backends send the full response payload as a JSON-like string inside `answer`.
    // Decode it so UI renders the actual answer fields instead of raw key/value text.
    if (_looksLikeEmbeddedPayload(answer)) {
      final decoded = _decodeEmbeddedPayload(answer);
      if (decoded.isNotEmpty) {
        for (final key in [
          'answer',
          'furigana',
          'romaji',
          'jlpt_level',
          'example_jp',
          'example_en',
          'grammar_note',
          'correction',
          'encouragement',
          'follow_up',
          'stroke_hint',
          'from_notes',
        ]) {
          if (decoded.containsKey(key) && (decoded[key]?.toString().isNotEmpty ?? false)) {
            normalized[key] = decoded[key];
          }
        }

        if (decoded['extra_examples'] is List) {
          normalized['extra_examples'] = decoded['extra_examples'];
        }
      }
    }

    return normalized;
  }

  bool _looksLikeEmbeddedPayload(String text) {
    final compact = text.trim();
    if (compact.isEmpty) return false;
    return compact.contains('"answer"') ||
        compact.contains('"answer：') ||
        compact.contains('"furigana"') ||
        compact.contains('"jlpt_level"');
  }

  Map<String, dynamic> _decodeEmbeddedPayload(String rawText) {
    var text = rawText.trim();

    // Normalize common smart/full-width punctuation before decoding.
    text = text
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('：', ':')
        .replaceAll('，', ',');

    final firstBrace = text.indexOf('{');
    final lastBrace = text.lastIndexOf('}');
    if (firstBrace != -1 && lastBrace != -1 && lastBrace > firstBrace) {
      text = text.substring(firstBrace, lastBrace + 1);
    }

    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Fall back to field extraction from imperfect JSON-like text.
    }

    final extracted = <String, dynamic>{};
    for (final key in [
      'answer',
      'furigana',
      'romaji',
      'jlpt_level',
      'example_jp',
      'example_en',
      'grammar_note',
      'correction',
      'encouragement',
      'follow_up',
      'stroke_hint',
    ]) {
      final value = _extractFieldValue(text, key);
      if (value != null && value.isNotEmpty) {
        extracted[key] = value;
      }
    }

    return extracted;
  }

  String? _extractFieldValue(String text, String key) {
    final escapedKey = RegExp.escape(key);

    final quoted = RegExp(
      '"$escapedKey"\\s*[:：]\\s*"([\\s\\S]*?)"',
      multiLine: true,
    ).firstMatch(text);
    if (quoted != null) {
      return quoted.group(1)?.trim();
    }

    final singleQuoted = RegExp(
      '"$escapedKey"\\s*[:：]\\s*\'([\\s\\S]*?)\'',
      multiLine: true,
    ).firstMatch(text);
    if (singleQuoted != null) {
      return singleQuoted.group(1)?.trim();
    }

    final bare = RegExp(
      '"$escapedKey"\\s*[:：]\\s*([^,}\\n]+)',
      multiLine: true,
    ).firstMatch(text);
    if (bare != null) {
      return bare.group(1)?.trim().replaceAll('"', '');
    }

    return null;
  }

  Map<String, dynamic> _errorResponse(String message) {
    return {
      'answer':         message,
      'furigana':       '',
      'romaji':         '',
      'jlpt_level':     _jlptLevel,
      'example_jp':     '',
      'example_en':     '',
      'extra_examples': <Map<String, dynamic>>[],
      'grammar_note':   '',
      'correction':     '',
      'encouragement':  '',
      'follow_up':      '',
      'stroke_hint':    '',
      'from_notes':     false,
    };
  }

  Future<Map<String, dynamic>> getNextQuizQuestion({
  String jlptLevel = 'N1',
  String topic = 'general',
}) async {
  _dio.options.validateStatus = (status) => true;
  try {
    final response = await _dio.post(
      '$_baseUrl/quiz/next',
      options: Options(headers: {'Content-Type': 'application/json'}),
      data: jsonEncode({
        'jlpt_level': jlptLevel,
        'session_id': _sessionId,
        'topic':      topic,
      }),
    );
    if (response.statusCode != 200) return {'error': 'Server error'};
    return Map<String, dynamic>.from(response.data);
  } catch (e) {
    return {'error': 'Connection error: $e'};
  }
}

Future<Map<String, dynamic>> submitQuizAnswer({
  required String question,
  required Map<String, dynamic> options,
  required String correct,
  required String studentAnswer,
  String jlptLevel = 'N1',
}) async {
  _dio.options.validateStatus = (status) => true;
  try {
    final response = await _dio.post(
      '$_baseUrl/quiz/answer',
      options: Options(headers: {'Content-Type': 'application/json'}),
      data: jsonEncode({
        'session_id':     _sessionId,
        'question':       question,
        'options':        options,
        'correct':        correct,
        'student_answer': studentAnswer,
        'jlpt_level':     jlptLevel,
      }),
    );
    if (response.statusCode != 200) return {'error': 'Server error'};
    return Map<String, dynamic>.from(response.data);
  } catch (e) {
    return {'error': 'Connection error: $e'};
  }
}
}