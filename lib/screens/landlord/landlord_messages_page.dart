import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/landlord.dart';

class LandlordMessagesPage extends StatefulWidget {
  final Landlord landlord;

  const LandlordMessagesPage({
    super.key,
    required this.landlord,
  });

  @override
  State<LandlordMessagesPage> createState() =>
      _LandlordMessagesPageState();
}

class _LandlordMessagesPageState extends State<LandlordMessagesPage> {
  final SupabaseClient _supabase = Supabase.instance.client;

  final TextEditingController _searchController = TextEditingController();

  List<ChatContact> _contacts = [];

  String _search = '';
  bool _loading = true;
  bool _refreshingContacts = false;
  String? _error;
  RealtimeChannel? _inboxChannel;

  String get _currentUserId => _supabase.auth.currentUser?.id ?? '';

  String get _propertyId => widget.landlord.propertyId.trim();

  @override
  void initState() {
    super.initState();

    debugPrint(
      'LANDLORD MESSAGES: initState '
      'landlord=${widget.landlord.fullName} '
      'landlordId=${widget.landlord.id} '
      'property=${widget.landlord.propertyName} '
      'propertyId=$_propertyId '
      'currentUser=$_currentUserId',
    );

    unawaited(_initializeInbox());
  }

  Future<void> _initializeInbox() async {
    await _loadContacts();
    _subscribeToInboxUpdates();
  }

  @override
  void dispose() {
    _searchController.dispose();
    final channel = _inboxChannel;
    if (channel != null) {
      unawaited(_supabase.removeChannel(channel));
    }
    super.dispose();
  }

  void _subscribeToInboxUpdates() {
    if (_currentUserId.isEmpty) return;
    _inboxChannel = _supabase
        .channel('jumaa_landlord_inbox_$_currentUserId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = payload.newRecord;
            if (row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_markMessageDelivered(row['id']?.toString() ?? ''));
            }
            if (row['sender_id']?.toString() == _currentUserId ||
                row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_refreshContacts());
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = payload.newRecord;
            if (row['sender_id']?.toString() == _currentUserId ||
                row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_refreshContacts());
            }
          },
        )
        .subscribe();
  }

  Future<void> _markMessageDelivered(String messageId) async {
    if (messageId.isEmpty || _currentUserId.isEmpty) return;
    try {
      await _supabase
          .from('messages')
          .update({
            'status': 'delivered',
            'delivered_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .eq('receiver_id', _currentUserId)
          .eq('status', 'sent');
    } catch (e) {
      debugPrint('LANDLORD INBOX DELIVERY RECEIPT ERROR: $e');
    }
  }

  Future<void> _refreshContacts() async {
    if (!mounted || _refreshingContacts) return;
    _refreshingContacts = true;
    try {
      await _loadContacts();
    } finally {
      _refreshingContacts = false;
    }
  }

  Future<void> _loadContacts() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    if (_currentUserId.isEmpty) {
      debugPrint('LANDLORD MESSAGES: No authenticated user.');

      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = 'Your session has expired. Please log in again.';
      });

      return;
    }

    if (_propertyId.isEmpty) {
      debugPrint('LANDLORD MESSAGES: Property ID is empty.');

      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = 'No property is assigned to this landlord.';
      });

      return;
    }

    try {
      debugPrint(
        'LANDLORD MESSAGES: loading contacts for property=$_propertyId',
      );

      // ------------------------------------------------------------
      // LOAD PROPERTY + OWNER
      // ------------------------------------------------------------
      final propertyRows = await _supabase
          .from('properties')
          .select('id, name, owner_id, landlord_id')
          .eq('id', _propertyId)
          .limit(1);

      if (propertyRows.isEmpty) {
        throw Exception('Property not found.');
      }

      final property = propertyRows.first;
      final ownerId = property['owner_id']?.toString() ?? '';
      final assignedLandlordId =
          property['landlord_id']?.toString() ?? '';

      if (assignedLandlordId != _currentUserId) {
        throw Exception(
          'This account is no longer assigned to manage this property.',
        );
      }

      debugPrint(
        'LANDLORD MESSAGES: property=${property['name']} '
        'ownerId=$ownerId '
        'landlordId=${property['landlord_id']}',
      );

      // ------------------------------------------------------------
      // LOAD ALL TENANTS
      // ------------------------------------------------------------
      final tenantRows = await _supabase
          .from('tenants')
          .select(
            'id, auth_user_id, full_name, email, phone, '
            'property_id, unit_id, account_status',
          )
          .eq('property_id', _propertyId)
          .order('full_name');

      debugPrint(
        'LANDLORD MESSAGES: loaded ${tenantRows.length} tenants',
      );

      // ------------------------------------------------------------
      // LOAD ALL CONVERSATIONS FOR THIS PROPERTY
      // ------------------------------------------------------------
      final conversationRows = await _supabase
          .from('conversations')
          .select('id, property_id, unit_id, created_at')
          .eq('property_id', _propertyId)
          .order('created_at', ascending: false);

      debugPrint(
        'LANDLORD MESSAGES: loaded '
        '${conversationRows.length} conversations',
      );

      // conversation_id -> participant profile IDs
      final Map<String, Set<String>> conversationParticipants = {};

      for (final conversation in conversationRows) {
        final conversationId = conversation['id']?.toString() ?? '';

        if (conversationId.isEmpty) continue;

        try {
          final participants = await _supabase
              .from('conversation_participants')
              .select('profile_id')
              .eq('conversation_id', conversationId);

          conversationParticipants[conversationId] = participants
              .map<String>(
                (row) => row['profile_id']?.toString() ?? '',
              )
              .where((id) => id.isNotEmpty)
              .toSet();
        } catch (e) {
          debugPrint(
            'LANDLORD MESSAGES: participant lookup failed '
            'conversation=$conversationId error=$e',
          );
        }
      }

      // ------------------------------------------------------------
      // HELPERS: LATEST MESSAGE AND UNREAD STATE
      // ------------------------------------------------------------
      Future<String> latestMessage(String? conversationId) async {
        if (conversationId == null || conversationId.isEmpty) {
          return '';
        }

        try {
          final rows = await _supabase
              .from('messages')
              .select('message, created_at, sender_id')
              .eq('conversation_id', conversationId)
              .order('created_at', ascending: false)
              .limit(1);

          if (rows.isNotEmpty) {
            return rows.first['message']?.toString() ?? '';
          }
        } catch (e) {
          debugPrint(
            'LANDLORD MESSAGES: latest message lookup failed '
            'conversation=$conversationId error=$e',
          );
        }

        return '';
      }

      Future<bool> hasUnreadMessages(String? conversationId) async {
        if (conversationId == null || conversationId.isEmpty) return false;
        try {
          final rows = await _supabase
              .from('messages')
              .select('id')
              .eq('conversation_id', conversationId)
              .eq('receiver_id', _currentUserId)
              .inFilter('status', ['sent', 'delivered'])
              .limit(1);
          return rows.isNotEmpty;
        } catch (e) {
          debugPrint('LANDLORD MESSAGES: unread lookup failed: $e');
          return false;
        }
      }

      final contacts = <ChatContact>[];

      // ------------------------------------------------------------
      // ADD PROPERTY OWNER
      // ------------------------------------------------------------
      if (ownerId.isNotEmpty && ownerId != _currentUserId) {
        String ownerName = 'Property Owner';
        String ownerEmail = '';
        String ownerPhone = '';

        try {
          final ownerRows = await _supabase
              .from('profiles')
              .select('id, full_name, email, phone')
              .eq('id', ownerId)
              .limit(1);

          if (ownerRows.isNotEmpty) {
            final owner = ownerRows.first;

            final profileName =
                owner['full_name']?.toString().trim() ?? '';

            if (profileName.isNotEmpty) {
              ownerName = profileName;
            }

            ownerEmail = owner['email']?.toString() ?? '';
            ownerPhone = owner['phone']?.toString() ?? '';
          }
        } catch (e) {
          debugPrint(
            'LANDLORD MESSAGES: owner profile lookup failed: $e',
          );
        }

        String? ownerConversationId;

        for (final entry in conversationParticipants.entries) {
          final participantIds = entry.value;

          if (participantIds.length == 2 &&
              participantIds.contains(_currentUserId) &&
              participantIds.contains(ownerId)) {
            ownerConversationId = entry.key;
            break;
          }
        }

        final ownerLastMessage =
            await latestMessage(ownerConversationId);
        final ownerUnread = await hasUnreadMessages(ownerConversationId);

        contacts.add(
          ChatContact(
            id: ownerId,
            name: ownerName,
            type: 'Owner',
            unread: ownerUnread,
            conversationId: ownerConversationId,
            unitId: '',
            email: ownerEmail,
            phone: ownerPhone,
            lastMessage: ownerLastMessage,
          ),
        );

        debugPrint(
          'LANDLORD MESSAGES OWNER CONTACT: '
          'name=$ownerName '
          'ownerId=$ownerId '
          'conversationId=$ownerConversationId '
          'lastMessage=$ownerLastMessage',
        );
      }

      // ------------------------------------------------------------
      // ADD TENANTS
      // ------------------------------------------------------------
      for (final tenant in tenantRows) {
        final tenantAuthId =
            tenant['auth_user_id']?.toString() ?? '';
        final accountStatus =
            tenant['account_status']?.toString().trim().toLowerCase() ?? '';

        // Only active, linked tenant accounts may appear in the chat directory.
        if (tenantAuthId.isEmpty || accountStatus != 'active') {
          continue;
        }

        final tenantName =
            tenant['full_name']?.toString().trim().isNotEmpty == true
                ? tenant['full_name'].toString().trim()
                : 'Tenant';

        final unitId = tenant['unit_id']?.toString() ?? '';

        String? conversationId;

        if (tenantAuthId.isNotEmpty) {
          for (final entry in conversationParticipants.entries) {
            final participantIds = entry.value;

            if (participantIds.length == 2 &&
                participantIds.contains(_currentUserId) &&
                participantIds.contains(tenantAuthId)) {
              conversationId = entry.key;
              break;
            }
          }
        }

        final lastMessage = await latestMessage(conversationId);
        final tenantUnread = await hasUnreadMessages(conversationId);

        contacts.add(
          ChatContact(
            id: tenantAuthId,
            name: tenantName,
            type: 'Tenant',
            unread: tenantUnread,
            conversationId: conversationId,
            unitId: unitId,
            email: tenant['email']?.toString() ?? '',
            phone: tenant['phone']?.toString() ?? '',
            lastMessage: lastMessage,
          ),
        );

        debugPrint(
          'LANDLORD MESSAGES TENANT CONTACT: '
          'name=$tenantName '
          'tenantAuthId=$tenantAuthId '
          'unitId=$unitId '
          'conversationId=$conversationId '
          'lastMessage=$lastMessage',
        );
      }

      if (!mounted) return;

      setState(() {
        _contacts = contacts;
        _loading = false;
      });

      debugPrint(
        'LANDLORD MESSAGES: loaded '
        '${contacts.length} total contacts '
        '(owner + tenants)',
      );
    } catch (e, stackTrace) {
      debugPrint('LANDLORD MESSAGES ERROR: $e');
      debugPrint('LANDLORD MESSAGES STACK: $stackTrace');

      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = 'Unable to load your messages. Please try again.';
      });
    }
  }

  List<ChatContact> get filteredContacts {
    final query = _search.trim().toLowerCase();

    if (query.isEmpty) {
      return _contacts;
    }

    return _contacts.where((contact) {
      return contact.name.toLowerCase().contains(query) ||
          contact.email.toLowerCase().contains(query) ||
          contact.unitId.toLowerCase().contains(query);
    }).toList();
  }

  Future<void> _openChat(ChatContact contact) async {
    if (contact.id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This contact does not have a valid account.'),
          behavior: SnackBarBehavior.floating,
        ),
      );

      return;
    }

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LandlordChatPage(
          landlord: widget.landlord,
          contact: contact,
        ),
      ),
    );

    /*
     * Refresh the conversation preview when returning from chat.
     */
    if (result == true && mounted) {
      await _loadContacts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Messages',
          style: TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadContacts,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              18,
              12,
              18,
              10,
            ),
            child: TextField(
              controller: _searchController,
              onChanged: (value) {
                setState(() {
                  _search = value;
                });
              },
              decoration: InputDecoration(
                hintText: 'Search tenants',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();

                          setState(() {
                            _search = '';
                          });
                        },
                      )
                    : null,
              ),
            ),
          ),
          Expanded(
            child: _buildBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 60,
                color: Colors.grey.shade500,
              ),
              const SizedBox(height: 15),
              Text(
                _error!,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _loadContacts,
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    final contacts = filteredContacts;

    if (contacts.isEmpty) {
      return _emptyState();
    }

    return RefreshIndicator(
      onRefresh: _loadContacts,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 4,
        ),
        itemCount: contacts.length,
        itemBuilder: (context, index) {
          return _contactTile(contacts[index]);
        },
      ),
    );
  }

  Widget _contactTile(ChatContact contact) {
    final initial = contact.name.trim().isNotEmpty
        ? contact.name.trim().substring(0, 1).toUpperCase()
        : 'T';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 6,
        ),
        leading: CircleAvatar(
          radius: 24,
          child: Text(
            initial,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        title: Text(
          contact.name,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: contact.lastMessage.isNotEmpty
            ? Text(
                contact.lastMessage,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : Text(
                contact.type == 'Owner'
                    ? 'Property Owner'
                    : contact.unitId.isNotEmpty
                        ? 'Tenant • Unit ${contact.unitId}'
                        : 'Tenant',
              ),
        trailing: contact.unread
            ? Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.red,
                ),
              )
            : const Icon(Icons.chevron_right),
        onTap: () => _openChat(contact),
      ),
    );
  }

  Widget _emptyState() {
    final searching = _search.trim().isNotEmpty;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_outline,
              size: 65,
              color: Colors.grey.shade500,
            ),
            const SizedBox(height: 15),
            Text(
              searching
                  ? 'No contact found'
                  : 'No messages yet',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              searching
                  ? 'Try searching with another name or unit.'
                  : 'Your property owner and assigned tenants will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.grey.shade600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatContact {
  final String id;
  final String name;
  final String type;
  final bool unread;
  final String? conversationId;
  final String unitId;
  final String email;
  final String phone;
  final String lastMessage;

  const ChatContact({
    required this.id,
    required this.name,
    required this.type,
    this.unread = false,
    this.conversationId,
    this.unitId = '',
    this.email = '',
    this.phone = '',
    this.lastMessage = '',
  });
}

class LandlordChatPage extends StatefulWidget {
  final Landlord landlord;
  final ChatContact contact;

  const LandlordChatPage({
    super.key,
    required this.landlord,
    required this.contact,
  });

  @override
  State<LandlordChatPage> createState() => _LandlordChatPageState();
}

class _LandlordChatPageState extends State<LandlordChatPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<ChatMessage> _messages = [];
  String? _conversationId;
  RealtimeChannel? _messageChannel;

  bool _loading = true;
  bool _sending = false;
  ChatMessage? _replyingTo;
  ChatMessage? _editingMessage;
  String? _error;

  String get _currentUserId => _supabase.auth.currentUser?.id ?? '';
  String get _propertyId => widget.landlord.propertyId.trim();

  @override
  void initState() {
    super.initState();
    _conversationId = widget.contact.conversationId;
    _loadMessages();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    final channel = _messageChannel;
    if (channel != null) {
      unawaited(_supabase.removeChannel(channel));
    }
    super.dispose();
  }

  ChatMessage _messageFromRow(Map<String, dynamic> row) {
    return ChatMessage(
      id: row['id']?.toString() ?? '',
      senderId: row['sender_id']?.toString() ?? '',
      receiverId: row['receiver_id']?.toString() ?? '',
      conversationId: row['conversation_id']?.toString() ?? '',
      message: row['message']?.toString() ?? '',
      createdAt: DateTime.tryParse(row['created_at']?.toString() ?? '') ??
          DateTime.now(),
      status: row['status']?.toString() ?? 'sent',
      replyToMessageId: row['reply_to_message_id']?.toString(),
      editedAt: DateTime.tryParse(row['edited_at']?.toString() ?? ''),
    );
  }

  int _messageStatusRank(String status) {
    switch (status.toLowerCase()) {
      case 'read':
        return 2;
      case 'delivered':
        return 1;
      default:
        return 0;
    }
  }

  ChatMessage _withStatus(ChatMessage message, String status) {
    return ChatMessage(
      id: message.id,
      senderId: message.senderId,
      receiverId: message.receiverId,
      conversationId: message.conversationId,
      message: message.message,
      createdAt: message.createdAt,
      status: status,
      replyToMessageId: message.replyToMessageId,
      editedAt: message.editedAt,
    );
  }

  void _ensureRealtimeSubscription() {
    final conversationId = _conversationId;
    if (conversationId == null ||
        conversationId.isEmpty ||
        _messageChannel != null ||
        _currentUserId.isEmpty) {
      return;
    }

    _messageChannel = _supabase
        .channel('jumaa_landlord_chat_${conversationId}_$_currentUserId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['conversation_id']?.toString() != _conversationId) return;
            _upsertMessage(_messageFromRow(row));
            if (row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_markMessageRead(row['id']?.toString() ?? ''));
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['conversation_id']?.toString() == _conversationId) {
              _upsertMessage(_messageFromRow(row));
            }
          },
        )
        .subscribe();
  }

  void _upsertMessage(ChatMessage message) {
    if (!mounted || message.id.isEmpty) return;
    setState(() {
      final index = _messages.indexWhere((item) => item.id == message.id);
      if (index == -1) {
        _messages.add(message);
      } else {
        _messages[index] = message;
      }
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
    _scrollToBottom();
  }

  Future<void> _loadMessages() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    if (_currentUserId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Your session has expired. Please log in again.';
      });
      return;
    }

    try {
      if (_conversationId == null || _conversationId!.isEmpty) {
        if (!mounted) return;
        setState(() {
          _messages = [];
          _loading = false;
        });
        return;
      }

      _ensureRealtimeSubscription();
      final rows = await _supabase
          .from('messages')
          .select(
            'id, sender_id, receiver_id, conversation_id, '
            'message, created_at, status, reply_to_message_id, edited_at',
          )
          .eq('conversation_id', _conversationId!)
          .order('created_at', ascending: true);

      final loadedMessages = rows
          .map<ChatMessage>((row) => _messageFromRow(
                Map<String, dynamic>.from(row),
              ))
          .toList();

      if (!mounted) return;
      final mergedById = <String, ChatMessage>{
        for (final message in loadedMessages) message.id: message,
      };
      // Realtime updates may arrive while the history request is running.
      for (final message in _messages) {
        final loadedMessage = mergedById[message.id];
        if (loadedMessage == null ||
            _messageStatusRank(message.status) >=
                _messageStatusRank(loadedMessage.status)) {
          mergedById[message.id] = message;
        }
      }
      final mergedMessages = mergedById.values.toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      setState(() {
        _messages = mergedMessages;
        _loading = false;
      });
      _scrollToBottom();
      await _markVisibleMessagesRead();
    } catch (e, stackTrace) {
      debugPrint('LANDLORD CHAT LOAD ERROR: $e');
      debugPrint('LANDLORD CHAT LOAD STACK: $stackTrace');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to load this conversation. Check your connection and try again.';
      });
    }
  }

  Future<void> _markVisibleMessagesRead() async {
    final unreadIds = _messages
        .where(
          (message) =>
              message.receiverId == _currentUserId && message.status != 'read',
        )
        .map((message) => message.id)
        .where((id) => id.isNotEmpty)
        .toList();

    for (final id in unreadIds) {
      await _markMessageRead(id);
    }
  }

  Future<void> _markMessageRead(String messageId) async {
    if (messageId.isEmpty || _currentUserId.isEmpty) return;
    try {
      final updated = await _supabase
          .from('messages')
          .update({
            'status': 'read',
            'read_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .eq('receiver_id', _currentUserId)
          .inFilter('status', ['sent', 'delivered'])
          .select('id, status')
          .maybeSingle();

      if (updated == null || !mounted) return;
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index >= 0 && _messages[index].status != 'read') {
        setState(() {
          _messages[index] = _withStatus(_messages[index], 'read');
        });
      }
    } catch (e) {
      debugPrint('LANDLORD CHAT READ RECEIPT ERROR: $e');
    }
  }

  Future<String> _getOrCreateConversation() async {
    if (_conversationId != null && _conversationId!.isNotEmpty) {
      return _conversationId!;
    }
    if (_propertyId.isEmpty || widget.contact.id.isEmpty) {
      throw Exception('The property or recipient account is missing.');
    }
    if (widget.contact.id == _currentUserId) {
      throw Exception('You cannot message your own account.');
    }

    final response = await _supabase.rpc(
      'get_or_create_apartment_conversation',
      params: {
        'p_property_id': _propertyId,
        'p_receiver_id': widget.contact.id,
      },
    );

    String? conversationId;
    if (response is String) {
      conversationId = response;
    } else if (response is Map) {
      conversationId = response['id']?.toString() ??
          response['conversation_id']?.toString();
    } else if (response is List && response.isNotEmpty) {
      final first = response.first;
      if (first is String) {
        conversationId = first;
      } else if (first is Map) {
        conversationId = first['id']?.toString() ??
            first['conversation_id']?.toString();
      }
    }

    if (conversationId == null || conversationId.isEmpty) {
      throw Exception('The messaging server did not return a conversation ID.');
    }

    _conversationId = conversationId;
    _ensureRealtimeSubscription();
    return conversationId;
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _sending) return;
    if (_editingMessage != null) {
      await _saveLandlordMessageEdit(text);
      return;
    }

    if (_currentUserId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your session has expired. Please log in again.')),
      );
      return;
    }
    if (widget.contact.id.isEmpty || widget.contact.id == _currentUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This contact is not available for messaging.')),
      );
      return;
    }
    if (_propertyId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No property is assigned to this landlord.')),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      final conversationId = await _getOrCreateConversation();
      final inserted = await _supabase
          .from('messages')
          .insert({
            'sender_id': _currentUserId,
            'receiver_id': widget.contact.id,
            'conversation_id': conversationId,
            'message': text,
            'status': 'sent',
            if (_replyingTo != null) 'reply_to_message_id': _replyingTo!.id,
          })
          .select(
            'id, sender_id, receiver_id, conversation_id, '
            'message, created_at, status, reply_to_message_id, edited_at',
          )
          .single();

      if (!mounted) return;
      _upsertMessage(_messageFromRow(Map<String, dynamic>.from(inserted)));
      _messageController.clear();
      setState(() { _replyingTo = null; _editingMessage = null; });
    } catch (e, stackTrace) {
      debugPrint('LANDLORD CHAT SEND ERROR: $e');
      debugPrint('LANDLORD CHAT SEND STACK: $stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Message was not sent. Your text is still here. ($e)'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _replyToLandlordMessage(ChatMessage message) {
    setState(() {
      _editingMessage = null;
      _replyingTo = message;
      _messageController.clear();
    });
  }

  void _editLandlordMessage(ChatMessage message) {
    setState(() {
      _replyingTo = null;
      _editingMessage = message;
      _messageController.text = message.message;
    });
  }

  Future<void> _saveLandlordMessageEdit(String value) async {
    final message = _editingMessage;
    final text = value.trim();
    if (message == null || text.isEmpty) return;
    try {
      await _supabase.rpc('edit_chat_message', params: {
        'p_message_id': message.id,
        'p_new_message': text,
      });
      if (!mounted) return;
      _upsertMessage(ChatMessage(
        id: message.id,
        senderId: message.senderId,
        receiverId: message.receiverId,
        conversationId: message.conversationId,
        message: text,
        createdAt: message.createdAt,
        status: message.status,
        replyToMessageId: message.replyToMessageId,
        editedAt: DateTime.now(),
      ));
      setState(() { _editingMessage = null; _replyingTo = null; });
      _messageController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit message: $e')),
      );
    }
  }

  Future<void> _deleteLandlordChatMessage(
    ChatMessage message,
    String scope,
  ) async {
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
      await _supabase.rpc(
        'delete_chat_message',
        params: {'p_message_id': message.id, 'p_scope': scope},
      );
      if (!mounted) return;
      if (scope == 'for_me') {
        setState(() {
          _messages.removeWhere((item) => item.id == message.id);
        });
      } else {
        setState(() {
          final index = _messages.indexWhere((item) => item.id == message.id);
          if (index >= 0) {
            final old = _messages[index];
            _messages[index] = ChatMessage(
              id: old.id,
              senderId: old.senderId,
              receiverId: old.receiverId,
              conversationId: old.conversationId,
              message: 'This message was deleted',
              createdAt: old.createdAt,
              status: old.status,
            );
          }
        });
      }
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
        duration: const Duration(milliseconds: 230),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _buildLandlordQuotedMessage(String replyId, bool isMine) {
    ChatMessage? original;
    for (final item in _messages) {
      if (item.id == replyId) { original = item; break; }
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isMine ? Colors.black.withValues(alpha: 0.14) : Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)),
      ),
      child: Text(original?.message ?? 'Original message',
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurfaceVariant)),
    );
  }

  String _formatTime(DateTime dateTime) {
    final local = dateTime.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  Widget _buildStatus(ChatMessage message) {
    final isRead = message.status == 'read';
    final isDelivered = message.status == 'delivered' || isRead;
    final icon = isDelivered ? Icons.done_all_rounded : Icons.done_rounded;
    final label = isRead ? 'Read' : isDelivered ? 'Delivered' : 'Sent';
    final color = isRead ? const Color(0xFF53BDEB) : Colors.white70;

    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 2),
          Text(label, style: TextStyle(fontSize: 9, color: color)),
        ],
      ),
    );
  }

  Widget _buildReplyEditBanner() {
    final target = _editingMessage ?? _replyingTo!;
    final editing = _editingMessage != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          Icon(editing ? Icons.edit : Icons.reply, size: 18),
          const SizedBox(width: 9),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(editing ? 'Editing message' : 'Replying to message',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(target.message, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          )),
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

  Widget _buildMessagesBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 52, color: Colors.grey),
              const SizedBox(height: 15),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _loadMessages,
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadMessages,
      child: _messages.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 180),
                const Icon(Icons.forum_outlined, size: 44, color: Colors.grey),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    'Start a conversation with ${widget.contact.name}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade600),
                  ),
                ),
              ],
            )
          : ListView.builder(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(18),
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final message = _messages[index];
                final isMine = message.senderId == _currentUserId;
                final isDark = Theme.of(context).brightness == Brightness.dark;

                return Align(
                  alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.78,
                    ),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                    decoration: BoxDecoration(
                      color: isMine
                          ? const Color(0xFF075E54)
                          : Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment:
                          isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        if (message.replyToMessageId != null)
                          _buildLandlordQuotedMessage(message.replyToMessageId!, isMine),
                        if (message.editedAt != null)
                          Text('(edited)', style: TextStyle(
                            fontSize: 10,
                            color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurfaceVariant,
                          )),
                        Text(
                          message.message,
                          style: TextStyle(
                            color: isMine
                                ? Colors.white
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _formatTime(message.createdAt),
                              style: TextStyle(
                                fontSize: 10,
                                color: isMine
                                    ? Colors.white70
                                    : (isDark ? Colors.white54 : Colors.grey.shade600),
                              ),
                            ),
                            if (isMine) ...[
                              const SizedBox(width: 7),
                              _buildStatus(message),
                            ],
                            if (message.message != 'This message was deleted')
                              PopupMenuButton<String>(
                                tooltip: 'Message options',
                                padding: EdgeInsets.zero,
                                iconSize: 17,
                                icon: Icon(
                                  Icons.more_horiz,
                                  color: isMine
                                      ? Colors.white70
                                      : (isDark ? Colors.white54 : Colors.grey.shade600),
                                ),
                                onSelected: (action) {
                                  if (action == 'reply') _replyToLandlordMessage(message);
                                  if (action == 'edit') _editLandlordMessage(message);
                                  if (action == 'for_me' || action == 'for_everyone') {
                                    _deleteLandlordChatMessage(message, action);
                                  }
                                },
                                itemBuilder: (context) => [
                                  const PopupMenuItem(value: 'reply', child: Text('Reply')),
                                  if (isMine &&
                                      message.message != 'This message was deleted' &&
                                      DateTime.now().toUtc().difference(message.createdAt.toUtc()) <= const Duration(minutes: 15))
                                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                  const PopupMenuItem(
                                    value: 'for_me',
                                    child: Text('Delete for me'),
                                  ),
                                  if (isMine &&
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
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.contact.name,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(
              widget.contact.type == 'Owner'
                  ? 'Property Owner'
                  : widget.contact.unitId.isNotEmpty
                      ? 'Tenant • Unit ${widget.contact.unitId}'
                      : 'Tenant',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadMessages,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildMessagesBody()),
          if (_replyingTo != null || _editingMessage != null)
            _buildReplyEditBanner(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      textInputAction: TextInputAction.send,
                      minLines: 1,
                      maxLines: 4,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: const InputDecoration(
                        hintText: 'Write a message...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _sendMessage,
                    icon: _sending
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
class ChatMessage {
  final String id;
  final String senderId;
  final String receiverId;
  final String conversationId;
  final String message;
  final DateTime createdAt;
  final String status;
  final String? replyToMessageId;
  final DateTime? editedAt;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.conversationId,
    required this.message,
    required this.createdAt,
    required this.status,
    this.replyToMessageId,
    this.editedAt,
  });
}
