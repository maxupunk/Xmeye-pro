import 'package:material_ui/material_ui.dart';

import '../../../core/theme/xmeye_theme.dart';
import '../../../core/utils/result.dart';
import '../../../data/network/dvrip_user_service.dart';
import '../../../domain/entities/device_user_entities.dart';

/// Painel de gerenciamento de contas de acesso do dispositivo (NVR, DVR ou câmera).
///
/// Lista as contas e permite adicionar, alterar senha, alterar grupo e excluir.
/// Toda a comunicação é delegada ao [DvripUserService] (SRP/DIP): o painel
/// cuida apenas de estado de tela, validação e confirmação.
class DeviceUsersPanel extends StatefulWidget {
  final DvripUserService service;

  /// Conta usada pelo app para se conectar ao dispositivo.
  final String currentUsername;

  /// Senha armazenada no app para a conta conectada (dispensa redigitar a
  /// senha atual ao trocar a própria senha).
  final String currentPassword;

  /// Chamado após trocar a senha da própria conta, para que o app atualize a
  /// credencial salva e continue conseguindo se conectar.
  final Future<void> Function(String newPassword)? onOwnPasswordChanged;

  const DeviceUsersPanel({
    super.key,
    required this.service,
    required this.currentUsername,
    required this.currentPassword,
    this.onOwnPasswordChanged,
  });

  @override
  State<DeviceUsersPanel> createState() => _DeviceUsersPanelState();
}

class _DeviceUsersPanelState extends State<DeviceUsersPanel>
    with AutomaticKeepAliveClientMixin<DeviceUsersPanel> {
  List<DeviceUser> _users = const <DeviceUser>[];
  List<DeviceUserGroup> _groups = const <DeviceUserGroup>[];
  bool _isLoading = true;
  bool _isBusy = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _isSelf(DeviceUser u) => u.name == widget.currentUsername;

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    final Result<List<DeviceUser>> usersRes = await widget.service.fetchUsers();
    final Result<List<DeviceUserGroup>> groupsRes = await widget.service
        .fetchGroups();
    if (!mounted) {
      return;
    }
    setState(() {
      _isLoading = false;
      if (usersRes is Success<List<DeviceUser>>) {
        _users = usersRes.value
          ..sort((DeviceUser a, DeviceUser b) {
            // Conta conectada primeiro, depois administradores, depois alfabético.
            if (_isSelf(a) != _isSelf(b)) {
              return _isSelf(a) ? -1 : 1;
            }
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
      } else {
        _error = usersRes.errorOrNull;
      }
      _groups = groupsRes.dataOrNull ?? const <DeviceUserGroup>[];
    });
  }

  /// Executa uma operação remota exibindo progresso e o resultado ao usuário.
  Future<bool> _runOperation(
    Future<Result<void>> Function() operation, {
    required String successMessage,
  }) async {
    setState(() => _isBusy = true);
    final Result<void> res = await operation();
    if (!mounted) {
      return false;
    }
    setState(() => _isBusy = false);
    final bool ok = res.isSuccess;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(ok ? successMessage : (res.errorOrNull ?? 'Falha.')),
          backgroundColor: ok ? XmeyeColors.onlineGreen : XmeyeColors.recordRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    if (ok) {
      await _load();
    }
    return ok;
  }

  DeviceUserGroup? _groupByName(String name) {
    for (final DeviceUserGroup g in _groups) {
      if (g.name == name) {
        return g;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Ações
  // ---------------------------------------------------------------------------

  Future<void> _addUser() async {
    if (_groups.isEmpty) {
      _showInfo('O dispositivo não informou grupos de permissão.');
      return;
    }
    final _NewUserData? data = await showDialog<_NewUserData>(
      context: context,
      builder: (_) => _AddUserDialog(
        groups: _groups,
        existingNames: _users
            .map((DeviceUser u) => u.name.toLowerCase())
            .toSet(),
      ),
    );
    if (data == null) {
      return;
    }
    await _runOperation(
      () => widget.service.addUser(
        username: data.username,
        password: data.password,
        group: data.group,
        memo: data.memo,
      ),
      successMessage: 'Usuário "${data.username}" criado com sucesso.',
    );
  }

  Future<void> _changePassword(DeviceUser user) async {
    final bool isSelf = _isSelf(user);
    final _PasswordChangeData? data = await showDialog<_PasswordChangeData>(
      context: context,
      builder: (_) => _ChangePasswordDialog(
        username: user.name,
        askCurrentPassword: !isSelf,
      ),
    );
    if (data == null) {
      return;
    }
    final bool ok = await _runOperation(
      () => widget.service.changePassword(
        username: user.name,
        currentPassword: isSelf ? widget.currentPassword : data.currentPassword,
        newPassword: data.newPassword,
      ),
      successMessage: 'Senha de "${user.name}" alterada com sucesso.',
    );
    if (ok && isSelf) {
      await widget.onOwnPasswordChanged?.call(data.newPassword);
    }
  }

  Future<void> _changeGroup(DeviceUser user) async {
    final DeviceUserGroup? selected = await showDialog<DeviceUserGroup>(
      context: context,
      builder: (_) => _ChangeGroupDialog(
        username: user.name,
        groups: _groups,
        current: _groupByName(user.group),
      ),
    );
    if (selected == null || selected.name == user.group) {
      return;
    }
    await _runOperation(
      () => widget.service.modifyUser(user: user, group: selected),
      successMessage:
          '"${user.name}" agora pertence ao grupo ${selected.displayName}.',
    );
  }

  Future<void> _deleteUser(DeviceUser user) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Excluir usuário?'),
        content: Text(
          'A conta "${user.name}" perderá o acesso ao dispositivo imediatamente.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: XmeyeColors.recordRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirm != true) {
      return;
    }
    await _runOperation(
      () => widget.service.deleteUser(user.name),
      successMessage: 'Usuário "${user.name}" excluído.',
    );
  }

  void _showInfo(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(
                      Icons.manage_accounts_outlined,
                      color: XmeyeColors.primary,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Contas de Acesso',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Recarregar usuários',
                      onPressed: _isLoading || _isBusy ? null : _load,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Usuários que podem acessar este dispositivo pelo app, '
                  'navegador ou CMS. Cada conta herda as permissões do seu grupo.',
                  style: TextStyle(
                    color: XmeyeColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _isLoading || _isBusy ? null : _addUser,
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  label: const Text('Adicionar Usuário'),
                ),
              ],
            ),
          ),
        ),
        if (_isBusy) const LinearProgressIndicator(),
        const SizedBox(height: 8),
        ..._buildBodyItems(),
      ],
    );
  }

  List<Widget> _buildBodyItems() {
    if (_isLoading) {
      return const <Widget>[
        Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: <Widget>[
                const Icon(
                  Icons.lock_person_outlined,
                  size: 40,
                  color: Colors.orange,
                ),
                const SizedBox(height: 10),
                Text(
                  'Não foi possível listar os usuários.\n$_error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: XmeyeColors.textSecondary),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Tentar Novamente'),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (_users.isEmpty) {
      return const <Widget>[
        Padding(
          padding: EdgeInsets.all(24),
          child: Center(
            child: Text(
              'Nenhum usuário retornado pelo dispositivo.',
              style: TextStyle(color: XmeyeColors.textSecondary),
            ),
          ),
        ),
      ];
    }
    return _users.map(_buildUserTile).toList();
  }

  Widget _buildUserTile(DeviceUser user) {
    final bool isSelf = _isSelf(user);
    final DeviceUserGroup? group = _groupByName(user.group);
    final bool canDelete = !isSelf && !user.isReserved;
    final bool isAdmin = user.group.toLowerCase() == 'admin';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: (isAdmin ? XmeyeColors.primary : Colors.blueGrey)
              .withValues(alpha: 0.14),
          foregroundColor: isAdmin ? XmeyeColors.primary : Colors.blueGrey,
          child: Icon(
            isAdmin
                ? Icons.admin_panel_settings_outlined
                : Icons.person_outline,
          ),
        ),
        title: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              user.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (isSelf) const _Tag('Você', XmeyeColors.onlineGreen),
            if (user.isReserved) const _Tag('Padrão', Colors.blueGrey),
          ],
        ),
        subtitle: Text(
          <String>[
            group?.displayName ?? user.group,
            if (user.memo.isNotEmpty) user.memo,
          ].join('  •  '),
        ),
        trailing: PopupMenuButton<_UserAction>(
          tooltip: 'Ações',
          enabled: !_isBusy,
          onSelected: (_UserAction action) => switch (action) {
            _UserAction.password => _changePassword(user),
            _UserAction.group => _changeGroup(user),
            _UserAction.delete => _deleteUser(user),
          },
          itemBuilder: (_) => <PopupMenuEntry<_UserAction>>[
            const PopupMenuItem<_UserAction>(
              value: _UserAction.password,
              child: ListTile(
                leading: Icon(Icons.password_rounded),
                title: Text('Alterar senha'),
              ),
            ),
            PopupMenuItem<_UserAction>(
              value: _UserAction.group,
              enabled: !isSelf && _groups.isNotEmpty,
              child: const ListTile(
                leading: Icon(Icons.group_outlined),
                title: Text('Alterar grupo'),
              ),
            ),
            PopupMenuItem<_UserAction>(
              value: _UserAction.delete,
              enabled: canDelete,
              child: ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: canDelete ? XmeyeColors.recordRed : null,
                ),
                title: Text(
                  canDelete
                      ? 'Excluir'
                      : (isSelf
                            ? 'Excluir (conta em uso)'
                            : 'Excluir (conta padrão)'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _UserAction { password, group, delete }

class _Tag extends StatelessWidget {
  final String text;
  final Color color;

  const _Tag(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Diálogos
// -----------------------------------------------------------------------------

class _NewUserData {
  final String username;
  final String password;
  final DeviceUserGroup group;
  final String memo;

  const _NewUserData(this.username, this.password, this.group, this.memo);
}

class _PasswordChangeData {
  final String currentPassword;
  final String newPassword;

  const _PasswordChangeData(this.currentPassword, this.newPassword);
}

/// Campo de senha com botão de mostrar/ocultar, reutilizado pelos diálogos.
class _PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? Function(String?)? validator;

  const _PasswordField({
    required this.controller,
    required this.label,
    this.validator,
  });

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      obscureText: _obscure,
      validator: widget.validator,
      decoration: InputDecoration(
        labelText: widget.label,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          tooltip: _obscure ? 'Mostrar senha' : 'Ocultar senha',
          icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    );
  }
}

/// Validação compartilhada de "nova senha + confirmação".
abstract final class _PasswordRules {
  static const int maxLength = 32;

  /// Regras da nova senha. Como no app oficial (`TR_Pwd_Same_Username`), a
  /// senha não pode ser igual ao nome de usuário ([username] lê o valor atual).
  static String? Function(String?) validateNew(String Function() username) {
    return (String? v) {
      final String value = v ?? '';
      if (value.contains(' ')) {
        return 'A senha não pode conter espaços';
      }
      if (value.length > maxLength) {
        return 'Máximo de $maxLength caracteres';
      }
      if (value.isNotEmpty && value == username().trim()) {
        return 'A senha não pode ser igual ao nome de usuário';
      }
      return null;
    };
  }

  static String? Function(String?) confirm(TextEditingController original) {
    return (String? v) =>
        (v ?? '') == original.text ? null : 'As senhas não coincidem';
  }
}

/// Estrutura comum dos diálogos de formulário (título, conteúdo e botões).
class _FormDialog extends StatelessWidget {
  final String title;
  final GlobalKey<FormState> formKey;
  final List<Widget> fields;
  final String confirmLabel;
  final VoidCallback onConfirm;

  const _FormDialog({
    required this.title,
    required this.formKey,
    required this.fields,
    required this.confirmLabel,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 380,
        child: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final Widget f in fields) ...<Widget>[
                  f,
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(onPressed: onConfirm, child: Text(confirmLabel)),
      ],
    );
  }
}

class _AddUserDialog extends StatefulWidget {
  final List<DeviceUserGroup> groups;
  final Set<String> existingNames;

  const _AddUserDialog({required this.groups, required this.existingNames});

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final TextEditingController _memo = TextEditingController();
  late DeviceUserGroup _group;

  @override
  void initState() {
    super.initState();
    // Por segurança, sugere o grupo menos privilegiado disponível.
    _group = widget.groups.firstWhere(
      (DeviceUserGroup g) => g.name.toLowerCase() == 'user',
      orElse: () => widget.groups.last,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _confirm.dispose();
    _memo.dispose();
    super.dispose();
  }

  String? _validateName(String? v) {
    final String value = (v ?? '').trim();
    if (value.isEmpty) {
      return 'Informe o nome de usuário';
    }
    if (value.contains(' ')) {
      return 'Não use espaços no nome';
    }
    if (widget.existingNames.contains(value.toLowerCase())) {
      return 'Já existe um usuário com este nome';
    }
    return null;
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    Navigator.of(context).pop(
      _NewUserData(
        _name.text.trim(),
        _password.text,
        _group,
        _memo.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _FormDialog(
      title: 'Novo Usuário',
      formKey: _formKey,
      confirmLabel: 'Criar Usuário',
      onConfirm: _submit,
      fields: <Widget>[
        TextFormField(
          controller: _name,
          autofocus: true,
          validator: _validateName,
          decoration: const InputDecoration(
            labelText: 'Nome de usuário',
            prefixIcon: Icon(Icons.person_outline),
          ),
        ),
        _PasswordField(
          controller: _password,
          label: 'Senha',
          validator: _PasswordRules.validateNew(() => _name.text),
        ),
        _PasswordField(
          controller: _confirm,
          label: 'Confirmar senha',
          validator: _PasswordRules.confirm(_password),
        ),
        DropdownButtonFormField<DeviceUserGroup>(
          initialValue: _group,
          decoration: const InputDecoration(
            labelText: 'Grupo de permissões',
            prefixIcon: Icon(Icons.group_outlined),
          ),
          items: widget.groups
              .map(
                (DeviceUserGroup g) => DropdownMenuItem<DeviceUserGroup>(
                  value: g,
                  child: Text(g.displayName),
                ),
              )
              .toList(),
          onChanged: (DeviceUserGroup? g) {
            if (g != null) {
              setState(() => _group = g);
            }
          },
        ),
        TextFormField(
          controller: _memo,
          decoration: const InputDecoration(
            labelText: 'Descrição (opcional)',
            prefixIcon: Icon(Icons.notes_outlined),
          ),
        ),
      ],
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  final String username;
  final bool askCurrentPassword;

  const _ChangePasswordDialog({
    required this.username,
    required this.askCurrentPassword,
  });

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _current = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    Navigator.of(context)
        .pop(_PasswordChangeData(_current.text, _password.text));
  }

  @override
  Widget build(BuildContext context) {
    return _FormDialog(
      title: 'Alterar senha de "${widget.username}"',
      formKey: _formKey,
      confirmLabel: 'Salvar Senha',
      onConfirm: _submit,
      fields: <Widget>[
        if (widget.askCurrentPassword)
          _PasswordField(controller: _current, label: 'Senha atual da conta')
        else
          const Text(
            'Esta é a conta usada pelo app. A senha salva no app será '
            'atualizada automaticamente.',
            style: TextStyle(fontSize: 12.5, color: XmeyeColors.textSecondary),
          ),
        _PasswordField(
          controller: _password,
          label: 'Nova senha',
          validator: _PasswordRules.validateNew(() => widget.username),
        ),
        _PasswordField(
          controller: _confirm,
          label: 'Confirmar nova senha',
          validator: _PasswordRules.confirm(_password),
        ),
      ],
    );
  }
}

class _ChangeGroupDialog extends StatefulWidget {
  final String username;
  final List<DeviceUserGroup> groups;
  final DeviceUserGroup? current;

  const _ChangeGroupDialog({
    required this.username,
    required this.groups,
    required this.current,
  });

  @override
  State<_ChangeGroupDialog> createState() => _ChangeGroupDialogState();
}

class _ChangeGroupDialogState extends State<_ChangeGroupDialog> {
  late DeviceUserGroup? _selected = widget.current ?? widget.groups.first;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Grupo de "${widget.username}"'),
      content: RadioGroup<DeviceUserGroup>(
        groupValue: _selected,
        onChanged: (DeviceUserGroup? g) => setState(() => _selected = g),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: widget.groups
              .map(
                (DeviceUserGroup g) => RadioListTile<DeviceUserGroup>(
                  value: g,
                  title: Text(g.displayName),
                  subtitle: g.memo.isEmpty ? null : Text(g.memo),
                ),
              )
              .toList(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}
