import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

class ChatHistoryService {
  ChatHistoryService._();

  static final ChatHistoryService instance = ChatHistoryService._();
  static const String _storageKey = 'chat_threads';

  Future<SharedPreferences> _prefs() async {
    return SharedPreferences.getInstance();
  }

  Future<List<Map<String, dynamic>>> _readThreads() async {
    final prefs = await _prefs();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      return [];
    }

    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return [];
    }

    return decoded
        .whereType<Map>()
        .map((thread) => Map<String, dynamic>.from(thread))
        .toList();
  }

  Future<void> _writeThreads(List<Map<String, dynamic>> threads) async {
    final prefs = await _prefs();
    await prefs.setString(_storageKey, jsonEncode(threads));
  }

  Future<List<Map<String, dynamic>>> getThreads() async {
    final threads = await _readThreads();

    threads.sort((a, b) {
      final bTime = (b['updated_at'] as int?) ?? 0;
      final aTime = (a['updated_at'] as int?) ?? 0;
      return bTime.compareTo(aTime);
    });

    return threads;
  }

  Future<Map<String, dynamic>> createThread() async {
    final threads = await _readThreads();
    final now = DateTime.now().millisecondsSinceEpoch;
    final threadId = 'thread_${now}_${Random().nextInt(9999)}';
    final sessionId = 'session_${now}_${Random().nextInt(9999)}';

    final thread = <String, dynamic>{
      'id': threadId,
      'session_id': sessionId,
      'title': 'New chat',
      'created_at': now,
      'updated_at': now,
      'messages': <Map<String, dynamic>>[],
      'selected_level': 'N5',
      'is_jft': false,
      'quiz_total': 0,
      'quiz_correct': 0,
    };

    threads.add(thread);
    await _writeThreads(threads);
    return thread;
  }

  Future<void> saveThread({
    required String threadId,
    required String sessionId,
    required String title,
    required List<Map<String, dynamic>> messages,
    required String selectedLevel,
    required bool isJft,
    int quizTotal = 0,
    int quizCorrect = 0,
  }) async {
    final threads = await _readThreads();
    final existingIndex = threads.indexWhere((thread) => thread['id'] == threadId);
    final existing = existingIndex >= 0
        ? Map<String, dynamic>.from(threads[existingIndex])
        : <String, dynamic>{};

    final payload = <String, dynamic>{
      'id': threadId,
      'session_id': sessionId,
      'title': title,
      'created_at': existing['created_at'] ?? DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'messages': messages,
      'selected_level': selectedLevel,
      'is_jft': isJft,
      'quiz_total': quizTotal,
      'quiz_correct': quizCorrect,
    };

    if (existingIndex >= 0) {
      threads[existingIndex] = payload;
    } else {
      threads.add(payload);
    }

    await _writeThreads(threads);
  }

  Future<void> deleteThread(String threadId) async {
    final threads = await _readThreads();
    threads.removeWhere((thread) => thread['id']?.toString() == threadId);
    await _writeThreads(threads);
  }

  Future<Map<String, int>> getDashboardStats() async {
    final threads = await getThreads();

    var totalMessages = 0;
    var quizTotal = 0;
    var quizCorrect = 0;

    for (final thread in threads) {
      final messages = (thread['messages'] as List? ?? const []);
      totalMessages += messages.whereType<Map>().where((message) {
        return message['role']?.toString() == 'user';
      }).length;

      quizTotal += (thread['quiz_total'] as int?) ?? 0;
      quizCorrect += (thread['quiz_correct'] as int?) ?? 0;
    }

    final accuracy = quizTotal == 0 ? 0 : ((quizCorrect / quizTotal) * 100).round();

    return {
      'messages': totalMessages,
      'quiz_total': quizTotal,
      'quiz_correct': quizCorrect,
      'accuracy': accuracy,
    };
  }

  Future<Map<String, dynamic>> getProfileStats() async {
    final threads = await getThreads();
    final dashboardStats = await getDashboardStats();

    return {
      'chat_count': threads.length,
      'quiz_total': dashboardStats['quiz_total'] ?? 0,
      'accuracy': dashboardStats['accuracy'] ?? 0,
      'current_level': threads.isNotEmpty
          ? (threads.first['selected_level']?.toString() ?? 'N5')
          : 'N5',
    };
  }
}
