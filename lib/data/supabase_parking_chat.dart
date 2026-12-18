import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models.dart';

class SupabaseParkingChat {
  const SupabaseParkingChat(this.client);
  final SupabaseClient client;

  Future<Json> send(List<Json> messages) async {
    try {
      final result = await client.functions
          .invoke('parking-chat', body: {'messages': messages})
          .timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(result.data as Map);
    } on FunctionException catch (error) {
      final details = error.details;
      final code = details is Map ? details['error'] : null;
      throw ParkFailure(switch ((error.status, code)) {
        (401, _) => 'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.',
        (404, _) ||
        (_, 'chat_not_configured') => 'Trợ lý SmartPark chưa được cấu hình.',
        (429, _) => 'Trợ lý đang bận. Vui lòng thử lại sau.',
        _ => 'Chưa nhận được phản hồi. Vui lòng thử lại.',
      });
    }
  }
}
