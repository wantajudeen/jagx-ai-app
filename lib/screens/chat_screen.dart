import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/ai.dart';
import '../core/auth.dart';
import '../core/export_doc.dart';
import '../core/device_apps.dart';
import '../core/device_contacts.dart';
import '../core/device_share.dart';
import '../core/models.dart';
import '../core/profile.dart';
import '../core/theme.dart';
import '../widgets/empty_chat.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  late TabController _tabs;
  final _model = Models.fast;
  final List<_Msg> _messages = [];
  bool _loading = false;
  String? _streaming;
  String? _hello;
  String _displayName = 'JagX User';
  XFile? _pendingImage;
  PlatformFile? _pendingFile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
    _loadMeta();
    _loadHistory();
    _loadSharedContent();
  }

  Future<void> _loadMeta() async {
    final n = await Profile.name();
    final dn = await Auth.displayName();
    setState(() {
      _displayName =
          (n != null && n.isNotEmpty) ? n : (dn ?? 'JagX User');
      _hello = n == null || n.isEmpty ? null : '${Profile.greeting()}, $n';
    });
  }

  Future<void> _loadHistory() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('jx_chat_history');
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List;
      setState(() {
        _messages
          ..clear()
          ..addAll(list.map((e) => _Msg(
                e['text'] as String? ?? '',
                e['user'] as bool? ?? false,
                imagePath: e['imagePath'] as String?,
                fileName: e['fileName'] as String?,
              )));
      });
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      'jx_chat_history',
      jsonEncode(
        _messages.map((m) => {
          'text': m.text,
          'user': m.user,
          'imagePath': m.imagePath,
          'fileName': m.fileName,
        }).toList(),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadSharedContent();
  }

  Future<void> _loadSharedContent() async {
    final shared = await DeviceShare.takeSharedContent();
    if (!mounted || shared == null) return;
    final parts = <String>[
      if ((shared['subject'] ?? '').trim().isNotEmpty) shared['subject']!.trim(),
      if ((shared['text'] ?? '').trim().isNotEmpty) shared['text']!.trim(),
      if ((shared['fileText'] ?? '').trim().isNotEmpty) shared['fileText']!.trim(),
      if ((shared['fileName'] ?? '').trim().isNotEmpty &&
          (shared['fileText'] ?? '').trim().isEmpty)
        '[Shared file: ${shared['fileName']}]',
    ];
    if (parts.isEmpty) return;
    final incoming = parts.join('\n\n');
    setState(() {
      _controller.text = _controller.text.trim().isEmpty
          ? incoming
          : '${_controller.text.trim()}\n\n$incoming';
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    });
    _toast('Shared content added to your draft. Review it before sending.');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _attach() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Jx.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_outlined, color: Jx.text),
              title: const Text('Photo', style: TextStyle(color: Jx.text)),
              onTap: () async {
                Navigator.pop(ctx);
                final img = await ImagePicker()
                    .pickImage(source: ImageSource.gallery, imageQuality: 85);
                if (img != null) {
                  setState(() {
                    _pendingImage = img;
                    _pendingFile = null;
                  });
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined, color: Jx.text),
              title: const Text('Camera', style: TextStyle(color: Jx.text)),
              onTap: () async {
                Navigator.pop(ctx);
                final img = await ImagePicker()
                    .pickImage(source: ImageSource.camera, imageQuality: 85);
                if (img != null) {
                  setState(() {
                    _pendingImage = img;
                    _pendingFile = null;
                  });
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.attach_file, color: Jx.text),
              title: const Text('File', style: TextStyle(color: Jx.text)),
              onTap: () async {
                Navigator.pop(ctx);
                final res = await FilePicker.platform.pickFiles();
                if (res != null && res.files.isNotEmpty) {
                  setState(() {
                    _pendingFile = res.files.first;
                    _pendingImage = null;
                  });
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  // Local contacts are only read after Android permission is granted.
  Future<void> _searchDeviceContacts(String query) async {
    final allowed = await DeviceContacts.requestAccess();
    if (!mounted) return;
    if (!allowed) {
      _toast('Contacts permission was not granted. You can enable it in Android Settings.');
      return;
    }
    List<Map<String, String>> matches;
    try {
      matches = await DeviceContacts.search(query);
    } catch (_) {
      _toast('Could not search your phone contacts.');
      return;
    }
    if (!mounted) return;
    if (matches.isEmpty) {
      _toast('No matching contact was found.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Jx.card,
        title: Text('Contacts matching "$query"',
            style: const TextStyle(color: Jx.text)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: matches.length,
            separatorBuilder: (_, __) => const Divider(color: Jx.border),
            itemBuilder: (context, index) {
              final contact = matches[index];
              final details = [
                if ((contact['phones'] ?? '').isNotEmpty) contact['phones']!,
                if ((contact['email'] ?? '').isNotEmpty) contact['email']!,
              ].join('\n');
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(contact['name'] ?? 'Unknown',
                    style: const TextStyle(color: Jx.text)),
                subtitle: Text(details.isEmpty ? 'No phone or email saved' : details,
                    style: const TextStyle(color: Jx.muted)),
                trailing: (contact['phones'] ?? '').trim().isEmpty
                    ? null
                    : const Icon(Icons.chevron_right, color: Jx.muted),
                onTap: (contact['phones'] ?? '').trim().isEmpty
                    ? null
                    : () async {
                        final raw = contact['phones'] ?? '';
                        final numbers = raw.split(',').map((n) => n.trim())
                            .where((n) => n.isNotEmpty).toList();
                        if (numbers.length == 1) {
                          Navigator.pop(dialogContext);
                          await _showContactActions(contact['name'] ?? 'Contact', numbers.first);
                        } else {
                          final selected = await showDialog<String>(
                            context: dialogContext,
                            builder: (numberContext) => AlertDialog(
                              backgroundColor: Jx.card,
                              title: Text('Choose a number', style: const TextStyle(color: Jx.text)),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: numbers.map((number) => ListTile(
                                  title: Text(number, style: const TextStyle(color: Jx.text)),
                                  onTap: () => Navigator.pop(numberContext, number),
                                )).toList(),
                              ),
                            ),
                          );
                          if (selected != null && mounted) {
                            Navigator.pop(dialogContext);
                            await _showContactActions(contact['name'] ?? 'Contact', selected);
                          }
                        }
                      },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showContactActions(String name, String number) async {
    if (!mounted) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Jx.card,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(name, style: const TextStyle(color: Jx.text, fontWeight: FontWeight.w600)),
              subtitle: Text(number, style: const TextStyle(color: Jx.muted)),
            ),
            ListTile(
              leading: const Icon(Icons.call_outlined, color: Jx.text),
              title: const Text('Call', style: TextStyle(color: Jx.text)),
              subtitle: const Text('Open your phone app; you confirm the call.', style: TextStyle(color: Jx.muted)),
              onTap: () => Navigator.pop(sheetContext, 'call'),
            ),
            ListTile(
              leading: const Icon(Icons.sms_outlined, color: Jx.text),
              title: const Text('Text message', style: TextStyle(color: Jx.text)),
              subtitle: const Text('Open an SMS draft; nothing is sent automatically.', style: TextStyle(color: Jx.muted)),
              onTap: () => Navigator.pop(sheetContext, 'sms'),
            ),
            ListTile(
              leading: const Icon(Icons.chat_outlined, color: Jx.text),
              title: const Text('WhatsApp', style: TextStyle(color: Jx.text)),
              subtitle: const Text('Open a WhatsApp chat if installed and supported.', style: TextStyle(color: Jx.muted)),
              onTap: () => Navigator.pop(sheetContext, 'whatsapp'),
            ),
          ],
        ),
      ),
    );
    if (action == null) return;
    try {
      Uri uri;
      if (action == 'call') {
        uri = Uri(scheme: 'tel', path: number);
      } else if (action == 'sms') {
        uri = Uri(scheme: 'sms', path: number);
      } else {
        final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
        if (digits.isEmpty) {
          _toast('This contact number cannot be used for WhatsApp.');
          return;
        }
        uri = Uri.https('wa.me', '/$digits');
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        _toast('That action is not available on this device.');
      }
    } catch (_) {
      if (mounted) _toast('Could not open the selected phone app.');
    }
  }

  Future<void> _send([String? override]) async {
    final text = (override ?? _controller.text).trim();
    final hasAttach = _pendingImage != null || _pendingFile != null;
    final contactMatch = RegExp(
      r'^(?:find|search|look up) (?:a )?contacts?(?: named)? (.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (contactMatch != null && !hasAttach) {
      setState(() {
        _messages.add(_Msg(text, true));
        _controller.clear();
      });
      await _searchDeviceContacts(contactMatch.group(1)!.trim());
      await _saveHistory();
      return;
    }
    if ((text.isEmpty && !hasAttach) || _loading) return;

    // Explicit device actions are handled locally; app names are never uploaded.
    final openLinkMatch = RegExp(
      r'^(?:open|launch)\s+(?:this\s+)?(?:link\s+)?(https?://\S+)$',
      caseSensitive: false,
    ).firstMatch(text);
    final openAppMatch = RegExp(
      r'^(?:open|launch)\s+(?:the\s+)?(?:app\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (!hasAttach && (openLinkMatch != null || openAppMatch != null)) {
      final result = openLinkMatch != null
          ? await DeviceApps.openLink(openLinkMatch.group(1)!)
          : await DeviceApps.openApp(openAppMatch!.group(1)!);
      if (!mounted) return;
      setState(() {
        _messages.add(_Msg(text, true));
        _messages.add(_Msg(result, false));
        _controller.clear();
      });
      await _saveHistory();
      _scrollDown();
      return;
    }

    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
,
      caseSensitive: false,
    ).firstMatch(text);
    final openAppMatch = RegExp(
      r'^(?:open|launch)\\s+(?:the\\s+)?(?:app\\s+)?(.+)
    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
,
      caseSensitive: false,
    ).firstMatch(text);
    if (!hasAttach && (openLinkMatch != null || openAppMatch != null)) {
      final result = openLinkMatch != null
          ? await DeviceApps.openLink(openLinkMatch.group(1)!)
          : await DeviceApps.openApp(openAppMatch!.group(1)!);
      if (!mounted) return;
      setState(() {
        _messages.add(_Msg(text, true));
        _messages.add(_Msg(result, false));
        _controller.clear();
      });
      await _saveHistory();
      _scrollDown();
      return;
    }

    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
,
      caseSensitive: false,
    ).firstMatch(text);
    if (contactMatch != null && _pendingImage == null && _pendingFile == null) {
      setState(() {
        _messages.add(_Msg(text, true));
        _controller.clear();
      });
      await _searchDeviceContacts(contactMatch.group(1)!.trim());
      await _saveHistory();
      return;
    }
    final hasAttach = _pendingImage != null || _pendingFile != null;
    if ((text.isEmpty && !hasAttach) || _loading) return;

    // Explicit device actions are handled locally; app names are never uploaded.
    final openLinkMatch = RegExp(
      r'^(?:open|launch)\s+(?:this\s+)?(?:link\s+)?(https?://\S+)$',
      caseSensitive: false,
    ).firstMatch(text);
    final openAppMatch = RegExp(
      r'^(?:open|launch)\s+(?:the\s+)?(?:app\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (!hasAttach && (openLinkMatch != null || openAppMatch != null)) {
      final result = openLinkMatch != null
          ? await DeviceApps.openLink(openLinkMatch.group(1)!)
          : await DeviceApps.openApp(openAppMatch!.group(1)!);
      if (!mounted) return;
      setState(() {
        _messages.add(_Msg(text, true));
        _messages.add(_Msg(result, false));
        _controller.clear();
      });
      await _saveHistory();
      _scrollDown();
      return;
    }

    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
,
      caseSensitive: false,
    ).firstMatch(text);
    final openAppMatch = RegExp(
      r'^(?:open|launch)\\s+(?:the\\s+)?(?:app\\s+)?(.+)
    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
,
      caseSensitive: false,
    ).firstMatch(text);
    if (!hasAttach && (openLinkMatch != null || openAppMatch != null)) {
      final result = openLinkMatch != null
          ? await DeviceApps.openLink(openLinkMatch.group(1)!)
          : await DeviceApps.openApp(openAppMatch!.group(1)!);
      if (!mounted) return;
      setState(() {
        _messages.add(_Msg(text, true));
        _messages.add(_Msg(result, false));
        _controller.clear();
      });
      await _saveHistory();
      _scrollDown();
      return;
    }

    final isBuild = _tabs.index == 1;
    var userLine = text;
    if (_pendingImage != null) {
      userLine = text.isEmpty
          ? '[Image: ${_pendingImage!.name}]'
          : '$text\n[Image: ${_pendingImage!.name}]';
    } else if (_pendingFile != null) {
      userLine = text.isEmpty
          ? '[File: ${_pendingFile!.name}]'
          : '$text\n[File: ${_pendingFile!.name}]';
    }

    var promptText = userLine;
    if (_pendingImage != null) {
      promptText += '\n\n[Image attachment: ${_pendingImage!.name}. The current chat API accepts text only and has not received image pixels. Do not claim to see the image; explain this limitation and ask for a supported image upload if visual analysis is required.]';
    }
    if (_pendingFile != null) {
      final file = _pendingFile!;
      final extension = (file.extension ?? '').toLowerCase();
      const textExtensions = {'txt','md','csv','json','yaml','yml','xml','html','css','js','ts','dart','py','java','kt','sql','sh','log','toml','ini','env'};
      if (textExtensions.contains(extension) && file.path != null) {
        try {
          final contents = await File(file.path!).readAsString();
          promptText += '\n\n[Attached text file: ${file.name}]\n${contents.substring(0, contents.length > 12000 ? 12000 : contents.length)}\n[End attached file]';
        } catch (_) {
          promptText += '\n\n[File attached: ${file.name}; the app could not read its text content.]';
        }
      } else {
        promptText += '\n\n[File attached: ${file.name}. The current chat API does not receive binary file bytes, so do not claim to have read its contents.]';
      }
    }
    if (_wantsBook(text)) {
      promptText += '\\n\\nWrite the full content in plain text. No markdown bold stars.';
    }

    setState(() {
      _messages.add(_Msg(userLine, true,
          imagePath: _pendingImage?.path, fileName: _pendingFile?.name));
      _controller.clear();
      _pendingImage = null;
      _pendingFile = null;
      _loading = true;
      _streaming = '';
    });
    _scrollDown();

    final history = <Map<String, String>>[
      for (final m in _messages)
        if (m != _messages.last)
          {'role': m.user ? 'user' : 'assistant', 'content': m.text},
      {'role': 'user', 'content': promptText},
    ];

    final modelId = isBuild ? 'forge' : _model.id;
    final reply = await Ai.chat(modelId: modelId, messages: history);

    var built = '';
    const step = 28;
    for (var i = 0; i < reply.length; i += step) {
      built = reply.substring(0, (i + step).clamp(0, reply.length));
      setState(() => _streaming = built);
      await Future.delayed(const Duration(milliseconds: 2));
    }

    setState(() {
      _messages.add(_Msg(reply, false));
      _streaming = null;
      _loading = false;
    });
    await _saveHistory();
    _scrollDown();
  }

  bool _wantsBook(String text) {
    final t = text.toLowerCase();
    return t.contains('story') ||
        t.contains('book') ||
        t.contains('chapter') ||
        t.contains('pdf') ||
        t.contains('essay') ||
        t.contains('novel');
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: Jx.card),
    );
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _newChat() async {
    setState(() {
      _messages.clear();
      _streaming = null;
      _pendingImage = null;
      _pendingFile = null;
    });
    final p = await SharedPreferences.getInstance();
    await p.remove('jx_chat_history');
    await Ai.resetCurrentConversation();
  }

  Future<void> _exportPdf(_Msg m) async {
    try {
      _toast('Building PDF…');
      await ExportDoc.sharePdf(title: 'JagX export', body: m.text);
    } catch (_) {
      _toast('Could not export PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBuild = _tabs.index == 1;

    return Scaffold(
      backgroundColor: Jx.bg,
      drawer: Drawer(
        backgroundColor: Jx.surface,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Jx.cardHover,
                  child: Text(
                    _displayName.isNotEmpty
                        ? _displayName[0].toUpperCase()
                        : 'J',
                    style: const TextStyle(color: Jx.text),
                  ),
                ),
                title: Text(_displayName,
                    style: const TextStyle(
                        color: Jx.text, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
              const Divider(color: Jx.border),
              ListTile(
                leading: const Icon(Icons.edit_outlined, color: Jx.muted),
                title: const Text('New chat', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  _newChat();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined, color: Jx.muted),
                title: const Text('JagX Bot', style: TextStyle(color: Jx.text)),
                subtitle: const Text('Multi-agent team',
                    style: TextStyle(color: Jx.dim, fontSize: 12)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/bot');
                },
              ),
              ListTile(
                leading: const Icon(Icons.hub_outlined, color: Jx.muted),
                title:
                    const Text('Connectors', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/connectors');
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings_outlined, color: Jx.muted),
                title:
                    const Text('Settings', style: TextStyle(color: Jx.text)),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/settings');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: Jx.bg,
        titleSpacing: 0,
        title: TabBar(
          controller: _tabs,
          indicatorColor: Jx.accentSoft,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: Jx.text,
          unselectedLabelColor: Jx.dim,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          tabs: const [Tab(text: 'Ask'), Tab(text: 'Build')],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Jx.muted),
            onPressed: _newChat,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty && _streaming == null
                ? EmptyChat(
                    mode: isBuild ? 2 : 0,
                    hello: _hello,
                    onPrompt: (prompt) {
                      setState(() {
                        _controller.text = prompt;
                        _controller.selection = TextSelection.collapsed(
                          offset: prompt.length,
                        );
                      });
                      _inputFocus.requestFocus();
                    },
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    children: [
                      ..._messages.map((m) => _Bubble(
                            m,
                            onExport: m.user || m.text.length < 80
                                ? null
                                : () => _exportPdf(m),
                          )),
                      if (_streaming != null)
                        _Bubble(_Msg(_streaming!, false), streaming: true),
                      if (_loading && _streaming == null)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, top: 8),
                          child: JagxMark(size: 26, color: Color(0xFF5A5A5A)),
                        ),
                    ],
                  ),
          ),
          if (_pendingImage != null || _pendingFile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  if (_pendingImage != null)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_pendingImage!.path),
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _pendingImage = null),
                            child: const CircleAvatar(
                              radius: 10,
                              backgroundColor: Colors.black87,
                              child: Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_pendingFile != null)
                    Chip(
                      backgroundColor: Jx.card,
                      label: Text(_pendingFile!.name,
                          style:
                              const TextStyle(color: Jx.text, fontSize: 12)),
                      onDeleted: () => setState(() => _pendingFile = null),
                    ),
                ],
              ),
            ),
          // Grok-style single box: text + (+ Fast send) all inside
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: Jx.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Jx.border),
                ),
                padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: Jx.text, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: isBuild
                            ? 'Describe the outcome you want to build…'
                            : 'Tell JagX what you’re working on…',
                        hintStyle: const TextStyle(color: Jx.dim),
                        border: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _attach,
                          icon: const Icon(Icons.add, color: Jx.muted, size: 22),
                          visualDensity: VisualDensity.compact,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Jx.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt, size: 14, color: Jx.muted),
                              SizedBox(width: 4),
                              Text('Fast',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Jx.muted,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Material(
                          color: Jx.accent,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          child: InkWell(
                            customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            onTap: _loading ? null : () => _send(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_upward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  _Msg(this.text, this.user, {this.imagePath, this.fileName});
  final String text;
  final bool user;
  final String? imagePath;
  final String? fileName;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.msg, {this.streaming = false, this.onExport});
  final _Msg msg;
  final bool streaming;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: msg.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        decoration: BoxDecoration(
          color: msg.user ? Jx.userBubble : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.imagePath != null) ...[
              GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  barrierColor: Colors.black.withOpacity(0.94),
                  builder: (context) => Dialog(
                    backgroundColor: const Color(0xFF101211),
                    insetPadding: const EdgeInsets.all(12),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 6,
                            panEnabled: true,
                            child: Center(
                              child: Image.file(
                                File(msg.imagePath!),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Text(
                                  'This image is no longer available on this device.',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton(
                            tooltip: 'Close image',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(msg.imagePath!),
                    width: 180,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 180,
                      height: 90,
                      alignment: Alignment.center,
                      color: Jx.card,
                      child: const Text('Image unavailable',
                          style: TextStyle(color: Jx.muted, fontSize: 12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (msg.text.isNotEmpty)
              SelectableText(
                msg.text,
                style:
                    const TextStyle(color: Jx.text, fontSize: 15, height: 1.5),
              ),
            if (!msg.user && !streaming)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onExport != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Save PDF',
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Jx.dim),
                      onPressed: onExport,
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy, size: 15, color: Jx.dim),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: msg.text)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
