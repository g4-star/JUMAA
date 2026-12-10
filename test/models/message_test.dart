import 'package:flutter_test/flutter_test.dart';
import 'package:jumaa/models/message.dart';

void main() {
  group('Message delivery state', () {
    test('fromMap reads receiver id and status', () {
      final message = Message.fromMap({
        'id': 'message-1',
        'conversation_id': 'conversation-1',
        'sender_id': 'sender-1',
        'receiver_id': 'receiver-1',
        'message': 'Hello',
        'content': 'Hello',
        'status': 'delivered',
        'created_at': '2026-12-10T05:00:00.000Z',
      });

      expect(message.receiverId, 'receiver-1');
      expect(message.status, 'delivered');
      expect(message.content, 'Hello');
    });

    test('toMap preserves receiver id and status', () {
      final message = Message(
        id: 'message-2',
        conversationId: 'conversation-2',
        senderId: 'sender-2',
        receiverId: 'receiver-2',
        status: 'read',
        content: 'Thanks',
        createdAt: DateTime.utc(2026, 12, 10, 5),
      );

      final row = message.toMap();

      expect(row['receiver_id'], 'receiver-2');
      expect(row['status'], 'read');
    });
  });
}
