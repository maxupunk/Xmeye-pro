/// Entidades de domínio para gerenciamento de contas de acesso do gravador/câmera
/// (`Users` 1472, `Groups` 1474, `AddUser` 1482, `ModifyUser` 1484,
/// `DelUser` 1486 e `ModifyPassword` 1488 do protocolo DVRIP).
library;

/// Grupo de permissões do dispositivo (ex.: `admin`, `user`).
class DeviceUserGroup {
  final String name;
  final String memo;
  final List<String> authorities;

  const DeviceUserGroup({
    required this.name,
    this.memo = '',
    this.authorities = const <String>[],
  });

  /// Rótulo amigável em português para os grupos padrão Xiongmai.
  String get displayName => switch (name.toLowerCase()) {
    'admin' => 'Administrador',
    'user' => 'Usuário',
    'guest' => 'Convidado',
    _ => name,
  };

  factory DeviceUserGroup.fromJson(Map<String, dynamic> json) {
    return DeviceUserGroup(
      name: json['Name'] is String ? json['Name'] as String : '',
      memo: json['Memo'] is String ? json['Memo'] as String : '',
      authorities: _stringList(json['AuthorityList']),
    );
  }
}

/// Conta de acesso cadastrada no dispositivo.
class DeviceUser {
  final String name;
  final String group;
  final String memo;

  /// Contas reservadas (ex.: `admin` de fábrica) não podem ser excluídas.
  final bool isReserved;
  final bool isSharable;
  final List<String> authorities;

  /// Objeto JSON original, preservado para que alterações não descartem campos
  /// desconhecidos do firmware ao reenviar `ModifyUser`.
  final Map<String, dynamic> raw;

  const DeviceUser({
    required this.name,
    required this.group,
    this.memo = '',
    this.isReserved = false,
    this.isSharable = true,
    this.authorities = const <String>[],
    this.raw = const <String, dynamic>{},
  });

  factory DeviceUser.fromJson(Map<String, dynamic> json) {
    return DeviceUser(
      name: json['Name'] is String ? json['Name'] as String : '',
      group: json['Group'] is String ? json['Group'] as String : '',
      memo: json['Memo'] is String ? json['Memo'] as String : '',
      isReserved: json['Reserved'] == true,
      isSharable: json['Sharable'] != false,
      authorities: _stringList(json['AuthorityList']),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

List<String> _stringList(Object? raw) {
  if (raw is! List) {
    return const <String>[];
  }
  return raw.whereType<String>().toList(growable: false);
}
