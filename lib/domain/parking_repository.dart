import 'models.dart';

abstract interface class ParkingRepository {
  String? get userId;
  String? get email;
  Stream<void> get authChanges;
  Future<bool> signUp(String email, String password, String name, String phone);
  Future<void> signIn(String email, String password);
  Future<void> signOut();
  Future<void> resetPassword(String email);
  Future<void> resendConfirmationEmail(String email);
  Future<ParkingSnapshot?> cachedSnapshot();
  Future<ParkingSnapshot> refresh();
  Future<List<Json>> availability(String lotId, DateTime start, DateTime end);
  Future<Json> execute(String id, String kind, Json payload);
  Future<Json> reportIncident(String lotId, String? bookingId, String category, String description);
  Future<Json> analyzeIncidentImage({
    required String imageBase64,
    required String mimeType,
    String? note,
    String? lotName,
  });
  Future<Json> askCustomerAssistant({
    required String message,
    String? previousInteractionId,
    double? latitude,
    double? longitude,
  });
  Future<void> enqueue(PendingOperation operation);
  Future<List<PendingOperation>> pending();
  Future<void> discard(String id);
  Future<void> retry(String id);
  Future<void> synchronize();
  Stream<void> get changes;
  void subscribe();
  Future<void> dispose();
}
