import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/message.dart';
import '../../services/chat_service.dart';

class ChatScreen extends StatefulWidget {
  final String propertyId;
  final String? unitId;
  final String landlordId;
  final String otherUserName;

  const ChatScreen({
    super.key,
    required this.propertyId,
    this.unitId,
    required this.landlordId,
    required this.otherUserName,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<Message> _messages = [];

  String? _conversationId;
  bool _loading = true;
  bool _sending = false;
  Message? _replyingTo;
  Message? _editingMessage;

  String get _currentUserId {
    final id = _chatService.currentUserId;

    if (id == null) {
      throw Exception('You must be logged in to chat.');
    }

    return id;
  }

  @override
  void initState() {
    super.initState();
    _initializeChat();
  }

  Future<void> _initializeChat() async {
    try {
      final conversationId = await _chatService.getOrCreateConversation(
        propertyId: widget.propertyId,
        unitId: widget.unitId,
        landlordId: widget.landlordId,
      );

      if (!mounted) return;

      setState(() {
        _conversationId = conversationId;
      });

      await _loadMessages(conversationId);
      _subscribeToMessages(conversationId);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to open chat: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _loadMessages(String conversationId) async {
    try {
      final messages = await _chatService.getMessages(
        conversationId: conversationId,
      );

      if (!mounted) return;

      setState(() {
        _messages = messages;
        _loading = false;
      });

      _scrollToBottom();
      _markIncomingMessagesRead(messages);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to load messages: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _subscribeToMessages(String conversationId) {
    _chatService.subscribeToMessages(conversationId: conversationId).listen((
      message,
    ) {
      if (!mounted) return;

      setState(() {
        final index = _messages.indexWhere(
          (existing) => existing.id == message.id,
        );
        if (index < 0) {
          _messages.add(message);
        } else {
          _messages[index] = message;
        }
        _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      });

      _scrollToBottom();

      if (message.senderId != _currentUserId) {
        _markIncomingMessagesRead([message]);
      }
    });
  }

  void _markIncomingMessagesRead(Iterable<Message> messages) {
    for (final message in messages) {
      if (message.receiverId != _currentUserId || message.status == 'read') {
        continue;
      }
      unawaited(
        _chatService.markRead(message.id).catchError((error) {
          debugPrint('Failed to mark chat message as read: $error');
        }),
      );
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();

    if (text.isEmpty || _sending) {
      return;
    }

    final conversationId = _conversationId;

    if (conversationId == null) {
      return;
    }

    _messageController.clear();

    setState(() {
      _sending = true;
    });

    try {
      if (_editingMessage != null) {
        await _chatService.editMessage(
          messageId: _editingMessage!.id,
          newMessage: text,
        );
        final index = _messages.indexWhere((item) => item.id == _editingMessage!.id);
        if (index >= 0 && mounted) {
          setState(() {
            _messages[index] = Message(
              id: _editingMessage!.id,
              conversationId: _editingMessage!.conversationId,
              senderId: _editingMessage!.senderId,
              receiverId: _editingMessage!.receiverId,
              status: _editingMessage!.status,
              content: text,
              contentType: _editingMessage!.contentType,
              createdAt: _editingMessage!.createdAt,
              deletedForEveryone: false,
              replyToMessageId: _editingMessage!.replyToMessageId,
              editedAt: DateTime.now(),
            );
          });
        }
      } else {
        await _chatService.sendMessage(
          conversationId: conversationId,
          receiverId: widget.landlordId,
          message: text,
          replyToMessageId: _replyingTo?.id,
        );
      }
      if (mounted) setState(() { _replyingTo = null; _editingMessage = null; });
    } catch (e) {
      if (!mounted) return;

      _messageController.text = text;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send message: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
        });
      }
    }
  }

  void _replyToMessage(Message message) {
    setState(() {
      _editingMessage = null;
      _replyingTo = message;
      _messageController.clear();
    });
  }

  void _editMessage(Message message) {
    setState(() {
      _replyingTo = null;
      _editingMessage = message;
      _messageController.text = message.content;
    });
  }

  Future<void> _deleteMessage(Message message, String scope) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete message?'),
        content: Text(
          scope == 'for_everyone'
              ? 'Delete this message for both people? This is available for 15 minutes after sending.'
              : 'Remove this message from your view only?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _chatService.deleteMessage(messageId: message.id, scope: scope);
      if (!mounted) return;
      setState(() {
        if (scope == 'for_me') {
          _messages.removeWhere((item) => item.id == message.id);
        } else {
          final index = _messages.indexWhere((item) => item.id == message.id);
          if (index >= 0) {
            _messages[index] = Message(
              id: message.id,
              conversationId: message.conversationId,
              senderId: message.senderId,
              receiverId: message.receiverId,
              status: message.status,
              content: 'This message was deleted',
              contentType: message.contentType,
              createdAt: message.createdAt,
              deletedForEveryone: true,
            );
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $e')),
      );
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _chatService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.otherUserName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                ? Center(
                    child: Text(
                      'Send a message to start chatting',
                      style: TextStyle(color: Colors.grey.shade500),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final message = _messages[index];

                      final isMe = message.senderId == _currentUserId;

                      return _messageBubble(message, isMe, isDark);
                    },
                  ),
          ),
          if (_replyingTo != null || _editingMessage != null)
            _buildReplyEditBanner(isDark),
          _buildMessageInput(isDark),
        ],
      ),
    );
  }

  Widget _buildReplyEditBanner(bool isDark) {
    final target = _editingMessage ?? _replyingTo!;
    final editing = _editingMessage != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      color: isDark ? Colors.grey.shade900 : Colors.grey.shade100,
      child: Row(
        children: [
          Icon(editing ? Icons.edit : Icons.reply, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(editing ? 'Editing message' : 'Replying to message',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(target.content, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel',
            onPressed: () => setState(() {
              _replyingTo = null;
              _editingMessage = null;
              _messageController.clear();
            }),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageInput(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey.shade900 : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 4,
            offset: const Offset(0, -1),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            IconButton(icon: const Icon(Icons.attach_file), onPressed: () {}),
            Expanded(
              child: TextField(
                controller: _messageController,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
                decoration: InputDecoration(
                  hintText: 'Type a message...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  fillColor: isDark
                      ? Colors.grey.shade800
                      : Colors.grey.shade100,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 24,
              child: IconButton(
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
                onPressed: _sending ? null : _sendMessage,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messageBubble(Message message, bool isMe, bool isDark) {
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
        decoration: BoxDecoration(
          color: isMe
              ? Theme.of(context).colorScheme.primary
              : isDark
              ? Colors.grey.shade800
              : Colors.grey.shade100,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isMe ? 18 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 18),
          ),
        ),
        child: Column(
          crossAxisAlignment: isMe
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (message.replyToMessageId != null)
              _buildQuotedMessage(message.replyToMessageId!, isMe),
            if (message.editedAt != null)
              const Padding(
                padding: EdgeInsets.only(bottom: 3),
                child: Text('(edited)', style: TextStyle(color: Colors.white70, fontSize: 10)),
              ),
            Text(
              message.content,
              style: TextStyle(
                color: isMe
                    ? Colors.white
                    : isDark
                    ? Colors.white
                    : Colors.black87,
                fontSize: 15,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTime(message.createdAt),
                  style: TextStyle(
                    color: isMe ? Colors.white70 : Colors.grey.shade500,
                    fontSize: 10,
                  ),
                ),
                if (!message.deletedForEveryone)
                  PopupMenuButton<String>(
                    tooltip: 'Message options',
                    padding: EdgeInsets.zero,
                    iconSize: 17,
                    icon: Icon(
                      Icons.more_horiz,
                      color: isMe ? Colors.white70 : Colors.grey.shade500,
                    ),
                    onSelected: (action) {
                      if (action == 'reply') _replyToMessage(message);
                      if (action == 'edit') _editMessage(message);
                      if (action == 'for_me' || action == 'for_everyone') {
                        _deleteMessage(message, action);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'reply', child: Text('Reply')),
                      if (isMe &&
                          !message.deletedForEveryone &&
                          DateTime.now().toUtc().difference(message.createdAt.toUtc()) <= const Duration(minutes: 15))
                        const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      const PopupMenuItem(
                        value: 'for_me',
                        child: Text('Delete for me'),
                      ),
                      if (isMe &&
                          DateTime.now().toUtc().difference(
                                message.createdAt.toUtc(),
                              ) <= const Duration(minutes: 15))
                        const PopupMenuItem(
                          value: 'for_everyone',
                          child: Text('Delete for everyone'),
                        ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuotedMessage(String replyId, bool isMe) {
    Message? original;
    for (final item in _messages) {
      if (item.id == replyId) { original = item; break; }
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isMe ? Colors.black.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: isMe ? Colors.white70 : Theme.of(context).colorScheme.primary, width: 3)),
      ),
      child: Text(
        original?.content ?? 'Original message',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: isMe ? Colors.white70 : Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.hour >= 12 ? 'PM' : 'AM';

    return '$hour:$minute $period';
  }
}
