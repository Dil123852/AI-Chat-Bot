import 'package:flutter/material.dart';

import '../services/ai_service.dart';
import '../services/chat_history_service.dart';

class ChatScreen extends StatefulWidget {
  final bool startInQuizMode;
  final String? homeLevel;
  final bool? homeIsJft;

  const ChatScreen({
    super.key,
    this.startInQuizMode = false,
    this.homeLevel,
    this.homeIsJft,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _messageFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  late AiService _aiService;

  bool _isLoading = false;
  bool _isLoadingHistory = true;
  String _selectedLevel = 'N5';
  bool _isJft = false;
  String _threadTitle = 'New chat';

  String? _activeThreadId;
  List<Map<String, dynamic>> _threads = [];

  bool _isQuizMode = false;
  bool _isLoadingQuiz = false;
  Map<String, dynamic>? _currentQuestion;
  String? _answeredOption;
  Map<String, dynamic>? _answerResult;
  int _quizScore = 0;
  int _quizTotal = 0;

  final List<Map<String, dynamic>> _messages = [];

  @override
  void initState() {
    super.initState();
    _initializeHistory();
  }

  @override
  void dispose() {
    _controller.dispose();
    _messageFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildWelcomeMessage() {
    return {
      'role': 'bot',
      'answer':
          'こんにちは！私はあなたの日本語の先生です！\nI am your Japanese Sensei. Ask me anything! 🎌',
      'furigana': '',
      'romaji': '',
      'jlpt_level': '',
      'example_jp': '',
      'example_en': '',
      'extra_examples': [],
      'grammar_note': '',
      'correction': '',
      'encouragement': '',
      'follow_up':
          'What would you like to study today? Vocabulary, grammar, or kanji?',
      'stroke_hint': '',
      'from_notes': false,
    };
  }

  Future<void> _initializeHistory() async {
    final threads = await ChatHistoryService.instance.getThreads();
    if (!mounted) return;

    if (threads.isEmpty) {
      final newThread = await ChatHistoryService.instance.createThread();
      _applyThread(newThread);
      _applyHomePreferencesIfProvided();
      _messages.add(_buildWelcomeMessage());
      await _persistActiveThread();
    } else {
      _applyThread(threads.first);
      if (_messages.isEmpty) {
        _messages.add(_buildWelcomeMessage());
        await _persistActiveThread();
      }
    }

    final refreshed = await ChatHistoryService.instance.getThreads();
    if (!mounted) return;

    setState(() {
      _threads = refreshed;
      _isLoadingHistory = false;
      _isQuizMode = widget.startInQuizMode;
    });

    if (_isQuizMode) {
      await _loadNextQuestion(resetResult: false);
    }
  }

  void _applyHomePreferencesIfProvided() {
    if (widget.homeLevel != null) {
      _selectedLevel = widget.homeLevel!;
      _aiService.setJlptLevel(_selectedLevel);
    }
    if (widget.homeIsJft != null) {
      _isJft = widget.homeIsJft!;
      _aiService.setJftMode(_isJft);
    }
  }

  void _applyThread(Map<String, dynamic> thread) {
    _activeThreadId = thread['id']?.toString();
    _threadTitle = (thread['title']?.toString().trim().isNotEmpty ?? false)
        ? thread['title'].toString().trim()
        : 'New chat';
    _selectedLevel = thread['selected_level']?.toString() ?? 'N5';
    _isJft = thread['is_jft'] == true;
    _quizTotal = (thread['quiz_total'] as int?) ?? 0;
    _quizScore = (thread['quiz_correct'] as int?) ?? 0;

    _aiService = AiService(sessionId: thread['session_id']?.toString());
    _aiService.setJlptLevel(_selectedLevel);
    _aiService.setJftMode(_isJft);

    _messages
      ..clear()
      ..addAll(
        (thread['messages'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e)),
      );

    // Keep welcome as a pre-chat intro only. Remove it once real chat exists.
    if (_messages.length > 1 && _isWelcomeMessage(_messages.first)) {
      _messages.removeAt(0);
    }
  }

  Future<void> _startNewChat() async {
    final thread = await ChatHistoryService.instance.createThread();
    if (!mounted) return;

    setState(() {
      _applyThread(thread);
      _threadTitle = 'New chat';
      _applyHomePreferencesIfProvided();
      _messages.add(_buildWelcomeMessage());
      _isQuizMode = false;
      _currentQuestion = null;
      _answeredOption = null;
      _answerResult = null;
    });

    await _persistActiveThread();
    await _refreshThreads();

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openThread(Map<String, dynamic> thread) async {
    if (!mounted) return;
    setState(() {
      _applyThread(thread);
      _isLoading = false;
      _isQuizMode = false;
      _currentQuestion = null;
      _answeredOption = null;
      _answerResult = null;
    });

    _scrollToBottom();
    Navigator.of(context).pop();
  }

  Future<void> _deleteThread(String threadId) async {
    await ChatHistoryService.instance.deleteThread(threadId);
    await _refreshThreads();

    if (_activeThreadId == threadId) {
      await _startNewChat();
    }
  }

  Future<void> _refreshThreads() async {
    final refreshed = await ChatHistoryService.instance.getThreads();
    if (!mounted) return;
    setState(() => _threads = refreshed);
  }

  String _deriveTitle(List<Map<String, dynamic>> messages) {
    final firstUser = messages.firstWhere(
      (m) =>
          m['role'] == 'user' &&
          (m['answer']?.toString().trim().isNotEmpty ?? false),
      orElse: () => const {'answer': 'New chat'},
    );
    final raw = firstUser['answer']?.toString().trim() ?? 'New chat';
    if (raw.length <= 45) return raw;
    return '${raw.substring(0, 45)}...';
  }

  Future<void> _persistActiveThread() async {
    final threadId = _activeThreadId;
    if (threadId == null) return;

    final effectiveTitle = _threadTitle.trim().isNotEmpty
        ? _threadTitle.trim()
        : _deriveTitle(_messages);

    await ChatHistoryService.instance.saveThread(
      threadId: threadId,
      sessionId: _aiService.sessionId,
      title: effectiveTitle,
      messages: List<Map<String, dynamic>>.from(_messages),
      selectedLevel: _selectedLevel,
      isJft: _isJft,
      quizTotal: _quizTotal,
      quizCorrect: _quizScore,
    );
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _isLoading || _isLoadingHistory) return;

    setState(() {
      if (_hasOnlyWelcomeMessage) {
        _messages.clear();
      }
      _messages.add({'role': 'user', 'answer': text});
      _isLoading = true;
      _controller.clear();
    });

    await _persistActiveThread();
    await _refreshThreads();
    _scrollToBottom();

    final response = await _aiService.sendMessage(text);
    response['role'] = 'bot';

    setState(() {
      _messages.add(response);
      _isLoading = false;
    });

    await _generateAiTitleIfNeeded(text);

    await _persistActiveThread();
    await _refreshThreads();
    _scrollToBottom();
  }

  Future<void> _generateAiTitleIfNeeded(String sentMessage) async {
    final isDefaultTitle = _threadTitle.trim().isEmpty || _threadTitle == 'New chat';
    if (!isDefaultTitle) return;

    final userMessageCount = _messages.where((m) => m['role'] == 'user').length;
    if (userMessageCount != 1) return;

    final aiTitle = await _aiService.generateChatTitle(
      firstMessage: sentMessage,
      jlptLevel: _selectedLevel,
      isJft: _isJft,
    );

    if (!mounted) return;

    final cleaned = aiTitle.trim();
    if (cleaned.isNotEmpty) {
      setState(() {
        _threadTitle = cleaned;
      });
    }
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 250), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _loadNextQuestion({bool resetResult = true}) async {
    setState(() {
      _isLoadingQuiz = true;
      _currentQuestion = null;
      _answeredOption = null;
      if (resetResult) _answerResult = null;
    });

    final question = await _aiService.getNextQuizQuestion(jlptLevel: _selectedLevel);

    setState(() {
      _currentQuestion = question;
      _isLoadingQuiz = false;
    });

    _scrollToBottom();
  }

  Future<void> _submitAnswer(String option) async {
    if (_currentQuestion == null || _answeredOption != null) return;

    setState(() => _answeredOption = option);

    final options = Map<String, dynamic>.from(_currentQuestion!['options'] as Map);

    final result = await _aiService.submitQuizAnswer(
      question: _currentQuestion!['question'],
      options: options,
      correct: _currentQuestion!['correct'],
      studentAnswer: option,
      jlptLevel: _selectedLevel,
    );

    setState(() {
      _answerResult = result;
      _quizTotal++;
      if (result['is_correct'] == true) _quizScore++;
    });

    await _persistActiveThread();
    await _refreshThreads();
    _scrollToBottom();
  }

  Future<void> _changeMode(bool toQuiz) async {
    if (_isQuizMode == toQuiz) return;

    setState(() {
      _isQuizMode = toQuiz;
      _currentQuestion = null;
      _answeredOption = null;
      _answerResult = null;
    });

    if (toQuiz) {
      await _loadNextQuestion();
    }
  }

  Future<void> _onLevelChange(String level) async {
    setState(() => _selectedLevel = level);
    _aiService.setJlptLevel(level);
    await _persistActiveThread();
    await _refreshThreads();

    if (_isQuizMode) {
      await _loadNextQuestion();
    }
  }

  Future<void> _onJftChanged(bool value) async {
    setState(() => _isJft = value);
    _aiService.setJftMode(value);
    await _persistActiveThread();
    await _refreshThreads();
  }

  bool get _showScreenshotEmptyState {
    if (_isLoading || _isLoadingHistory) return false;
    if (_messages.isEmpty) return true;
    if (_hasOnlyWelcomeMessage) return true;
    return false;
  }

  bool get _hasOnlyWelcomeMessage {
    return _messages.length == 1 && _isWelcomeMessage(_messages.first);
  }

  bool _isWelcomeMessage(Map<String, dynamic> message) {
    if (message['role'] != 'bot') return false;
    final answer = message['answer']?.toString() ?? '';
    return answer.contains('Japanese Sensei') || answer.contains('私はあなたの日本語の先生です');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: _buildHistoryDrawer(),
      backgroundColor: const Color(0xFFF3F3F3),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: const Color(0xFFF3F3F3),
        centerTitle: true,
        title: const Text(
          'NIHONGO AI',
          style: TextStyle(
            color: Color(0xFF131313),
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
        leading: Builder(
          builder: (drawerContext) => IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu, color: Color(0xFF111111), size: 24),
            onPressed: () => Scaffold.of(drawerContext).openDrawer(),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'New chat',
            icon: const Icon(Icons.edit_square, color: Color(0xFF111111), size: 23),
            onPressed: _startNewChat,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isLoadingHistory)
            const LinearProgressIndicator(
              minHeight: 2,
              color: Color(0xFFCC0000),
              backgroundColor: Color(0xFFFFE0E0),
            ),
          Offstage(offstage: true, child: _buildControlPanel()),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: _isQuizMode ? _buildQuizMode() : _buildChatMode(),
            ),
          ),
          if (!_isQuizMode) _buildInputComposer(),
        ],
      ),
    );
  }

  Widget _buildControlPanel() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFECDCDC)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                'Study Level',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF7A4040),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3EF),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Text('JFT', style: TextStyle(fontSize: 11, color: Color(0xFF7A4040))),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 34,
                      child: Switch.adaptive(
                        value: _isJft,
                        activeColor: const Color(0xFFCC0000),
                        onChanged: _onJftChanged,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['N5', 'N4', 'N3', 'N2', 'N1'].map((level) {
                final selected = _selectedLevel == level;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => _onLevelChange(level),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFFCC0000) : const Color(0xFFFFF4F4),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: selected ? const Color(0xFFCC0000) : const Color(0xFFFFD3D3),
                        ),
                      ),
                      child: Text(
                        level,
                        style: TextStyle(
                          color: selected ? Colors.white : const Color(0xFF8A4A4A),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _buildModeButton('Chat', !_isQuizMode, () => _changeMode(false))),
              const SizedBox(width: 8),
              Expanded(child: _buildModeButton('Quiz', _isQuizMode, () => _changeMode(true))),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFCC0000),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$_quizScore/$_quizTotal',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModeButton(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2D2A2A) : const Color(0xFFF2ECEC),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : const Color(0xFF6A5555),
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInputComposer() {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(12, 10, 12, bottomInset > 0 ? 10 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => _messageFocusNode.requestFocus(),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF8F8F8),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFE2E2E2)),
                ),
                child: TextField(
                  controller: _controller,
                  focusNode: _messageFocusNode,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: 'Message',
                    hintStyle: TextStyle(
                      fontSize: 15,
                      color: Color(0xFF9B9B9B),
                      fontWeight: FontWeight.w400,
                    ),
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Material(
            color: const Color(0xFFCC0000),
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: _sendMessage,
              child: const SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                  Icons.arrow_upward_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryDrawer() {
    return Drawer(
      backgroundColor: const Color(0xFFF3F3F3),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Chat History',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1F1F1F),
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _startNewChat,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFCC0000),
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(fontWeight: FontWeight.w700),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('New'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _threads.isEmpty
                  ? const Center(
                      child: Text(
                        'No saved chats yet',
                        style: TextStyle(color: Color(0xFF666666)),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                      itemCount: _threads.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final thread = _threads[index];
                        final threadId = thread['id']?.toString() ?? '';
                        final selected = threadId == _activeThreadId;
                        final updatedAt = DateTime.fromMillisecondsSinceEpoch(
                          (thread['updated_at'] as int?) ?? 0,
                        );
                        final level = thread['selected_level']?.toString() ?? 'N5';

                        final title = thread['title']?.toString().trim().isNotEmpty == true
                            ? thread['title'].toString().trim()
                            : 'New chat';

                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _openThread(thread),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: selected ? const Color(0xFFFFF1F1) : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: selected ? const Color(0xFFCC0000) : const Color(0xFFFFD7D7),
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x0D000000),
                                    blurRadius: 6,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFFFCDCD)),
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(9),
                                      child: Image.asset('assets/images/logo1.png', fit: BoxFit.cover),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF212121),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '$level • ${updatedAt.year}-${updatedAt.month.toString().padLeft(2, '0')}-${updatedAt.day.toString().padLeft(2, '0')}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF6F6F6F),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF999999)),
                                    onPressed: () => _deleteThread(threadId),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatMode() {
    if (_showScreenshotEmptyState) {
      return Padding(
        key: const ValueKey('chat-intro-mode'),
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
        child: Column(
          children: [
            const Spacer(),
            Center(
              child: Image.asset(
                'assets/images/logo1.png',
                width: 70,
                height: 70,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 18),
            _buildIntroWelcomeCard(_buildWelcomeMessage()),
            const SizedBox(height: 6),
          ],
        ),
      );
    }

    return ListView.builder(
      key: const ValueKey('chat-mode'),
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: _messages.length + (_isLoading ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _messages.length) return _buildTypingIndicator();
        final message = _messages[index];
        final isUser = message['role'] == 'user';
        return isUser ? _buildUserBubble(message['answer']) : _buildBotCard(message);
      },
    );
  }

  Widget _buildIntroWelcomeCard(Map<String, dynamic> message) {
    final answer = message['answer']?.toString() ?? '';
    final followUp = message['follow_up']?.toString() ?? '';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(6),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
        border: Border.all(color: const Color(0xFFFFCDCD)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            answer,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF222222),
              height: 1.55,
            ),
          ),
          if (followUp.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FFF4),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFB2DFDB)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('🎯 ', style: TextStyle(fontSize: 13)),
                  Expanded(
                    child: Text(
                      followUp,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF1B6B4A),
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuizMode() {
    return SingleChildScrollView(
      key: const ValueKey('quiz-mode'),
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFCA3E3E), Color(0xFF8E1E1E)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Text(
                  'Practice Quiz',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Text(
                  'Score $_quizScore / $_quizTotal',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_isLoadingQuiz)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: [
                    CircularProgressIndicator(color: Color(0xFFCC0000)),
                    SizedBox(height: 12),
                    Text(
                      'Generating a new question...',
                      style: TextStyle(fontSize: 13, color: Color(0xFF666666)),
                    ),
                  ],
                ),
              ),
            ),
          if (_currentQuestion != null && !_isLoadingQuiz) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFFD7D7)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x11000000),
                    blurRadius: 8,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEEEE),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_currentQuestion!['jlpt_level'] ?? _selectedLevel} · ${_currentQuestion!['grammar_point'] ?? ''}',
                      style: const TextStyle(
                        color: Color(0xFF8C2C2C),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _currentQuestion!['question'] ?? '',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF252525),
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...['A', 'B', 'C', 'D'].map((option) => _buildOptionButton(option)),
                ],
              ),
            ),
            if (_answerResult != null) ...[
              const SizedBox(height: 12),
              _buildAnswerResultCard(),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildOptionButton(String option) {
    final options = Map<String, dynamic>.from(_currentQuestion!['options'] as Map);
    final optionText = options[option]?.toString() ?? '';
    final correct = _currentQuestion!['correct']?.toString() ?? '';
    final isAnswered = _answeredOption != null;
    final isThisSelected = _answeredOption == option;
    final isCorrectOption = option == correct;

    Color bgColor = Colors.white;
    Color borderColor = const Color(0xFFE1E1E1);
    Color textColor = const Color(0xFF333333);

    if (isAnswered) {
      if (isCorrectOption) {
        bgColor = const Color(0xFFE8F5E9);
        borderColor = const Color(0xFF4CAF50);
        textColor = const Color(0xFF2E7D32);
      } else if (isThisSelected) {
        bgColor = const Color(0xFFFFEBEE);
        borderColor = const Color(0xFFCC0000);
        textColor = const Color(0xFFCC0000);
      }
    }

    return GestureDetector(
      onTap: isAnswered ? null : () => _submitAnswer(option),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: isAnswered && isCorrectOption
                    ? const Color(0xFF4CAF50)
                    : isAnswered && isThisSelected
                        ? const Color(0xFFCC0000)
                        : const Color(0xFFF0F0F0),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  option,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isAnswered && (isCorrectOption || isThisSelected)
                        ? Colors.white
                        : const Color(0xFF666666),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                optionText,
                style: TextStyle(fontSize: 13, color: textColor, height: 1.4),
              ),
            ),
            if (isAnswered && isCorrectOption)
              const Icon(Icons.check_circle, color: Color(0xFF4CAF50), size: 18),
            if (isAnswered && isThisSelected && !isCorrectOption)
              const Icon(Icons.cancel, color: Color(0xFFCC0000), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildAnswerResultCard() {
    final isCorrect = _answerResult!['is_correct'] == true;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isCorrect ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isCorrect ? const Color(0xFF4CAF50) : const Color(0xFFCC0000)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isCorrect
                ? 'Correct! ${_answerResult!['result_message'] ?? ''}'
                : 'Not quite. ${_answerResult!['result_message'] ?? ''}',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isCorrect ? const Color(0xFF2E7D32) : const Color(0xFFCC0000),
            ),
          ),
          if ((_answerResult!['explanation'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              _answerResult!['explanation'].toString(),
              style: const TextStyle(fontSize: 12, color: Color(0xFF444444), height: 1.5),
            ),
          ],
          if ((_answerResult!['encouragement'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              _answerResult!['encouragement'].toString(),
              style: const TextStyle(fontSize: 12, color: Color(0xFF666666), fontStyle: FontStyle.italic),
            ),
          ],
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () => _loadNextQuestion(),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFCC0000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Text(
                  'Next Question',
                  style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserBubble(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFCC0000),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(14),
                topRight: Radius.circular(6),
                bottomLeft: Radius.circular(14),
                bottomRight: Radius.circular(14),
              ),
            ),
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: Colors.white, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBotCard(Map<String, dynamic> message) {
    final answerText = message['answer']?.toString() ?? '';
    final hasStructuredAnswer =
        answerText.contains('### ') || answerText.contains('📚 Key Phrase for Today') || answerText.contains('---');

    final hasWordData = !hasStructuredAnswer && message['furigana'] != null && message['furigana'].toString().isNotEmpty;
    final fromNotes = message['from_notes'] == true;
    final correction = message['correction']?.toString() ?? '';
    final grammarNote = message['grammar_note']?.toString() ?? '';
    final encouragement = message['encouragement']?.toString() ?? '';
    final followUp = message['follow_up']?.toString() ?? '';
    final strokeHint = message['stroke_hint']?.toString() ?? '';
    final extraExamples = message['extra_examples'] as List? ?? [];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildBotAvatar(),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(6),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(14),
                  bottomRight: Radius.circular(14),
                ),
                border: Border.all(color: const Color(0xFFFFCDCD)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0D000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!hasStructuredAnswer && encouragement.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFFFE082)),
                      ),
                      child: Text(
                        encouragement,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF8B6914)),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!hasStructuredAnswer && correction.isNotEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3F3),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFFCDCD)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('✏️ ', style: TextStyle(fontSize: 13)),
                          Expanded(
                            child: Text(
                              correction,
                              style: const TextStyle(fontSize: 12, color: Color(0xFFCC0000), height: 1.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (hasWordData) ...[
                    Center(
                      child: Column(
                        children: [
                          Text(
                            message['furigana'],
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFFCC0000),
                              letterSpacing: 4,
                            ),
                          ),
                          Text(
                            message['example_jp'].toString().split('。')[0],
                            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w500),
                          ),
                          Text(
                            '${message['romaji']} · ${message['jlpt_level']}',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Color(0xFFFAE0E0)),
                  ],
                  ..._buildFormattedAnswer(answerText),
                  if (!hasStructuredAnswer && strokeHint.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Text('🖊️ ', style: TextStyle(fontSize: 12)),
                        Expanded(
                          child: Text(
                            strokeHint,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF666666),
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (!hasStructuredAnswer && grammarNote.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F4FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFBBCCFF)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Grammar note',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF3355AA),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            grammarNote,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF334499), height: 1.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!hasStructuredAnswer && message['example_jp'].toString().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9F9F9),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFEEEEEE)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Examples',
                            style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            message['example_jp'],
                            style: const TextStyle(fontSize: 13, color: Color(0xFF222222)),
                          ),
                          Text(
                            message['example_en'],
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          if (extraExamples.isNotEmpty) ...[
                            const Divider(height: 12),
                            ...extraExamples.map((ex) {
                              final exMap = ex as Map<String, dynamic>;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      exMap['jp']?.toString() ?? '',
                                      style: const TextStyle(fontSize: 12, color: Color(0xFF333333)),
                                    ),
                                    Text(
                                      exMap['en']?.toString() ?? '',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if (!hasStructuredAnswer && followUp.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FFF4),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFB2DFDB)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('🎯 ', style: TextStyle(fontSize: 13)),
                          Expanded(
                            child: Text(
                              followUp,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF1B6B4A),
                                height: 1.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!hasStructuredAnswer && fromNotes) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF0F0),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFFFCDCD)),
                      ),
                      child: const Text(
                        'From your study notes',
                        style: TextStyle(fontSize: 10, color: Color(0xFFCC0000)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFormattedAnswer(String text) {
    if (text.trim().isEmpty) {
      return const [
        Text(
          '',
          style: TextStyle(fontSize: 13, color: Color(0xFF222222), height: 1.5),
        ),
      ];
    }

    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final widgets = <Widget>[];

    const bodyStyle = TextStyle(fontSize: 13, color: Color(0xFF222222), height: 1.55);
    const sectionStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      color: Color(0xFF1F1F1F),
      height: 1.35,
    );
    const labelStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: Color(0xFF3A3A3A),
      height: 1.5,
    );
    const boldBodyStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: Color(0xFF222222),
      height: 1.55,
    );

    var previousWasDivider = false;

    for (final raw in lines) {
      final line = raw.trimRight();
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        widgets.add(const SizedBox(height: 8));
        previousWasDivider = false;
        continue;
      }

      final isDivider = trimmed == '---' || trimmed == '___' || trimmed == '***';
      if (isDivider) {
        widgets.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1, color: Color(0xFFE8E8E8)),
          ),
        );
        previousWasDivider = true;
        continue;
      }

      var headingText = trimmed;
      if (trimmed.startsWith('### ')) {
        headingText = trimmed.substring(4).trim();
      } else if (trimmed.startsWith('## ')) {
        headingText = trimmed.substring(3).trim();
      } else if (trimmed.startsWith('# ')) {
        headingText = trimmed.substring(2).trim();
      }

      final isHeading =
          headingText != trimmed ||
          headingText.startsWith('📚') ||
          headingText.startsWith('✨') ||
          headingText.startsWith('⚡') ||
          headingText.startsWith('📝') ||
          headingText.startsWith('💪') ||
          headingText.startsWith('🤖') ||
          headingText.startsWith('🎯');

      if (isHeading) {
        if (widgets.isNotEmpty && !previousWasDivider) {
          widgets.add(
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Divider(height: 1, color: Color(0xFFEDEDED)),
            ),
          );
        }
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: Text(headingText, style: sectionStyle),
          ),
        );
        previousWasDivider = false;
        continue;
      }

      final isBullet = trimmed.startsWith('* ') || trimmed.startsWith('- ');
      if (isBullet) {
        final bulletText = trimmed.substring(2).trim();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Text('• ', style: bodyStyle),
                ),
                Expanded(
                  child: _inlineStyledText(
                    bulletText,
                    baseStyle: bodyStyle,
                    boldStyle: boldBodyStyle,
                  ),
                ),
              ],
            ),
          ),
        );
        previousWasDivider = false;
        continue;
      }

      final isLabelLine = trimmed.startsWith('👉') || trimmed.startsWith('🧠') || trimmed.startsWith('✅');

      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _inlineStyledText(
            trimmed,
            baseStyle: isLabelLine ? labelStyle : bodyStyle,
            boldStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF222222),
              height: 1.55,
            ),
          ),
        ),
      );
      previousWasDivider = false;
    }

    return widgets;
  }

  Widget _inlineStyledText(
    String text, {
    required TextStyle baseStyle,
    required TextStyle boldStyle,
  }) {
    if (!text.contains('**')) {
      return Text(text, style: baseStyle);
    }

    final spans = <TextSpan>[];
    var index = 0;
    var bold = false;

    while (index < text.length) {
      final marker = text.indexOf('**', index);
      if (marker == -1) {
        final tail = text.substring(index);
        if (tail.isNotEmpty) {
          spans.add(TextSpan(text: tail, style: bold ? boldStyle : baseStyle));
        }
        break;
      }

      if (marker > index) {
        spans.add(
          TextSpan(
            text: text.substring(index, marker),
            style: bold ? boldStyle : baseStyle,
          ),
        );
      }

      bold = !bold;
      index = marker + 2;
    }

    return RichText(text: TextSpan(children: spans));
  }

  Widget _buildTypingIndicator() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          _buildBotAvatar(),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFFCDCD)),
            ),
            child: const Row(
              children: [
                _DotIndicator(delay: 0),
                SizedBox(width: 4),
                _DotIndicator(delay: 200),
                SizedBox(width: 4),
                _DotIndicator(delay: 400),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBotAvatar() {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFFCDCD)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset('assets/images/logo1.png', fit: BoxFit.cover),
      ),
    );
  }
}

class _DotIndicator extends StatefulWidget {
  final int delay;
  const _DotIndicator({required this.delay});

  @override
  State<_DotIndicator> createState() => _DotIndicatorState();
}

class _DotIndicatorState extends State<_DotIndicator> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _animation = Tween(begin: 0.3, end: 1.0).animate(_controller);
    Future.delayed(Duration(milliseconds: widget.delay), () {
      if (mounted) _controller.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(
          color: Color(0xFFCC0000),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
