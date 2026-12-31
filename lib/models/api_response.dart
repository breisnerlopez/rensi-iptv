import 'package:rensi_iptv/models/server_info.dart';
import 'package:rensi_iptv/models/user_info.dart';
import 'package:rensi_iptv/utils/xtream_json.dart';

class ApiResponse {
  final UserInfo userInfo;
  final ServerInfo serverInfo;
  final String playlistId;

  ApiResponse({
    required this.userInfo,
    required this.serverInfo,
    required this.playlistId,
  });

  /// Throws when [decoded] is not about an account.
  factory ApiResponse.fromJson(Object? decoded, String playlistId) {
    final json = xtreamMap(decoded);
    if (json['user_info'] is! Map) {
      throw const FormatException('No user_info');
    }
    return ApiResponse(
      playlistId: playlistId,
      userInfo: UserInfo.fromJson(xtreamMap(json['user_info']), playlistId),
      serverInfo: ServerInfo.fromJson(xtreamMap(json['server_info']), playlistId),
    );
  }
}
