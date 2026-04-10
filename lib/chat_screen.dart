import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:firebase_auth/firebase_auth.dart'; // [ADD]
import 'auth_service.dart'; // [ADD]
import 'main.dart' show themeNotifier;

// ── API endpoints ─────────────────────────────────────────────────────────────
const String _baseUrl    = 'https://cr6mzk5oia.execute-api.eu-north-1.amazonaws.com/prod';
const String _chatUrl    = '$_baseUrl/chat';
const String _uploadUrl  = '$_baseUrl/upload';
const String _filesUrl   = '$_baseUrl/files';
// FIX #1 — dedicated pre-signed URL endpoint (matching top-level /download-url)
const String _dlUrlBase  = '$_baseUrl/download-url';
// FIX #2 — file-scoped RAG search endpoint
const String _searchUrl  = '$_baseUrl/files/search';

// ── Models ───────────────────────────────────────────────────────────────────
class ChatMessage {
  final String role;
  final String content;
  final List<String> ragSources;
  bool isLiked;
  bool isDisliked;

  ChatMessage({
    required this.role,
    required this.content,
    this.ragSources = const [],
    this.isLiked = false,
    this.isDisliked = false,
  });

  Map<String, dynamic> toJson() => {
        'role': role,
        'content': content,
        'ragSources': ragSources,
        'isLiked': isLiked,
        'isDisliked': isDisliked,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        role: json['role'] ?? '', 
        content: json['content'] ?? '',
        ragSources: List<String>.from(json['ragSources'] ?? []),
        isLiked: json['isLiked'] ?? false,
        isDisliked: json['isDisliked'] ?? false,
      );
}

class ChatSession {
  final String id;
  String title;
  final List<ChatMessage> messages;
  final DateTime createdAt;

  ChatSession({
    required this.id,
    required this.title,
    required this.messages,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'messages': messages.map((m) => m.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'],
        title: json['title'] ?? 'New Chat',
        messages: (json['messages'] as List)
            .map((m) => m is Map<String, dynamic>
                ? ChatMessage.fromJson(m)
                : ChatMessage(
                    role: m['role'] ?? '',
                    content: m['content'] ?? '',
                    isLiked: m['isLiked'] ?? false,
                    isDisliked: m['isDisliked'] ?? false))
            .toList(),
        createdAt: DateTime.parse(json['createdAt']),
      );
}

class UploadedFile {
  final String filename;
  final int size;
  final String uploaded;
  final String? url;
  final String? s3Key;

  UploadedFile({
    required this.filename,
    required this.size,
    required this.uploaded,
    this.url,
    this.s3Key,
  });

  factory UploadedFile.fromJson(Map<String, dynamic> json) => UploadedFile(
        filename: json['filename'] ?? '',
        size: json['size'] ?? 0,
        uploaded: json['uploaded'] ?? '',
        url: json['url'],
        s3Key: json['s3_key'] ?? json['key'],
      );
}

// ── ChatScreen ────────────────────────────────────────────────────────────────
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  List<ChatSession> _sessions = [];
  int _currentIndex = 0;
  bool _isTyping = false;
  bool _hasText = false;
  bool _showScrollBtn = false;

  List<UploadedFile> _uploadedFiles = [];
  bool _isUploading = false;
  bool _isFetchingFiles = false;

  String _userId = 'user_default';

  List<ChatMessage> get _messages =>
      _sessions.isEmpty ? [] : _sessions[_currentIndex].messages;

  String get _currentChatId =>
      _sessions.isEmpty ? 'chat_default' : _sessions[_currentIndex].id;

  final AuthService _auth = AuthService(); // [ADD]
  User? _user; // [ADD]

  bool get _isDark => themeNotifier.value == ThemeMode.dark;

  // ── Colors ────────────────────────────────────────────────────────────────
  Color get _bg         => _isDark ? const Color(0xFF0D0D0D) : Colors.white;
  Color get _surface    => _isDark ? const Color(0xFF1A1A1A) : Colors.white;
  Color get _surfaceAlt => _isDark ? const Color(0xFF222222) : const Color(0xFFF5F5F5);
  Color get _userBubble => _isDark ? const Color(0xFF2A2A2A) : const Color(0xFFEDEDED);
  Color get _textPrimary=> _isDark ? const Color(0xFFECECEC) : const Color(0xFF0D0D0D);
  Color get _textMid    => _isDark ? const Color(0xFF8E8E93) : const Color(0xFF6E6E6E);
  Color get _textLight  => _isDark ? const Color(0xFF555555) : const Color(0xFFAAAAAA);
  Color get _divider    => _isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE5E5E5);
  Color get _accent     => _isDark ? const Color(0xFF10A37F) : const Color(0xFF1A1A1A);
  Color get _codeBg     => _isDark ? const Color(0xFF141414) : const Color(0xFFF2F2F2);
  Color get _codeText   => _isDark ? const Color(0xFFD4E8C0) : const Color(0xFF1E1E1E);
  Color get _sendBtnColor  => _isDark ? const Color(0xFF10A37F) : const Color(0xFF1A1A1A);
  Color get _ragBadgeBg    => _isDark ? const Color(0xFF0D2E24) : const Color(0xFFE6F4F0);
  Color get _ragBadgeText  => _isDark ? const Color(0xFF4CD6A8) : const Color(0xFF0A6B52);

  @override
  void initState() {
    super.initState();
    _initUserId();
    _loadSessions();
    _controller.addListener(
        () => setState(() => _hasText = _controller.text.trim().isNotEmpty));
    _scrollController.addListener(() {
      if (!_scrollController.hasClients) return;
      final atBottom = _scrollController.position.pixels >=
          _scrollController.position.maxScrollExtent - 120;
      if (_showScrollBtn == atBottom) {
        setState(() => _showScrollBtn = !atBottom);
      }
    });
    themeNotifier.addListener(_onThemeChange);
  }

  Future<void> _initUserId() async {
    // Check for Firebase Auth user
    _user = FirebaseAuth.instance.currentUser;
    if (_user != null) {
      print('[APP STATUS] Logged in as: ${_user!.email}');
      setState(() => _userId = _user!.uid);
    } else {
      // FALLBACK TO HARDCODED USER ID IF NOT LOGGED IN
      String stored = 'user_1774517027268';
      print('[APP STATUS] No user found, using fallback: $stored');
      setState(() => _userId = stored);
    }
    _fetchUploadedFiles();
  }

  Future<void> _handleGoogleSignIn() async {
    final user = await _auth.signInWithGoogle();
    if (user != null) {
      setState(() {
        _user = user;
        _userId = user.uid;
      });
      _showSnack('Signed in as ${user.displayName}');
      _fetchUploadedFiles();
    }
  }

  Future<void> _handleSignOut() async {
    await _auth.signOut();
    setState(() {
      _user = null;
      _userId = 'user_1774517027268'; // Reset to fallback
    });
    _showSnack('Signed out');
  }

  void _onThemeChange() => setState(() {});

  @override
  void dispose() {
    themeNotifier.removeListener(_onThemeChange);
    _controller.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Session Methods ──────────────────────────────────────────────────────────
  Future<void> _loadSessions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('chat_sessions');
      if (raw != null) {
        final List list = jsonDecode(raw);
        final sessions = list.map((s) => ChatSession.fromJson(s)).toList();
        setState(() {
          _sessions = sessions.cast<ChatSession>();
          print('[APP STATUS] ${sessions.length} sessions loaded');
          if (_sessions.isEmpty || _sessions[0].messages.isNotEmpty) {
            _createNewChat();
          } else {
            _currentIndex = 0;
          }
        });
      } else {
        setState(_createNewChat);
      }
    } catch (e) {
      print('loadSessions error: $e');
      setState(_createNewChat);
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'chat_sessions',
          jsonEncode(_sessions.map((s) => s.toJson()).toList()));
    } catch (e) {
      print('saveSessions error: $e');
    }
  }

  void _createNewChat() {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    print('[APP STATUS] Starting new chat session ($id)');
    setState(() {
      _sessions.insert(
          0,
          ChatSession(
              id: id,
              title: 'New Chat',
              messages: [],
              createdAt: DateTime.now()));
      _currentIndex = 0;
    });
    _save();
  }

  void _switchChat(int i) {
    print('[APP STATUS] Switching to chat: ${_sessions[i].title}');
    setState(() => _currentIndex = i);
    Navigator.pop(context);
  }

  // FIX #6 — safe index reset after delete to prevent out-of-bounds
  Future<void> _deleteChat(int i) async {
    if (!await _showConfirmDialog(
        title: 'Delete Chat', message: 'Delete conversation?')) {
      return;
    }
    try {
      await _postWithRetry(
          Uri.parse(_chatUrl),
          {'Content-Type': 'application/json'},
          jsonEncode({
            'user_id': _userId,
            'chat_id': _sessions[i].id,
            'reset': true
          }),
      );
    } catch (e) {
      print('deleteChat error: $e');
    }
    setState(() {
      _sessions.removeAt(i);
      if (_sessions.isEmpty) {
        _createNewChat();
      } else {
        // FIX #6: clamp index so it never exceeds the new list length
        _currentIndex = _currentIndex.clamp(0, _sessions.length - 1);
      }
    });
    _save();
  }

  // ── RAG / File Methods ───────────────────────────────────────────────────────

  // FIX #5 — single fetch call, no redundant fallbacks
  Future<void> _fetchUploadedFiles() async {
    if (_userId == 'user_default') return;
    print('[APP STATUS] Fetching file list from S3...');
    setState(() => _isFetchingFiles = true);
    try {
      final res = await http
          .get(Uri.parse('$_filesUrl?user_id=$_userId'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body);
        final list = (data['files'] as List? ?? [])
            .map((f) => UploadedFile.fromJson(f))
            .toList();
        print('[APP STATUS] ${list.length} files found in S3');
        setState(() => _uploadedFiles = list);
      } else {
        print('[APP ERROR] Could not fetch files: status ${res.statusCode}');
      }
    } catch (e) {
      print('fetchFiles error: $e');
    } finally {
      if (mounted) setState(() => _isFetchingFiles = false);
    }
  }

  Future<void> _pickAndUploadFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf', 'txt'],
          withData: true);
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      if (file.bytes == null) return;
      setState(() => _isUploading = true);
      _showSnack('Uploading ${file.name}…');
      final res = await http
          .post(Uri.parse(_uploadUrl),
              headers: {
                'content-type': file.name.endsWith('.pdf')
                    ? 'application/pdf'
                    : 'text/plain',
                'filename': file.name,
                'user_id': _userId,
              },
              body: file.bytes)
          .timeout(const Duration(seconds: 120));
      setState(() => _isUploading = false);
      if (res.statusCode == 200) {
        _showSnack('✅ ${file.name} uploaded!');
        _fetchUploadedFiles();
      } else {
        _showSnack('Upload failed: ${res.statusCode}');
      }
    } catch (e) {
      print('[APP ERROR] Upload error: $e');
      setState(() => _isUploading = false);
      _showSnack('Upload error: $e');
    }
  }

  Future<void> _deleteFile(UploadedFile file) async {
    if (!await _showConfirmDialog(
        title: 'Delete Document',
        message: 'Delete ${file.filename}?')) {
      return;
    }
    try {
      // FIX #3 — removed redundant s3_key param; Lambda only uses filename
      final res = await http
          .delete(Uri.parse(
              '$_filesUrl?user_id=$_userId&filename=${Uri.encodeComponent(file.filename)}'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        _showSnack('🗑️ Deleted');
        _fetchUploadedFiles();
      } else {
        _showSnack('Failed: ${res.body}');
      }
    } catch (e) {
      print('[APP ERROR] deleteFile error: $e');
    }
  }

  // FIX #1 — _viewFile now fetches a real pre-signed URL from Lambda
  // instead of guessing a URL that won't work for private S3 buckets.
  Future<void> _viewFile(String filename, {String? urlStr}) async {
    try {
      String resolvedUrl = urlStr ?? '';

      if (resolvedUrl.isEmpty) {
        final fullUrl = '$_dlUrlBase?user_id=$_userId&filename=${Uri.encodeComponent(filename)}';
        print('[APP STATUS] Requesting URL: $fullUrl');
        _showSnack('Opening $filename…');
        final res = await http
            .get(Uri.parse(fullUrl))
            .timeout(const Duration(seconds: 15));

        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          resolvedUrl = data['url'] ?? '';
        } else {
          print('[APP ERROR] Could not get file URL: status ${res.statusCode}');
          print('[APP ERROR] Server response: ${res.body}');
          if (res.body.contains('Not Found')) {
            print('[APP TIP] This "Not Found" suggests the GET route for /files/download-url is missing or not deployed in your AWS API Gateway Console.');
          }
          _showSnack('File Link Error: ${res.statusCode}');
          return;
        }
      }

      if (resolvedUrl.isNotEmpty) {
        await launchUrl(Uri.parse(resolvedUrl),
            mode: LaunchMode.externalApplication);
      } else {
        _showSnack('No URL returned for $filename');
        return;
      }
    } catch (e) {
      print('[APP ERROR] Open error: $e');
      _showSnack('Open error: $e');
    }
  }

  // FIX #2 — wire up POST /files/search when user taps a RAG source chip
  Future<void> _searchInFile(String filename) async {
    final query = _controller.text.trim().isNotEmpty
        ? _controller.text.trim()
        : _messages.isNotEmpty &&
                _messages.last.role == 'user'
            ? _messages.last.content
            : '';

    if (query.isEmpty) {
      _showSnack('Type a question first, then tap the source.');
      return;
    }

    setState(() => _isTyping = true);
    _scrollToBottom();

    try {
      final res = await _postWithRetry(
          Uri.parse(_searchUrl),
          {'Content-Type': 'application/json'},
          jsonEncode({
            'user_id': _userId,
            'chat_id': _currentChatId,
            'filename': filename,
            'query': query,
          }),
      );

      if (mounted) {
        setState(() {
          _isTyping = false;
          if (res != null && res.statusCode == 200) {
            final decoded = jsonDecode(res.body);
            final content = decoded['reply']?.toString() ?? 'No response.';
            print('[ASSISTANT (Search)] $content');
            _messages.add(ChatMessage(
              role: 'assistant',
              content: content,
              ragSources: [filename],
            ));
          } else {
            final code = res?.statusCode ?? 'unknown';
            print('[APP ERROR] Search error $code');
            _messages.add(ChatMessage(
              role: 'assistant',
              content: 'Search error $code',
            ));
          }
        });
        _save();
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        print('[APP ERROR] Search error: $e');
        setState(() {
          _isTyping = false;
          _messages.add(
              ChatMessage(role: 'assistant', content: 'Error: $e'));
        });
        _scrollToBottom();
      }
    }
  }

  // ── UI Helpers ─────────────────────────────────────────────────────────────
  Future<bool> _showConfirmDialog(
      {required String title, required String message}) async {
    return await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
                  backgroundColor: _surface,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  title: Text(title,
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                  content: Text(message,
                      style: TextStyle(fontSize: 14.5, color: _textMid)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text('Cancel',
                            style: TextStyle(
                                color: _textMid,
                                fontWeight: FontWeight.w600))),
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Delete',
                            style: TextStyle(
                                color: Colors.redAccent,
                                fontWeight: FontWeight.w600))),
                  ],
                )) ??
        false;
  }

  void _showSnack(String msg) {
    print('[APP STATUS] $msg');
    if (mounted) _Toast.show(context, msg, isDark: _isDark);
  }

  // FIX #10 — basic retry wrapper for chat sends
  Future<http.Response?> _postWithRetry(
      Uri uri, Map<String, String> headers, String body,
      {int retries = 2}) async {
    for (int attempt = 0; attempt <= retries; attempt++) {
      try {
        return await http
            .post(uri, headers: headers, body: body)
            // FIX #8 — 90s timeout
            .timeout(const Duration(seconds: 90));
      } catch (e) {
        if (attempt == retries) rethrow;
        await Future.delayed(Duration(seconds: attempt + 1));
        print('Retry ${attempt + 1} after error: $e');
      }
    }
    return null;
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _isTyping) return;
    _controller.clear();
    print('[USER] $text');
    setState(() {
      _messages.add(ChatMessage(role: 'user', content: text));
      _isTyping = true;
      if (_messages.length == 1) {
        _sessions[_currentIndex].title =
            text.length > 36 ? '${text.substring(0, 36)}…' : text;
      }
    });
    _scrollToBottom();
    try {
      final res = await _postWithRetry(
        Uri.parse(_chatUrl),
        {'Content-Type': 'application/json'},
        jsonEncode({
          'user_id': _userId,
          'chat_id': _currentChatId,
          'message': text,
        }),
      );
      if (mounted) {
        setState(() {
          _isTyping = false;
          if (res != null && res.statusCode == 200) {
            final decoded = jsonDecode(res.body);
            final content = decoded['reply']?.toString() ?? 'No response.';
            final sources = (decoded['rag_sources'] as List? ?? [])
                .map((s) => s['filename']?.toString() ?? '')
                .where((s) => s.isNotEmpty)
                .toList();
            print('[ASSISTANT] $content');
            if (sources.isNotEmpty) print('  Sources: ${sources.join(", ")}');
            _messages.add(ChatMessage(
              role: 'assistant',
              content: content,
              ragSources: sources,
            ));
          } else {
            final err = 'Server error ${res?.statusCode ?? "unknown"}';
            print('[APP ERROR] $err');
            _messages.add(ChatMessage(
                role: 'assistant',
                content: err));
          }
        });
        _save();
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        print('[APP ERROR] Chat error: $e');
        setState(() {
          _isTyping = false;
          _messages
              .add(ChatMessage(role: 'assistant', content: 'Error: $e'));
        });
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      drawer: _buildDrawer(),
      appBar: _buildAppBar(),
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          Expanded(
              child: Stack(children: [
            _messages.isEmpty ? _buildWelcome() : _buildList(),
            if (_showScrollBtn)
              Positioned(
                  bottom: 12,
                  left: 0,
                  right: 0,
                  child: Center(
                      child: GestureDetector(
                          onTap: _scrollToBottom,
                          child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                  color: _surface,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: _divider),
                                  boxShadow: const [
                                    BoxShadow(
                                        color: Colors.black12,
                                        blurRadius: 8)
                                  ]),
                              child: Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: _textPrimary,
                                  size: 22)))))
          ])),
          _buildInput(),
        ]),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() => AppBar(
        backgroundColor: _bg,
        elevation: 0,
        leading: Builder(
            builder: (ctx) => IconButton(
                icon: Icon(Icons.menu, color: _textPrimary, size: 22),
                onPressed: () => Scaffold.of(ctx).openDrawer())),
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset('assets/images/logo.png',
                  width: 26, height: 26, fit: BoxFit.cover)),
          const SizedBox(width: 8),
          Text('RAG AI',
              style: TextStyle(
                  color: _textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5)),
        ]),
        centerTitle: true,
        actions: [
          IconButton(
              icon: Icon(Icons.folder_open_outlined,
                  color: _textPrimary, size: 22),
              // FIX #4 — pass isFetchingFiles so FilesScreen shows a loader
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => FilesScreen(
                            files: _uploadedFiles,
                            userId: _userId,
                            isLoading: _isFetchingFiles,
                            onDelete: _deleteFile,
                            onRefresh: _fetchUploadedFiles,
                            viewFile: _viewFile,
                            onFileSearch: _searchInFile,
                          ))),
              tooltip: 'All Files'),
          IconButton(
              icon: Icon(Icons.edit_outlined,
                  color: _textPrimary, size: 22),
              onPressed: _createNewChat,
              tooltip: 'New Chat'),
        ],
        bottom: PreferredSize(
            preferredSize: const Size.fromHeight(0.8),
            child: Container(height: 0.8, color: _divider)),
      );

  Widget _buildDrawer() => Drawer(
        backgroundColor: _surface,
        child: SafeArea(
            child: Column(children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset('assets/images/logo.png',
                        width: 24, height: 24, fit: BoxFit.cover)),
                const SizedBox(width: 10),
                Text('RAG AI',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _textPrimary)),
                const Spacer(),
                IconButton(
                    icon: const Icon(Icons.add, size: 20),
                    onPressed: () {
                      Navigator.pop(context);
                      _createNewChat();
                    }),
              ])),
          Divider(color: _divider, height: 1),
          Expanded(
              child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: _sessions.length,
                  itemBuilder: (_, i) {
                    final selected = i == _currentIndex;
                    return ListTile(
                        onTap: () => _switchChat(i),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        tileColor: selected
                            ? _accent.withOpacity(_isDark ? 0.12 : 0.07)
                            : null,
                        leading: Icon(Icons.chat_bubble_outline_rounded,
                            size: 15,
                            color: selected ? _accent : _textLight),
                        title: Text(_sessions[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13.5,
                                color: selected
                                    ? _textPrimary
                                    : _textMid,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400)),
                        trailing: selected
                            ? GestureDetector(
                                onTap: () => _deleteChat(i),
                                child: Icon(Icons.close,
                                    size: 15, color: _textLight))
                            : null);
                  })),
          Divider(color: _divider, height: 1),
          ListTile(
              leading: Icon(
                  _isDark
                      ? Icons.dark_mode_rounded
                      : Icons.light_mode_rounded,
                  color: _textMid,
                  size: 20),
              title: Text(_isDark ? 'Dark Mode' : 'Light Mode',
                  style: TextStyle(color: _textPrimary, fontSize: 14)),
              trailing: Switch(
                  value: _isDark,
                  activeColor: const Color(0xFF10A37F),
                  onChanged: (_) {
                    themeNotifier.value =
                        _isDark ? ThemeMode.light : ThemeMode.dark;
                    SharedPreferences.getInstance().then(
                        (p) => p.setBool('isDarkMode', !_isDark));
                  })),
          if (_user != null) ...[
            Divider(color: _divider, height: 1),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: Colors.redAccent.withOpacity(0.8), size: 20),
              title: const Text('Sign Out', style: TextStyle(color: Colors.redAccent, fontSize: 14)),
              onTap: () {
                Navigator.pop(context);
                _handleSignOut();
              },
            ),
          ],
        ])),
      );

  Widget _buildWelcome() => Center(
        child: SingleChildScrollView(
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: Image.asset('assets/images/logo.png',
                        width: 80, height: 80, fit: BoxFit.cover)),
                const SizedBox(height: 22),
                Text('RAG AI',
                    style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: _textPrimary,
                        letterSpacing: -1)),
                const SizedBox(height: 8),
                Text('How can I help you today?',
                    style: TextStyle(fontSize: 15, color: _textMid)),
                _suggestionChip('✨  Explain a concept simply'),
                _suggestionChip('🐛  Help me debug my code'),
                _suggestionChip('📝  Write something for me'),
                _suggestionChip('💡  Brainstorm ideas with me'),
                _suggestionChip('📄  Upload a PDF and ask about it'),
              ],
            ),
          ),
        ),
      );

  Widget _suggestionChip(String label) => GestureDetector(
        onTap: () {
          if (label.contains('Upload')) {
            _pickAndUploadFile();
          } else {
            _controller.text = label.substring(3);
            setState(() => _hasText = true);
            _focusNode.requestFocus();
          }
        },
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
              color: _surfaceAlt,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _divider)),
          child: Text(label,
              style: TextStyle(
                  color: _textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600)),
        ),
      );

  Widget _buildList() => ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(top: 12, bottom: 24),
      itemCount: _messages.length + (_isTyping ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == _messages.length) {
          return Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 48, 4),
              child: _TypingDots(dotColor: _textMid));
        }
        final m = _messages[i];
        return m.role == 'user'
            ? _buildUser(m.content)
            : _buildAssistant(m);
      });

  Widget _buildUser(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(64, 4, 14, 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Flexible(
            child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 15, vertical: 10),
                decoration: BoxDecoration(
                    color: _userBubble,
                    borderRadius: BorderRadius.circular(22)),
                child: Text(text,
                    style: TextStyle(
                        fontSize: 15,
                        color: _textPrimary,
                        height: 1.45))))
      ]));

  Widget _buildAssistant(ChatMessage m) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.asset('assets/images/logo.png',
                  width: 20, height: 20, fit: BoxFit.cover)),
          const SizedBox(width: 8),
          Text('RAG AI',
              style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w900,
                  color: _textPrimary,
                  letterSpacing: -0.2))
        ]),
        const SizedBox(height: 12),
        // FIX #2 — RAG source chip now triggers /files/search instead of just _viewFile
        if (m.ragSources.isNotEmpty)
          Wrap(
              spacing: 6,
              runSpacing: 4,
              children: m.ragSources
                  .map((src) => ActionChip(
                        label: Text('Source: $src',
                            style: TextStyle(
                                fontSize: 10, color: _ragBadgeText)),
                        avatar: Icon(Icons.search,
                            size: 10, color: _ragBadgeText),
                        backgroundColor: _ragBadgeBg,
                        // Tap = re-search this file with current query
                        onPressed: () => _searchInFile(src),
                        side: BorderSide(
                            color: _ragBadgeText.withOpacity(0.3)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6)),
                        padding: EdgeInsets.zero,
                      ))
                  .toList()),
        const SizedBox(height: 10),
        MarkdownBody(
            data: m.content,
            selectable: true,
            styleSheet: MarkdownStyleSheet(
                p: TextStyle(
                    fontSize: 15.5, color: _textPrimary, height: 1.6),
                code: TextStyle(
                    fontFamily: 'monospace',
                    backgroundColor: _codeBg,
                    color: _codeText),
                codeblockDecoration: BoxDecoration(
                    color: _codeBg,
                    borderRadius: BorderRadius.circular(8)))),
        const SizedBox(height: 14),
        Row(children: [
          _actionBtn(
              m.isLiked ? Icons.thumb_up : Icons.thumb_up_outlined, () {
            setState(() {
              m.isLiked = !m.isLiked;
              m.isDisliked = false;
            });
            if (m.isLiked) _showSnack('Thanks!');
            _save();
          }, isActive: m.isLiked),
          const SizedBox(width: 8),
          _actionBtn(Icons.copy_outlined, () {
            Clipboard.setData(ClipboardData(text: m.content));
            _showSnack('Copied!');
          }),
          const SizedBox(width: 8),
          // Extra button to view the source file directly
          if (m.ragSources.isNotEmpty)
            _actionBtn(Icons.open_in_new_outlined,
                () => _viewFile(m.ragSources.first)),
        ]),
      ]));

  Widget _actionBtn(IconData icon, VoidCallback onTap,
          {bool isActive = false}) =>
      InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                  color: isActive
                      ? _accent.withOpacity(0.1)
                      : _surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: isActive ? _accent : _divider)),
              child: Icon(icon,
                  size: 15,
                  color: isActive ? _accent : _textMid)));

  Widget _buildInput() => Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        GestureDetector(
            onTap: _isUploading ? null : _pickAndUploadFile,
            child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: _surfaceAlt),
                child: _isUploading
                    ? const Padding(
                        padding: EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: Color(0xFF10A37F)))
                    : Icon(Icons.add_rounded,
                        color: _textPrimary, size: 22))),
        const SizedBox(width: 8),
        Expanded(
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                    color: _surfaceAlt,
                    borderRadius: BorderRadius.circular(24)),
                child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    minLines: 1,
                    maxLines: 6,
                    decoration: InputDecoration(
                        hintText: 'Message RAG AI',
                        hintStyle: TextStyle(
                            color: _textLight, fontSize: 15.5),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 10))))),
        const SizedBox(width: 8),
        GestureDetector(
            onTap: _hasText ? _sendMessage : null,
            child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                    color: _hasText
                        ? _sendBtnColor
                        : Colors.transparent,
                    shape: BoxShape.circle),
                child: Icon(
                    _hasText
                        ? Icons.arrow_upward_rounded
                        : Icons.graphic_eq_rounded,
                    color: _hasText ? Colors.white : _textMid,
                    size: 20))),
      ]));
}

// ── FilesScreen ───────────────────────────────────────────────────────────────
class FilesScreen extends StatefulWidget {
  final List<UploadedFile> files;
  final String userId;
  // FIX #4 — accept isLoading to show initial spinner
  final bool isLoading;
  final Function(UploadedFile) onDelete;
  final Future<void> Function() onRefresh;
  final Function(String, {String? urlStr}) viewFile;
  // FIX #2 — callback to trigger /files/search from FilesScreen
  final Function(String filename) onFileSearch;

  const FilesScreen({
    super.key,
    required this.files,
    required this.userId,
    required this.isLoading,
    required this.onDelete,
    required this.onRefresh,
    required this.viewFile,
    required this.onFileSearch,
  });

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<UploadedFile> _filteredFiles = [];
  // bool _isRefreshing = false; // Removed unused field

  @override
  void initState() {
    super.initState();
    _filteredFiles = widget.files;
    _searchController.addListener(() {
      setState(() {
        _filteredFiles = widget.files
            .where((f) => f.filename
                .toLowerCase()
                .contains(_searchController.text.toLowerCase()))
            .toList();
      });
    });
  }

  Future<void> _handleRefresh() async {
    // setState(() => _isRefreshing = true);
    await widget.onRefresh();
    // if (mounted) setState(() => _isRefreshing = false);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary =
        isDark ? const Color(0xFFECECEC) : const Color(0xFF0D0D0D);
    final textMid =
        isDark ? const Color(0xFF8E8E93) : const Color(0xFF6E6E6E);
    final bg = isDark ? const Color(0xFF0D0D0D) : Colors.white;
    final surfaceAlt =
        isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF5F5F5);
    final divider =
        isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE5E5E5);
    final ragBadgeText =
        isDark ? const Color(0xFF4CD6A8) : const Color(0xFF0A6B52);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        title: Text('S3 Bucket Explorer',
            style: TextStyle(
                color: textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        centerTitle: true,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Container(
              height: 48,
              decoration: BoxDecoration(
                  color: surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: divider)),
              child: TextField(
                controller: _searchController,
                style: TextStyle(color: textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search files in S3...',
                  hintStyle: TextStyle(color: textMid, fontSize: 14),
                  prefixIcon:
                      Icon(Icons.search, color: textMid, size: 20),
                  border: InputBorder.none,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child:
            // FIX #4 — show spinner during initial load
            widget.isLoading
                ? Center(
                    child: CircularProgressIndicator(
                        color: ragBadgeText))
                : _filteredFiles.isEmpty
                    ? Center(
                        child: Text('No files found',
                            style: TextStyle(color: textMid)))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: _filteredFiles.length,
                        itemBuilder: (context, i) {
                          final f = _filteredFiles[i];
                          final kb =
                              (f.size / 1024).toStringAsFixed(1);
                          final ext =
                              f.filename.split('.').last.toUpperCase();
                          return Container(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 4),
                            decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF1A1A1A)
                                    : Colors.white,
                                borderRadius:
                                    BorderRadius.circular(12),
                                border:
                                    Border.all(color: divider)),
                            child: ListTile(
                              leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                      color: ragBadgeText
                                          .withOpacity(0.1),
                                      borderRadius:
                                          BorderRadius.circular(8)),
                                  child: Center(
                                      child: Text(ext,
                                          style: TextStyle(
                                              color: ragBadgeText,
                                              fontSize: 10,
                                              fontWeight:
                                                  FontWeight.w900)))),
                              title: Text(f.filename,
                                  style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text('$kb KB • ${f.uploaded}',
                                  style: TextStyle(
                                      color: textMid, fontSize: 11.5)),
                              trailing: PopupMenuButton<String>(
                                icon: Icon(Icons.more_vert,
                                    color: textMid),
                                onSelected: (val) {
                                  if (val == 'view')
                                    widget.viewFile(f.filename,
                                        urlStr: f.url);
                                  // FIX #2 — "Search in file" option in menu
                                  if (val == 'search')
                                    widget.onFileSearch(f.filename);
                                  if (val == 'delete')
                                    widget.onDelete(f);
                                },
                                itemBuilder: (ctx) => [
                                  PopupMenuItem(
                                      value: 'view',
                                      child: Row(children: [
                                        Icon(
                                            Icons.visibility_outlined,
                                            size: 18,
                                            color: textMid),
                                        const SizedBox(width: 12),
                                        const Text('View File')
                                      ])),
                                  // FIX #2 — new menu item
                                  PopupMenuItem(
                                      value: 'search',
                                      child: Row(children: [
                                        Icon(Icons.search,
                                            size: 18,
                                            color: textMid),
                                        const SizedBox(width: 12),
                                        const Text('Search in File')
                                      ])),
                                  PopupMenuItem(
                                      value: 'delete',
                                      child: Row(children: [
                                        const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                            color: Colors.redAccent),
                                        const SizedBox(width: 12),
                                        const Text('Remove',
                                            style: TextStyle(
                                                color: Colors
                                                    .redAccent))
                                      ])),
                                ],
                              ),
                              onTap: () =>
                                  widget.viewFile(f.filename,
                                      urlStr: f.url),
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}

// ── Helper Widgets ────────────────────────────────────────────────────────────
class _Toast {
  static void show(BuildContext context, String message,
      {bool isDark = false}) {
    final entry = OverlayEntry(
        builder: (_) =>
            _ToastWidget(message: message, isDark: isDark));
    Overlay.of(context).insert(entry);
    Future.delayed(
        const Duration(seconds: 3), () { if (entry.mounted) entry.remove(); });
  }
}

class _ToastWidget extends StatefulWidget {
  final String message;
  final bool isDark;
  const _ToastWidget({required this.message, required this.isDark});
  @override
  _ToastWidgetState createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<Offset> _offset;
  late Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500))
      ..forward();
    _offset = Tween<Offset>(
            begin: const Offset(0, -1), end: Offset.zero)
        .animate(
            CurvedAnimation(parent: _ctrl, curve: Curves.elasticOut));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeIn);
    Future.delayed(const Duration(milliseconds: 2600), () {
      if (mounted) _ctrl.reverse();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
      top: MediaQuery.of(context).padding.top + 15,
      left: 16,
      right: 16,
      child: FadeTransition(
          opacity: _fade,
          child: SlideTransition(
              position: _offset,
              child: Material(
                  color: Colors.transparent,
                  child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 14),
                      decoration: BoxDecoration(
                          color: widget.isDark
                              ? const Color(0xFF2C2C2E)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: const [
                            BoxShadow(
                                color: Colors.black12, blurRadius: 20)
                          ]),
                      child: Text(widget.message,
                          style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: widget.isDark
                                  ? Colors.white
                                  : Colors.black)))))));
}

class _TypingDots extends StatefulWidget {
  final Color dotColor;
  const _TypingDots({required this.dotColor});
  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final v = ((_ctrl.value * 3 - i) % 3) / 3;
            final opacity = (1 - (v - 0.5).abs() * 2).clamp(0.3, 1.0);
            return Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                    color: widget.dotColor.withOpacity(opacity),
                    shape: BoxShape.circle));
          })));
}