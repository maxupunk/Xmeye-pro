import '../../core/utils/result.dart';
import '../../core/utils/sofia_md5.dart';
import '../../domain/entities/device_user_entities.dart';
import 'dvrip_client.dart';

/// Gerenciamento de contas de acesso de NVRs, DVRs e câmeras Xiongmai via DVRIP.
///
/// Formatos validados em HVR Xiongmai real (Ret=100):
/// - `Users` (1472) / `Groups` (1474): `{Name, SessionID}`;
/// - criação (1482): `{Name: "User", User: {...}}`;
/// - alteração (1484): corpo plano `{User: {...}, UserName}`;
/// - exclusão (1486): corpo plano `{Name: <usuário>}`;
/// - troca de senha (1488): corpo plano `{EncryptType, NewPassWord, PassWord,
///   UserName}` com as senhas em Sofia MD5 (igual ao app oficial).
/// O envelope `{Name: "ModifyUser", ModifyUser: {...}}` é recusado (Ret=101/106).
class DvripUserService {
  static const int _usersGetMsgId = 1472;
  static const int _groupsGetMsgId = 1474;
  static const int _addUserMsgId = 1482;
  static const int _modifyUserMsgId = 1484;
  static const int _deleteUserMsgId = 1486;
  static const int _modifyPasswordMsgId = 1488;

  final DvripClient _client;

  const DvripUserService(this._client);

  Future<Result<List<DeviceUser>>> fetchUsers() async {
    final Result<Map<String, dynamic>> res = await _client.requestJson(
      messageId: _usersGetMsgId,
      name: 'Users',
    );
    return res.map(
      (Map<String, dynamic> json) => _parseList(
        json['Users'],
        DeviceUser.fromJson,
      ).where((DeviceUser u) => u.name.isNotEmpty).toList(),
    );
  }

  Future<Result<List<DeviceUserGroup>>> fetchGroups() async {
    final Result<Map<String, dynamic>> res = await _client.requestJson(
      messageId: _groupsGetMsgId,
      name: 'Groups',
    );
    return res.map(
      (Map<String, dynamic> json) => _parseList(
        json['Groups'],
        DeviceUserGroup.fromJson,
      ).where((DeviceUserGroup g) => g.name.isNotEmpty).toList(),
    );
  }

  /// Cria uma conta herdando as permissões do [group] escolhido.
  Future<Result<void>> addUser({
    required String username,
    required String password,
    required DeviceUserGroup group,
    String memo = '',
  }) async {
    final Result<Map<String, dynamic>> res = await _client.requestJson(
      messageId: _addUserMsgId,
      name: 'User',
      data: <String, dynamic>{
        'AuthorityList': group.authorities,
        'Group': group.name,
        'Memo': memo,
        'Name': username,
        'Password': DvripCryptoUtils.sofiaMd5(password),
        'Reserved': false,
        'Sharable': true,
      },
    );
    return res.map((_) {});
  }

  /// Altera grupo (e permissões herdadas) e/ou descrição de uma conta existente.
  Future<Result<void>> modifyUser({
    required DeviceUser user,
    DeviceUserGroup? group,
    String? memo,
  }) async {
    final Map<String, dynamic> updated = Map<String, dynamic>.from(user.raw)
      ..['Name'] = user.name;
    if (group != null) {
      updated['Group'] = group.name;
      updated['AuthorityList'] = group.authorities;
    }
    if (memo != null) {
      updated['Memo'] = memo;
    }
    final Result<Map<String, dynamic>> res = await _client.requestRawJson(
      messageId: _modifyUserMsgId,
      body: <String, dynamic>{'User': updated, 'UserName': user.name},
    );
    return res.map((_) {});
  }

  Future<Result<void>> deleteUser(String username) async {
    final Result<Map<String, dynamic>> res = await _client.requestRawJson(
      messageId: _deleteUserMsgId,
      body: <String, dynamic>{'Name': username},
    );
    return res.map((_) {});
  }

  /// Troca a senha de [username]. O firmware exige a senha atual da conta.
  Future<Result<void>> changePassword({
    required String username,
    required String currentPassword,
    required String newPassword,
  }) async {
    final Result<Map<String, dynamic>> res = await _client.requestRawJson(
      messageId: _modifyPasswordMsgId,
      body: <String, dynamic>{
        'EncryptType': 'MD5',
        'NewPassWord': DvripCryptoUtils.sofiaMd5(newPassword),
        'PassWord': DvripCryptoUtils.sofiaMd5(currentPassword),
        'UserName': username,
      },
    );
    return res.map((_) {});
  }

  static List<T> _parseList<T>(
    Object? raw,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (raw is! List) {
      return <T>[];
    }
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((Map<dynamic, dynamic> m) => parser(m.cast<String, dynamic>()))
        .toList();
  }
}
