class Message {
  final String id;
  final String conversationId;
  final String senderId;
  final String receiverId;
  final String status;
  final String content;
  final String contentType; // 'text', 'image', 'system'
  final DateTime createdAt;
  final bool deletedForEveryone;
  final String? replyToMessageId;
  final DateTime? editedAt;

  Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.receiverId = '',
    this.status = 'sent',
    required this.content,
    this.contentType = 'text',
    required this.createdAt,
    this.deletedForEveryone = false,
    this.replyToMessageId,
    this.editedAt,
  });

  factory Message.fromMap(Map<String, dynamic> map) {
    return Message(
      id: map['id'] as String,
      conversationId: map['conversation_id'] as String,
      senderId: map['sender_id'] as String,
      receiverId: map['receiver_id']?.toString() ?? '',
      status: map['status']?.toString() ?? 'sent',
      content: map['content'] as String? ?? '',
      contentType: map['content_type'] as String? ?? 'text',
      createdAt: DateTime.parse(map['created_at'] as String),
      deletedForEveryone: map['deleted_for_everyone_at'] != null,
      replyToMessageId: map['reply_to_message_id']?.toString(),
      editedAt: map['edited_at'] == null ? null : DateTime.tryParse(map['edited_at'].toString()),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id.isNotEmpty) 'id': id,
      'conversation_id': conversationId,
      'sender_id': senderId,
      if (receiverId.isNotEmpty) 'receiver_id': receiverId,
      'status': status,
      'content': content,
      'content_type': contentType,
      'created_at': createdAt.toIso8601String(),
      if (replyToMessageId != null) 'reply_to_message_id': replyToMessageId,
    };
  }
}
