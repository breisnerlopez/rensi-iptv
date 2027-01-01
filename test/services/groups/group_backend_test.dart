import 'group_backend_contract.dart';

void main() {
  groupBackendContract('en memoria', MemoryWorld.new);
  groupBackendContract('Firestore por REST, simulado', FirestoreWorld.new);
}
