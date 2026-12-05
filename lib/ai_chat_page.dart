import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat_actions.dart';
import 'chat_store.dart';
import 'groq_service.dart';
import 'memory_page.dart';
import 'memory_store.dart';
import 'reminder_service.dart';
import 'sync_service.dart';
import 'task.dart';
import 'task_store.dart';
import 'auth_service.dart';

// ---------------------------------------------------------------------------
// Colour tokens (match the rest of the app)
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Strips common markdown syntax the AI may emit so it never shows raw symbols.
// No package needed — a few RegExp replacements cover the common cases.
// ---------------------------------------------------------------------------
String _stripMarkdown(String text) {
  var cleaned = text
      // Remove heading markers (# ## ### at line start)
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      // Remove bold/italic: ***text***, **text**, *text*, ___text___, __text__, _text_
      // Remove blockquote markers (> at line start)
      .replaceAll(RegExp(r'^>\s+', multiLine: true), '')
      // Remove horizontal rules
      .replaceAll(RegExp(r'^[-*_]{3,}\s*$', multiLine: true), '')
      // Clean up any remaining isolated * or _ not part of words
      .replaceAll(RegExp(r'(?<!\w)\*+(?!\w)'), '')
      .replaceAll(RegExp(r'(?<!\w)_+(?!\w)'), '');

  cleaned = cleaned
      .replaceAllMapped(
        RegExp(r'\*{1,3}([^*\n]+)\*{1,3}'),
        (match) => match.group(1)!,
      )
      .replaceAllMapped(
        RegExp(r'_{1,3}([^_\n]+)_{1,3}'),
        (match) => match.group(1)!,
      )
      .replaceAllMapped(RegExp(r'`([^`\n]+)`'), (match) => match.group(1)!)
      .replaceAllMapped(RegExp(r'~~([^~\n]+)~~'), (match) => match.group(1)!);

  // Some providers leaked RegExp-style $1 output in plain-text replies.
  cleaned = cleaned.replaceAll(RegExp(r'(?<![\w$])\$1(?![\w$])'), '');
  return cleaned.replaceAll(RegExp(r'[ \t]+\n'), '\n').trim();
}

String _stripLiveSpecialBlocks(String reply) {
  var visible = reply
      .replaceAll(
        RegExp(r'<<TASKS_JSON>>.*?<<END_TASKS_JSON>>', dotAll: true),
        '',
      )
      .replaceAll(RegExp(r'<<MEMORY>>.*?<<END_MEMORY>>', dotAll: true), '')
      .replaceAll(RegExp(r'<<FORGET>>.*?<<END_FORGET>>', dotAll: true), '')
      .replaceAll(
        RegExp(r'<<ACTIONS_JSON>>.*?<<END_ACTIONS_JSON>>', dotAll: true),
        '',
      )
      .trim();
  const markers = <String>[
    '<<TASKS_JSON>>',
    '<<END_TASKS_JSON>>',
    '<<MEMORY>>',
    '<<END_MEMORY>>',
    '<<FORGET>>',
    '<<END_FORGET>>',
    '<<ACTIONS_JSON>>',
    '<<END_ACTIONS_JSON>>',
  ];

  var earliest = visible.length;
  for (final marker in markers) {
    final index = visible.indexOf(marker);
    if (index >= 0 && index < earliest) earliest = index;
  }
  if (earliest < visible.length) {
    visible = visible.substring(0, earliest).trim();
  }

  final suffixStart = visible.lastIndexOf('<<');
  if (suffixStart >= 0) {
    final suffix = visible.substring(suffixStart);
    if (markers.any((marker) => marker.startsWith(suffix))) {
      visible = visible.substring(0, suffixStart).trim();
    }
  }
  return visible;
}

const _teal = Color(0xFF4CAF9E);
const _ink = Color(0xFF253533);
const _muted = Color(0xFF82908D);
const _paper = Color(0xFFF5F8F7);
String _chatText(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

Widget buildChatMessageScrollView({
  required ScrollController controller,
  required List<ChatMessage> messages,
  required bool sending,
  required String thinking,
  required String answer,
  required bool arabic,
  required Widget empty,
  int? thinkingDurationSeconds,
}) => ListView.builder(
  controller: controller,
  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  itemCount: messages.isEmpty ? 1 : messages.length + (sending ? 1 : 0),
  itemBuilder: (context, index) {
    if (messages.isEmpty && !sending) return empty;
    if (index == messages.length || (messages.isEmpty && sending)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (thinking.isEmpty && answer.isEmpty) const _TypingIndicator(),
          if (thinking.isNotEmpty)
            _ThoughtDisclosure(
              key: const ValueKey('live-thinking'),
              content: thinking,
              arabic: arabic,
              durationSeconds: thinkingDurationSeconds,
              initialExpanded: true,
            ),
          if (answer.isNotEmpty) _StreamingAnswer(content: answer),
        ],
      );
    }
    final message = messages[index];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _MessageBubble(message: message, arabic: arabic),
    );
  },
);

// ---------------------------------------------------------------------------
// System prompt is managed on the MILOS Rust server.

// ---------------------------------------------------------------------------
// AiChatPage – entry point
// ---------------------------------------------------------------------------
class AiChatPage extends StatefulWidget {
  /// [addTasksCallback] is called when the user approves AI-generated tasks.
  const AiChatPage({
    super.key,
    required this.arabic,
    required this.addTasksCallback,
    this.initialPrompt,
    this.autoSend = false,
  });
  final bool arabic;
  final Future<void> Function(List<Task> tasks) addTasksCallback;
  final String? initialPrompt;
  final bool autoSend;

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  final _store = ChatStore();
  final List<ChatSession> _sessions = [];
  List<AiModelInfo> _models = AiModelStore.fallbackModels;
  String _defaultModel = defaultGroqModel;
  ChatSession? _active;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = await AiModelStore.loadCached();
    _models = cached.models;
    _defaultModel = cached.defaultModel;

    List<ChatSession> sessions = [];
    try {
      sessions = await _store.loadSessions().timeout(
        const Duration(seconds: 5),
      );
      final validIds = _models.map((m) => m.id).toSet();
      for (final session in sessions) {
        if (!validIds.contains(session.model)) {
          session.model = _defaultModel;
        }
      }
    } catch (_) {
      // A storage failure must not block access to the chat screen.
    }
    if (widget.initialPrompt != null) {
      final session = ChatSession(
        id: _store.nextId(sessions),
        title: widget.arabic ? 'تحليل التقدم' : 'Progress Analysis',
        model: _defaultModel,
        createdAt: DateTime.now(),
        messages: [],
      );
      sessions.insert(0, session);
      try {
        await _store.saveSessions(sessions);
      } catch (_) {}
      _active = session;
    }
    if (!mounted) return;
    setState(() {
      _sessions
        ..clear()
        ..addAll(sessions);
      _loading = false;
    });

    // Check server in background; only writes to storage if version changed.
    unawaited(_syncModelsFromServer());
  }

  Future<void> _syncModelsFromServer() async {
    final latest = await AiModelStore.syncModels();
    if (!mounted) return;
    final syncErr = AiModelStore.lastSyncError;
    if (syncErr != null && syncErr.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _chatText(
              widget.arabic,
              'Model sync failed: $syncErr',
              'فشلت مزامنة النماذج: $syncErr',
            ),
          ),
        ),
      );
    }
    final validIds = latest.models.map((m) => m.id).toSet();
    bool sessionUpdated = false;
    for (final s in _sessions) {
      if (!validIds.contains(s.model)) {
        s.model = latest.defaultModel;
        sessionUpdated = true;
      }
    }
    if (sessionUpdated) {
      unawaited(_store.saveSessions(_sessions));
    }
    setState(() {
      _models = latest.models;
      _defaultModel = latest.defaultModel;
    });
  }

  Future<void> _newChat() async {
    final session = ChatSession(
      id: _store.nextId(_sessions),
      title: 'New chat',
      model: _defaultModel,
      createdAt: DateTime.now(),
      messages: [],
    );
    _sessions.insert(0, session);
    await _store.saveSessions(_sessions);
    if (mounted) setState(() => _active = session);
  }

  Future<void> _openMemory() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => MemoryPage(arabic: widget.arabic)),
  );

  Future<void> _deleteSession(ChatSession session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_chatText(widget.arabic, 'Delete chat?', 'حذف المحادثة؟')),
        content: Text(
          _chatText(
            widget.arabic,
            'Delete "${session.title}"?',
            'هل تريد حذف "${session.title}"؟',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_chatText(widget.arabic, 'Cancel', 'إلغاء')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              _chatText(widget.arabic, 'Delete', 'حذف'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_active?.id == session.id) setState(() => _active = null);
    await _store.deleteSession(_sessions, session.id);
    if (mounted) setState(() {});
  }

  Future<void> _onMessageAdded(ChatSession session) async {
    // Auto-update title from first user message.
    if (session.messages.length == 1 && session.messages.first.role == 'user') {
      final firstMsg = session.messages.first.content;
      session.title = firstMsg.length > 40
          ? '${firstMsg.substring(0, 37)}...'
          : firstMsg;
    }
    await _store.saveSessions(_sessions);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Milos',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        leading: _active != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: _ink),
                onPressed: () => setState(() => _active = null),
              )
            : IconButton(
                icon: const Icon(Icons.close_rounded, color: _ink),
                onPressed: () => Navigator.of(context).pop(),
              ),
        actions: [
          IconButton(
            icon: const Icon(Icons.psychology_outlined, color: _muted),
            tooltip: _chatText(widget.arabic, 'Memory', 'الذاكرة'),
            onPressed: _openMemory,
          ),
          if (_active == null)
            IconButton(
              icon: const Icon(Icons.add_comment_outlined, color: _teal),
              tooltip: _chatText(widget.arabic, 'New chat', 'محادثة جديدة'),
              onPressed: _newChat,
            ),
          if (_active != null)
            _ModelSelector(
              selected: _active!.model,
              models: _models,
              arabic: widget.arabic,
              onChanged: (m) {
                setState(() => _active!.model = m);
                _store.saveSessions(_sessions);
              },
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _teal))
          : _active != null
          ? _ChatView(
              key: ValueKey(_active!.id),
              session: _active!,
              onMessageAdded: () => _onMessageAdded(_active!),
              addTasksCallback: widget.addTasksCallback,
              arabic: widget.arabic,
              initialPrompt: widget.initialPrompt,
              autoSend: widget.autoSend,
            )
          : _SessionList(
              sessions: _sessions,
              onSelect: (s) => setState(() => _active = s),
              onDelete: _deleteSession,
              onNew: _newChat,
              arabic: widget.arabic,
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Session list screen
// ---------------------------------------------------------------------------
class _SessionList extends StatelessWidget {
  const _SessionList({
    required this.sessions,
    required this.onSelect,
    required this.onDelete,
    required this.onNew,
    required this.arabic,
  });

  final List<ChatSession> sessions;
  final ValueChanged<ChatSession> onSelect;
  final ValueChanged<ChatSession> onDelete;
  final VoidCallback onNew;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.chat_bubble_outline_rounded,
              size: 52,
              color: _teal,
            ),
            const SizedBox(height: 16),
            Text(
              _chatText(arabic, 'No chats yet', 'لا توجد محادثات بعد'),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _chatText(
                arabic,
                'Milos is waiting. Start a conversation.',
                'ميلوس في انتظارك. ابدأ محادثة.',
              ),
              style: TextStyle(fontSize: 13, color: _muted),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onNew,
              icon: const Icon(Icons.add),
              label: Text(_chatText(arabic, 'New chat', 'محادثة جديدة')),
              style: FilledButton.styleFrom(
                backgroundColor: _teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: sessions.length,
      itemBuilder: (context, index) {
        final session = sessions[index];
        final lastMsg = session.messages.isNotEmpty
            ? session.messages.last.content
            : _chatText(arabic, 'No messages yet', 'لا توجد رسائل بعد');
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => onSelect(session),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F5F2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.chat_bubble_rounded,
                        color: _teal,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            session.title == 'New chat' ||
                                    session.title == 'محادثة جديدة'
                                ? _chatText(arabic, 'New chat', 'محادثة جديدة')
                                : session.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: _ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            lastMsg,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: _muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: _muted,
                      ),
                      onPressed: () => onDelete(session),
                      tooltip: _chatText(arabic, 'Delete', 'حذف'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Chat view – the actual conversation UI
// ---------------------------------------------------------------------------
class _ChatView extends StatefulWidget {
  const _ChatView({
    super.key,
    required this.session,
    required this.onMessageAdded,
    required this.addTasksCallback,
    required this.arabic,
    this.initialPrompt,
    this.autoSend = false,
  });

  final ChatSession session;
  final VoidCallback onMessageAdded;
  final Future<void> Function(List<Task> tasks) addTasksCallback;
  final bool arabic;
  final String? initialPrompt;
  final bool autoSend;

  @override
  State<_ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<_ChatView> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _memoryStore = MemoryStore();
  bool _sending = false;
  String? _error;

  // Streaming state
  String thinkingContent = '';
  String answerContent = '';
  DateTime? _thinkingStartedAt;
  int? _thinkingDurationSeconds;

  // Pending tasks parsed from AI response waiting for user approval.
  List<Map<String, dynamic>>? _pendingTasks;
  Map<int, String> _pendingDeletions = const {};

  @override
  void initState() {
    super.initState();
    if (widget.initialPrompt != null && widget.session.messages.isEmpty) {
      _controller.text = widget.initialPrompt!;
      if (widget.autoSend) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _send();
        });
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool streaming = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final extent = _scroll.position.maxScrollExtent;
      if (streaming) {
        _scroll.jumpTo(extent);
      } else {
        _scroll.animateTo(
          extent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>?> _existingTasksForAi() async {
    try {
      final tasks = await TaskStore().load();
      return tasks.map((task) => task.toJson()).toList();
    } catch (_) {
      // Let the server use its last backup if local storage is unavailable.
      return null;
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    _controller.clear();
    setState(() {
      _sending = true;
      _error = null;
      _pendingTasks = null;
      _pendingDeletions = const {};
      thinkingContent = '';
      answerContent = '';
      _thinkingStartedAt = null;
      _thinkingDurationSeconds = null;
    });

    final userMsg = ChatMessage(
      role: 'user',
      content: text,
      timestamp: DateTime.now(),
    );
    widget.session.messages.add(userMsg);
    widget.onMessageAdded();
    _scrollToBottom();

    final apiMessages = widget.session.messages
        .map((m) => m.toApiMap())
        .toList();

    String currentPhase = '';

    try {
      final streamFuture = _sendChatStream(apiMessages);

      await for (final event in await streamFuture) {
        if (!mounted) break;

        if (event.type == 'phase') {
          setState(() {
            currentPhase = event.content ?? '';
            if (currentPhase == 'thinking') {
              thinkingContent = '';
              _thinkingStartedAt = DateTime.now();
              _thinkingDurationSeconds = null;
            } else if (currentPhase == 'answer') {
              answerContent = '';
              if (_thinkingStartedAt != null &&
                  _thinkingDurationSeconds == null) {
                final elapsed = DateTime.now().difference(_thinkingStartedAt!);
                _thinkingDurationSeconds = elapsed.inSeconds < 1
                    ? 1
                    : elapsed.inSeconds;
              }
            }
          });
        } else if (event.type == 'delta') {
          final delta = event.content ?? '';
          if (currentPhase == 'thinking') {
            setState(() => thinkingContent += delta);
          } else if (currentPhase == 'answer') {
            setState(() => answerContent += delta);
          }
          _scrollToBottom(streaming: true);
        } else if (event.type == 'done') {
          if (_thinkingStartedAt != null && _thinkingDurationSeconds == null) {
            final elapsed = DateTime.now().difference(_thinkingStartedAt!);
            _thinkingDurationSeconds = elapsed.inSeconds < 1
                ? 1
                : elapsed.inSeconds;
          }

          // Task and memory processing must use the answer, never the thought.
          final reply = answerContent;
          await _extractAndSaveMemories(reply);
          final actions = parseChatTaskActions(reply);
          await _processChatActions(actions);

          // Strip structured blocks from stored/displayed reply.
          final cleanReply = _stripSpecialBlocks(reply);
          final extracted = _extractTasks(reply);

          if (cleanReply.isEmpty && extracted == null && actions.isEmpty) {
            throw GroqException(
              _chatText(
                widget.arabic,
                'Empty response from AI model.',
                'لم يرجع النموذج أي رد.',
              ),
            );
          }

          final assistantMsg = ChatMessage(
            role: 'assistant',
            content: cleanReply.isEmpty
                ? (extracted != null
                      ? '(tasks generated below)'
                      : '(task actions processed)')
                : cleanReply,
            timestamp: DateTime.now(),
            thoughtSummary: thinkingContent.trim().isEmpty
                ? null
                : thinkingContent.trim(),
            thoughtElapsedSeconds: thinkingContent.trim().isEmpty
                ? null
                : (_thinkingDurationSeconds ??
                      (_thinkingStartedAt == null ? null : 1)),
          );
          if (!mounted) break;
          setState(() {
            widget.session.messages.add(assistantMsg);
            _sending = false;
            thinkingContent = '';
            answerContent = '';
            if (extracted != null) _pendingTasks = extracted;
          });
          widget.onMessageAdded();
        } else if (event.type == 'error') {
          throw GroqException(event.content ?? 'Unknown streaming error');
        }
      }
    } on GroqException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = _chatText(
            widget.arabic,
            'Unexpected error: $e',
            'حدث خطأ غير متوقع: $e',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  Future<Stream<StreamEvent>> _sendChatStream(
    List<Map<String, String>> messages,
  ) async {
    final memories = await _memoryStore.load();
    final existingTasks = await _existingTasksForAi();
    return ApiClient.aiChatStream(
      model: widget.session.model,
      messages: messages,
      currentDatetime: _currentLocalDateTimeString(),
      memories: memories,
      existingTasks: existingTasks,
    );
  }

  List<Map<String, dynamic>>? _extractTasks(String reply) {
    // Use regex so surrounding whitespace/newlines around markers are tolerated.
    final m = RegExp(
      r'<<TASKS_JSON>>\s*([\s\S]*?)\s*<<END_TASKS_JSON>>',
      dotAll: true,
    ).firstMatch(reply);
    if (m == null) return null;
    try {
      final jsonStr = m.group(1)!.trim();
      final list = jsonDecode(jsonStr) as List;
      return list.cast<Map<String, dynamic>>();
    } catch (_) {
      return null;
    }
  }

  /// Strips all special blocks (TASKS_JSON and MEMORY) from the reply so the
  /// bubble only shows clean human-readable text.
  String _stripSpecialBlocks(String reply) => stripChatMemoryBlocks(
    stripChatActionBlocks(
      reply.replaceAll(
        RegExp(r'<<TASKS_JSON>>.*?<<END_TASKS_JSON>>', dotAll: true),
        '',
      ),
    ),
  );

  Future<void> _extractAndSaveMemories(String reply) async {
    var changed = false;
    final pattern = RegExp(r'<<MEMORY>>([\s\S]*?)<<END_MEMORY>>');
    for (final match in pattern.allMatches(reply)) {
      final fact = match.group(1)?.trim();
      if (fact != null && fact.isNotEmpty) {
        final before = await _memoryStore.load();
        final after = await _memoryStore.add(fact);
        changed = changed || after.length != before.length;
      }
    }
    final forgetPattern = RegExp(r'<<FORGET>>([\s\S]*?)<<END_FORGET>>');
    for (final match in forgetPattern.allMatches(reply)) {
      final fact = match.group(1)?.trim();
      if (fact != null && fact.isNotEmpty) {
        changed = (await _memoryStore.forget(fact)) > 0 || changed;
      }
    }
    if (changed) SyncService.syncNow();
  }

  Future<void> _processChatActions(List<ChatTaskAction> actions) async {
    if (actions.isEmpty) return;
    final store = TaskStore();
    final tasks = await store.load();
    final results = <String>[];
    final deletions = <int, String>{};
    var changed = false;
    for (final action in actions) {
      final index = tasks.indexWhere((task) => task.id == action.id);
      if (index == -1) {
        results.add('Task ${action.id} was not found; no change made.');
        continue;
      }
      final task = tasks[index];
      switch (action.type) {
        case ChatTaskActionType.inspect:
          results.add('Inspected task ${task.id}: ${task.toJson()}');
        case ChatTaskActionType.update:
          try {
            tasks[index] = applyChatTaskUpdate(task, action.changes);
            changed = true;
            results.add('Updated task ${task.id}: ${tasks[index].title}.');
          } on FormatException catch (error) {
            results.add(
              'Rejected update for task ${task.id}: ${error.message}',
            );
          }
        case ChatTaskActionType.delete:
          deletions[task.id] = task.title;
      }
    }
    if (changed) {
      await store.save(tasks);
      await ReminderService.instance.refresh(tasks);
      SyncService.syncNow();
    }
    if (deletions.isNotEmpty && mounted) {
      setState(() => _pendingDeletions = deletions);
    }
    if (results.isNotEmpty) {
      widget.session.messages.add(
        ChatMessage(
          role: 'user',
          content: '[System] Validated action results:\n${results.join('\n')}',
          timestamp: DateTime.now(),
        ),
      );
      widget.onMessageAdded();
    }
  }

  Future<void> _resolveDeletions(bool confirmed) async {
    final pending = _pendingDeletions;
    setState(() => _pendingDeletions = const {});
    final store = TaskStore();
    final tasks = await store.load();
    final result = StringBuffer();
    if (confirmed) {
      for (final id in pending.keys) {
        await SyncService.recordTaskDeletion(id);
      }
      tasks.removeWhere((task) => pending.containsKey(task.id));
      await store.save(tasks);
      await ReminderService.instance.refresh(tasks);
      SyncService.syncNow();
      result.write('User confirmed deletion of: ${pending.values.join(', ')}.');
    } else {
      result.write('User cancelled deletion; no tasks were deleted.');
    }
    widget.session.messages.add(
      ChatMessage(
        role: 'user',
        content: '[System] $result',
        timestamp: DateTime.now(),
      ),
    );
    widget.onMessageAdded();
  }

  Future<void> _approveTasks() async {
    if (_pendingTasks == null) return;
    final taskStore = TaskStore();
    final existing = await taskStore.load();
    int nextId = TaskStore.nextId(existing);

    final drafts = <Task>[];
    for (final raw in _pendingTasks!) {
      try {
        final category = TaskCategory.values.firstWhere(
          (v) => v.name == raw['category'],
          orElse: () =>
              (raw['skillSteps'] is List &&
                  (raw['skillSteps'] as List).isNotEmpty)
              ? TaskCategory.learning
              : TaskCategory.regular,
        );
        final rawSkillSteps = raw['skillSteps'] as List<dynamic>?;
        final skillSteps = <SkillStep>[];
        if (rawSkillSteps != null) {
          for (final s in rawSkillSteps) {
            if (s is Map<String, dynamic>) {
              skillSteps.add(
                SkillStep(
                  title: s['title'] as String? ?? '',
                  date:
                      DateTime.tryParse(s['date'] as String? ?? '') ??
                      DateTime.parse(raw['remindAt'] as String),
                  done: s['done'] as bool? ?? false,
                ),
              );
            }
          }
        }
        final steps =
            (raw['steps'] as List<dynamic>?)?.cast<String>() ??
            (skillSteps.isNotEmpty
                ? skillSteps.map((s) => s.title).toList()
                : const []);

        final task = Task(
          id: nextId++,
          title: raw['title'] as String,
          remindAt: DateTime.parse(raw['remindAt'] as String),
          remindUntil: DateTime.parse(raw['remindUntil'] as String),
          importance: TaskImportance.values.firstWhere(
            (v) => v.name == raw['importance'],
            orElse: () => TaskImportance.normal,
          ),
          scheduleMode: TaskScheduleMode.values.firstWhere(
            (v) => v.name == raw['scheduleMode'],
            orElse: () => TaskScheduleMode.range,
          ),
          repeat: TaskRepeat.values.firstWhere(
            (v) => v.name == raw['repeat'],
            orElse: () => TaskRepeat.none,
          ),
          customRepeatEvery: (raw['customRepeatEvery'] as num?)?.toInt() ?? 1,
          customRepeatUnit: TaskRepeatUnit.values.firstWhere(
            (v) => v.name == raw['customRepeatUnit'],
            orElse: () => TaskRepeatUnit.days,
          ),
          superReminderIntervalMinutes:
              (raw['superReminderIntervalMinutes'] as num?)?.toInt() ?? 15,
          steps: steps,
          skillSteps: skillSteps,
          category: category,
          skillProgress: 0,
        );
        drafts.add(task);
      } catch (_) {
        // Skip malformed tasks silently.
      }
    }

    final tasks = withoutDuplicateTasks(drafts, existing);
    final duplicateCount = drafts.length - tasks.length;
    if (tasks.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              duplicateCount > 0
                  ? _chatText(
                      widget.arabic,
                      'All suggested tasks already exist.',
                      'جميع المهام المقترحة موجودة بالفعل.',
                    )
                  : _chatText(
                      widget.arabic,
                      'Could not parse any valid tasks.',
                      'تعذر قراءة المهام.',
                    ),
            ),
          ),
        );
      }
      return;
    }

    await widget.addTasksCallback(tasks);
    setState(() => _pendingTasks = null);

    // Let AI know tasks were approved.
    final confirmMsg = ChatMessage(
      role: 'user',
      content:
          '[System] User approved ${tasks.length} new tasks. They have been added.'
          '${duplicateCount > 0 ? ' $duplicateCount duplicate tasks were skipped.' : ''}',
      timestamp: DateTime.now(),
    );
    widget.session.messages.add(confirmMsg);

    final apiMessages = widget.session.messages
        .map((m) => m.toApiMap())
        .toList();

    setState(() => _sending = true);
    try {
      final reply = await _sendChat(apiMessages);
      await _extractAndSaveMemories(reply);
      final cleanReply = _stripSpecialBlocks(reply);
      if (cleanReply.isNotEmpty) {
        widget.session.messages.add(
          ChatMessage(
            role: 'assistant',
            content: cleanReply,
            timestamp: DateTime.now(),
          ),
        );
        widget.onMessageAdded();
      }
    } catch (_) {
      // Don't block on confirmation reply failure.
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _chatText(
              widget.arabic,
              '${tasks.length} task${tasks.length > 1 ? 's' : ''} added!'
                  '${duplicateCount > 0 ? ' $duplicateCount duplicate${duplicateCount > 1 ? 's' : ''} skipped.' : ''}',
              'تمت إضافة ${tasks.length} مهمة!'
                  '${duplicateCount > 0 ? ' تم تخطي $duplicateCount مهمة مكررة.' : ''}',
            ),
          ),
          backgroundColor: _teal,
        ),
      );
    }
  }

  Future<void> _rejectTasks() async {
    setState(() => _pendingTasks = null);

    // Send a "what went wrong" follow-up.
    final rejectMsg = ChatMessage(
      role: 'user',
      content: '[System] User rejected the tasks. Please ask what went wrong.',
      timestamp: DateTime.now(),
    );
    widget.session.messages.add(rejectMsg);

    final apiMessages = widget.session.messages
        .map((m) => m.toApiMap())
        .toList();

    setState(() => _sending = true);
    try {
      final reply = await _sendChat(apiMessages);
      await _extractAndSaveMemories(reply);
      final cleanReply = _stripSpecialBlocks(reply);
      if (cleanReply.isNotEmpty) {
        widget.session.messages.add(
          ChatMessage(
            role: 'assistant',
            content: cleanReply,
            timestamp: DateTime.now(),
          ),
        );
        widget.onMessageAdded();
      }
    } catch (_) {
      // Ignore.
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  Future<String> _sendChat(List<Map<String, String>> messages) async {
    final memories = await _memoryStore.load();
    final existingTasks = await _existingTasksForAi();
    return groqChat(
      model: widget.session.model,
      messages: messages,
      currentDatetime: _currentLocalDateTimeString(),
      memories: memories,
      existingTasks: existingTasks,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Strip JSON blocks; also hide messages that become empty after stripping
    // (handles old sessions saved before the JSON-stripping fix).
    final stripRe = RegExp(
      r'<<TASKS_JSON>>.*?<<END_TASKS_JSON>>',
      dotAll: true,
    );
    final messages = widget.session.messages
        .where(
          (m) =>
              !m.content.startsWith('[System]') &&
              m.content.replaceAll(stripRe, '').trim().isNotEmpty,
        )
        .toList();

    return Column(
      children: [
        // History and both live phases share one bottom-anchored scroll region.
        Expanded(
          child: buildChatMessageScrollView(
            controller: _scroll,
            messages: messages,
            sending: _sending,
            thinking: thinkingContent,
            answer: answerContent,
            arabic: widget.arabic,
            thinkingDurationSeconds: _thinkingDurationSeconds,
            empty: _EmptyChat(
              arabic: widget.arabic,
              onSuggestionTap: (s) {
                _controller.text = s;
                _send();
              },
            ),
          ),
        ),

        // Pending task approval panel.
        if (_pendingTasks != null)
          _TaskApprovalPanel(
            tasks: _pendingTasks!,
            onApprove: _approveTasks,
            onReject: _rejectTasks,
            arabic: widget.arabic,
          ),

        if (_pendingDeletions.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1ED),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _chatText(widget.arabic, 'Confirm deletion', 'تأكيد الحذف'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(_pendingDeletions.values.join(', ')),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => _resolveDeletions(false),
                      child: Text(_chatText(widget.arabic, 'Cancel', 'إلغاء')),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFC36E36),
                      ),
                      onPressed: () => _resolveDeletions(true),
                      child: Text(_chatText(widget.arabic, 'Delete', 'حذف')),
                    ),
                  ],
                ),
              ],
            ),
          ),

        // Error.
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFFB54141), fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ),

        // Input bar.
        _InputBar(
          controller: _controller,
          sending: _sending,
          onSend: _send,
          arabic: widget.arabic,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Expandable thinking summary + live answer
// ---------------------------------------------------------------------------
class _ThoughtDisclosure extends StatefulWidget {
  const _ThoughtDisclosure({
    super.key,
    required this.content,
    required this.arabic,
    required this.durationSeconds,
    this.initialExpanded = false,
  });

  final String content;
  final bool arabic;
  final int? durationSeconds;
  final bool initialExpanded;

  @override
  State<_ThoughtDisclosure> createState() => _ThoughtDisclosureState();
}

class _ThoughtDisclosureState extends State<_ThoughtDisclosure> {
  late bool _expanded = widget.initialExpanded;

  String get _headerLabel {
    final duration = widget.durationSeconds;
    if (duration == null) {
      return widget.arabic ? 'يفكر…' : 'Thinking…';
    }
    if (widget.arabic) {
      return duration == 1
          ? 'فكر لمدة ثانية واحدة'
          : 'فكر لمدة $duration ثوانٍ';
    }
    return duration == 1
        ? 'Thought for 1 second'
        : 'Thought for $duration seconds';
  }

  @override
  Widget build(BuildContext context) {
    final actionLabel = widget.arabic
        ? (_expanded ? 'إخفاء ملخص التفكير' : 'إظهار ملخص التفكير')
        : (_expanded ? 'Hide thought summary' : 'Show thought summary');
    const accent = Color(0xFF7C6AA0);

    return Semantics(
      button: true,
      toggled: _expanded,
      label: actionLabel,
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.psychology_outlined,
                    size: 16,
                    color: accent,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _headerLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _muted,
                        height: 1.3,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: _muted,
                  ),
                ],
              ),
              AnimatedCrossFade(
                firstChild: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 7, left: 23),
                  padding: const EdgeInsets.only(left: 9),
                  decoration: const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: Color(0x337C6AA0), width: 2),
                    ),
                  ),
                  child: Text(
                    _stripMarkdown(_stripLiveSpecialBlocks(widget.content)),
                    style: const TextStyle(
                      fontSize: 14,
                      color: _ink,
                      height: 1.45,
                    ),
                  ),
                ),
                secondChild: const SizedBox(width: double.infinity),
                crossFadeState: _expanded
                    ? CrossFadeState.showFirst
                    : CrossFadeState.showSecond,
                duration: const Duration(milliseconds: 180),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StreamingAnswer extends StatelessWidget {
  const _StreamingAnswer({required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    final visible = _stripMarkdown(_stripLiveSpecialBlocks(content));
    if (visible.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: Image.asset(
              'assets/images/milos_logo.webp',
              width: 28,
              height: 28,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(4),
                  bottomRight: Radius.circular(18),
                ),
                border: Border.all(color: const Color(0xFFE9EFED)),
              ),
              child: Text(
                visible,
                style: const TextStyle(fontSize: 14, color: _ink, height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Message bubble
// ---------------------------------------------------------------------------
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.arabic});
  final ChatMessage message;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final thought = message.thoughtSummary?.trim();
    final hasThought = !isUser && thought != null && thought.isNotEmpty;
    return Row(
      mainAxisAlignment: isUser
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!isUser) ...[
          ClipOval(
            child: Image.asset(
              'assets/images/milos_logo.webp',
              width: 28,
              height: 28,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Column(
            crossAxisAlignment: isUser
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasThought)
                _ThoughtDisclosure(
                  key: ValueKey(
                    'thought-${message.timestamp.millisecondsSinceEpoch}',
                  ),
                  content: thought,
                  arabic: arabic,
                  durationSeconds: message.thoughtElapsedSeconds,
                  initialExpanded: true,
                ),
              if (hasThought) const SizedBox(height: 6),
              GestureDetector(
                onLongPress: () {
                  Clipboard.setData(ClipboardData(text: message.content));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isUser ? _teal : Colors.white,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(18),
                      topRight: const Radius.circular(18),
                      bottomLeft: Radius.circular(isUser ? 18 : 4),
                      bottomRight: Radius.circular(isUser ? 4 : 18),
                    ),
                    border: isUser
                        ? null
                        : Border.all(color: const Color(0xFFE9EFED)),
                  ),
                  child: Text(
                    _stripMarkdown(
                      message.content
                          .replaceAll(
                            RegExp(
                              r'<<TASKS_JSON>>.*?<<END_TASKS_JSON>>',
                              dotAll: true,
                            ),
                            '',
                          )
                          .trim(),
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      color: isUser ? Colors.white : _ink,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isUser) ...[
          const SizedBox(width: 8),
          const CircleAvatar(
            radius: 14,
            backgroundColor: Color(0xFFDDF2ED),
            child: Icon(Icons.person_outline_rounded, size: 14, color: _teal),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Typing indicator (3 animated dots)
// ---------------------------------------------------------------------------
class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator();
  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10, left: 36),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE9EFED)),
          ),
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) => Row(
              children: List.generate(3, (i) {
                final phase = ((_ctrl.value * 3) - i).clamp(0.0, 1.0);
                final opacity = (phase < 0.5 ? phase * 2 : (1 - phase) * 2)
                    .clamp(0.3, 1.0);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Opacity(
                    opacity: opacity,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: _teal,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Task approval panel
// ---------------------------------------------------------------------------
class _TaskApprovalPanel extends StatelessWidget {
  const _TaskApprovalPanel({
    required this.tasks,
    required this.onApprove,
    required this.onReject,
    required this.arabic,
  });

  final List<Map<String, dynamic>> tasks;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD4EDE8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(
              children: [
                const Icon(Icons.task_alt_rounded, size: 16, color: _teal),
                const SizedBox(width: 6),
                Text(
                  _chatText(
                    arabic,
                    '${tasks.length} task${tasks.length > 1 ? 's' : ''} to add',
                    '${tasks.length} مهمة للإضافة',
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _teal,
                  ),
                ),
              ],
            ),
          ),
          ...tasks.map((t) => _TaskPreviewRow(task: t, arabic: arabic)),
          const Divider(height: 1, thickness: 1, color: Color(0xFFE9EFED)),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onReject,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _muted,
                      side: const BorderSide(color: Color(0xFFCDD8D5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(_chatText(arabic, 'Not right', 'ليس صحيحاً')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: onApprove,
                    style: FilledButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(_chatText(arabic, 'Add tasks', 'إضافة المهام')),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskPreviewRow extends StatelessWidget {
  const _TaskPreviewRow({required this.task, required this.arabic});
  final Map<String, dynamic> task;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    final title =
        task['title'] as String? ?? _chatText(arabic, 'Untitled', 'بدون عنوان');
    final remindAt = task['remindAt'] as String? ?? '';
    DateTime? dt;
    try {
      dt = DateTime.parse(remindAt);
    } catch (_) {}

    final importanceRaw = task['importance'] as String? ?? 'normal';
    final importance = TaskImportance.values.firstWhere(
      (v) => v.name == importanceRaw,
      orElse: () => TaskImportance.normal,
    );
    const importanceColors = {
      TaskImportance.normal: _teal,
      TaskImportance.necessary: Color(0xFF3988A0),
      TaskImportance.superNecessary: Color(0xFFC36E36),
    };
    final importanceLabels = {
      TaskImportance.normal: 'NORMAL',
      TaskImportance.necessary: 'NECESSARY',
      TaskImportance.superNecessary: 'SUPER NECESSARY',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Row(
        children: [
          const Icon(Icons.circle, size: 6, color: _teal),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (dt != null)
            Text(
              '${dt.day}/${dt.month} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}',
              style: const TextStyle(fontSize: 11, color: _muted),
            ),
          const SizedBox(width: 6),
          if (task['category'] == 'learning' ||
              (task['skillSteps'] is List &&
                  (task['skillSteps'] as List).isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                _chatText(arabic, 'SKILL', 'مهارة'),
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: _teal,
                ),
              ),
            ),
          Text(
            _chatText(
              arabic,
              importanceLabels[importance]!,
              switch (importance) {
                TaskImportance.normal => 'عادية',
                TaskImportance.necessary => 'مهمة',
                TaskImportance.superNecessary => 'مهمة جداً',
              },
            ),
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: importanceColors[importance],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Input bar
// ---------------------------------------------------------------------------
class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.sending,
    required this.onSend,
    required this.arabic,
  });

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;
  final bool arabic;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Container(
      padding: EdgeInsets.only(
        left: 16,
        right: 10,
        top: 10,
        bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 10 : 14,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE9EFED))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(maxHeight: 120),
              decoration: BoxDecoration(
                color: _paper,
                borderRadius: BorderRadius.circular(20),
              ),
              child: TextField(
                controller: controller,
                maxLines: null,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(fontSize: 14, color: _ink),
                decoration: InputDecoration(
                  hintText: _chatText(
                    arabic,
                    'Tell me what you want to do…',
                    'أخبرني ما الذي تريد إنجازه…',
                  ),
                  hintStyle: TextStyle(fontSize: 14, color: _muted),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
                onSubmitted: (_) => onSend(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          sending
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: _teal,
                    ),
                  ),
                )
              : Material(
                  color: _teal,
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: onSend,
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(
                        Icons.send_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Empty chat with quick suggestions
// ---------------------------------------------------------------------------
class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.arabic, required this.onSuggestionTap});
  final bool arabic;
  final ValueChanged<String> onSuggestionTap;

  static const _suggestions = [
    'I need to call the doctor tomorrow morning',
    'Remind me to submit the report on Friday afternoon',
  ];
  static const _arabicSuggestions = [
    'ذكّرني بالاتصال بالطبيب صباح الغد',
    'ساعدني على تقسيم تقريري إلى خطوات صغيرة اليوم',
  ];

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ClipOval(
          child: Image.asset(
            'assets/images/milos_logo.webp',
            width: 72,
            height: 72,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _chatText(arabic, 'Milos is here.', 'ميلوس هنا.'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _chatText(
            arabic,
            'Tell me what you have planned, my friend.\nI\'ll take care of the rest.',
            'أخبرني بما تخطط له يا صديقي، وسأتولى الباقي.',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: _muted, height: 1.5),
        ),
        const SizedBox(height: 28),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: (arabic ? _arabicSuggestions : _suggestions)
              .map(
                (s) => _SuggestionChip(
                  text: s,
                  arabic: arabic,
                  onTap: () => onSuggestionTap(s),
                ),
              )
              .toList(),
        ),
      ],
    ),
  );
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({
    required this.text,
    required this.arabic,
    required this.onTap,
  });
  final String text;
  final bool arabic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFD4EDE8)),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: _ink),
        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Model selector dropdown in AppBar
// ---------------------------------------------------------------------------
class _ModelSelector extends StatelessWidget {
  const _ModelSelector({
    required this.selected,
    required this.models,
    required this.onChanged,
    required this.arabic,
  });
  final String selected;
  final List<AiModelInfo> models;
  final ValueChanged<String> onChanged;
  final bool arabic;

  Widget _buildModelIcon(AiModelInfo? model) {
    final bytes = model?.iconBytes;
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.memory(bytes, width: 18, height: 18, fit: BoxFit.cover),
      );
    }
    return const Icon(Icons.smart_toy_outlined, size: 18, color: _muted);
  }

  @override
  Widget build(BuildContext context) {
    final current = models.cast<AiModelInfo?>().firstWhere(
      (m) => m?.id == selected,
      orElse: () => null,
    );
    return PopupMenuButton<String>(
      tooltip: _chatText(arabic, 'AI Model', 'نموذج الذكاء الاصطناعي'),
      icon: current?.iconBytes != null
          ? _buildModelIcon(current)
          : const Icon(Icons.tune_rounded, size: 20, color: _muted),
      onSelected: onChanged,
      itemBuilder: (_) => models
          .map(
            (m) => PopupMenuItem(
              value: m.id,
              child: Row(
                children: [
                  Icon(
                    Icons.radio_button_checked,
                    size: 14,
                    color: selected == m.id ? _teal : Colors.transparent,
                  ),
                  const SizedBox(width: 8),
                  _buildModelIcon(m),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      m.name,
                      style: const TextStyle(fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------
String _currentLocalDateTimeString() {
  final now = DateTime.now();
  final offset = now.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = offset.inHours.abs().toString().padLeft(2, '0');
  final minutes = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
  return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')} '
      '(UTC$sign$hours:$minutes)';
}
