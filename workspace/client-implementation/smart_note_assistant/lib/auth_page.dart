import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';
import 'api_config.dart';
import 'ai_note_assist_api.dart';
import 'auth_api.dart';
import 'health_check_page.dart';
import 'notes_page.dart';
import 'settings_page.dart';
import 'social_api.dart';
import 'social_page.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.api, this.settings});

  final AuthApi? api;
  final AppSettings? settings;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthApi _api = widget.api ?? AuthApi();
  AuthUser? _user;
  Object? _restoreError;
  bool _isRestoring = true;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      _user = await _api.restoreSession();
    } catch (error) {
      _restoreError = error;
    } finally {
      if (mounted) {
        setState(() => _isRestoring = false);
      }
    }
  }

  Future<void> _logout() async {
    Object? error;
    try {
      await _api.logout();
    } catch (caught) {
      error = caught;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _user = null;
      _notice = error == null ? '已退出登录。' : '本地登录状态已清除；服务器撤销失败：$error';
      _restoreError = null;
    });
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isRestoring) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final user = _user;
    if (user != null) {
      return AccountPage(
        user: user,
        api: _api,
        settings: widget.settings,
        onLogout: _logout,
        onAccountUpdated: (updated) => setState(() => _user = updated),
      );
    }

    return AuthPage(
      api: _api,
      initialError: _restoreError?.toString(),
      notice: _notice,
      onAuthenticated: (signedInUser) {
        setState(() {
          _user = signedInUser;
          _restoreError = null;
          _notice = null;
        });
      },
    );
  }
}

class AuthPage extends StatefulWidget {
  const AuthPage({
    required this.api,
    required this.onAuthenticated,
    this.initialError,
    this.notice,
    super.key,
  });

  final AuthApi api;
  final ValueChanged<AuthUser> onAuthenticated;
  final String? initialError;
  final String? notice;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isRegistering = false;
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  bool _rememberMe = false;
  String? _error;

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSubmitting || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final username = _usernameController.text.trim();
      final password = _passwordController.text;
      if (_isRegistering) {
        await widget.api.register(
          username: username,
          email: _emailController.text.trim(),
          password: password,
        );
      }
      final user = await widget.api.login(
        username: username,
        password: password,
        rememberMe: _rememberMe,
      );
      if (mounted) {
        widget.onAuthenticated(user);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  String? _validateUsername(String? value) {
    if (value == null || value.trim().isEmpty) {
      return '请输入用户名。';
    }
    if (value.trim().length > 150) {
      return '用户名不能超过 150 个字符。';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) {
      return '请输入邮箱。';
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return '请输入有效的邮箱地址。';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return '请输入密码。';
    }
    if (_isRegistering && value.length < 10) {
      return '密码至少需要 10 个字符。';
    }
    if (_isRegistering && RegExp(r'^\d+$').hasMatch(value)) {
      return '密码不能全部由数字组成。';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokenStorageHint = Platform.isLinux
        ? 'Linux 使用临时登录状态，关闭客户端后需要重新登录。'
        : '登录令牌可选择保存在此设备的安全存储中。';
    return Scaffold(
      appBar: AppBar(title: const Text('智能笔记助手')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
            shrinkWrap: true,
            children: [
              const Icon(
                Icons.menu_book_rounded,
                size: 48,
                color: Color(0xFF287C78),
              ),
              const SizedBox(height: 16),
              Text(
                _isRegistering ? '创建账号' : '欢迎回来',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _isRegistering ? '注册后即可在设备间同步个人数据。' : '登录以同步阅读进度和 Markdown 笔记。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              if (widget.notice != null) ...[
                _MessageCard(message: widget.notice!, isError: false),
                const SizedBox(height: 12),
              ],
              if (_error != null || widget.initialError != null) ...[
                _MessageCard(
                  message: _error ?? '恢复登录状态失败：${widget.initialError}',
                  isError: true,
                ),
                const SizedBox(height: 12),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          key: const ValueKey('username'),
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: '用户名',
                            prefixIcon: Icon(Icons.person_outline),
                            border: OutlineInputBorder(),
                          ),
                          textInputAction: _isRegistering
                              ? TextInputAction.next
                              : TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          validator: _validateUsername,
                        ),
                        if (_isRegistering) ...[
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const ValueKey('email'),
                            controller: _emailController,
                            decoration: const InputDecoration(
                              labelText: '邮箱',
                              prefixIcon: Icon(Icons.email_outlined),
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            validator: _validateEmail,
                          ),
                        ],
                        const SizedBox(height: 16),
                        TextFormField(
                          key: const ValueKey('password'),
                          controller: _passwordController,
                          decoration: InputDecoration(
                            labelText: '密码',
                            helperText: _isRegistering
                                ? '至少10个字符，且不能全部由数字组成'
                                : null,
                            prefixIcon: const Icon(Icons.lock_outline),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                          obscureText: _obscurePassword,
                          autofillHints: const [AutofillHints.password],
                          textInputAction: _isRegistering
                              ? TextInputAction.next
                              : TextInputAction.done,
                          onFieldSubmitted: (_) {
                            if (!_isRegistering) {
                              _submit();
                            }
                          },
                          validator: _validatePassword,
                        ),
                        if (_isRegistering) ...[
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const ValueKey('confirm-password'),
                            controller: _confirmPasswordController,
                            decoration: const InputDecoration(
                              labelText: '确认密码',
                              prefixIcon: Icon(Icons.lock_reset_outlined),
                              border: OutlineInputBorder(),
                            ),
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _submit(),
                            validator: (value) =>
                                value != _passwordController.text
                                ? '两次输入的密码不一致。'
                                : null,
                          ),
                        ],
                        if (!Platform.isLinux)
                          CheckboxListTile(
                            key: const ValueKey('remember-login'),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _rememberMe,
                            onChanged: _isSubmitting
                                ? null
                                : (value) => setState(
                                    () => _rememberMe = value ?? false,
                                  ),
                            title: const Text('记住登录状态'),
                            subtitle: const Text('在此设备安全保存登录令牌；退出登录时会清除。'),
                          ),
                        if (Platform.isLinux)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text('Linux 使用临时登录状态，关闭客户端后需要重新登录。'),
                          ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _isSubmitting ? null : _submit,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: _isSubmitting
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(_isRegistering ? '注册并登录' : '登录'),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => setState(() {
                                  _isRegistering = !_isRegistering;
                                  _error = null;
                                }),
                          child: Text(
                            _isRegistering ? '已有账号？返回登录' : '还没有账号？立即注册',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'API：$apiBaseUrl\n$tokenStorageHint',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const HealthCheckPage(),
                  ),
                ),
                icon: const Icon(Icons.health_and_safety_outlined),
                label: const Text('检查服务器连接'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AccountPage extends StatefulWidget {
  const AccountPage({
    required this.user,
    required this.api,
    required this.onLogout,
    required this.onAccountUpdated,
    this.settings,
    super.key,
  });

  final AuthUser user;
  final AuthApi api;
  final AppSettings? settings;
  final Future<void> Function() onLogout;
  final ValueChanged<AuthUser> onAccountUpdated;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _isRefreshing = false;
  String? _error;

  Future<void> _refreshAccount() async {
    setState(() {
      _isRefreshing = true;
      _error = null;
    });
    try {
      widget.onAccountUpdated(await widget.api.currentUser());
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的账号'),
        actions: [
          if (widget.settings != null)
            IconButton(
              key: const ValueKey('open-settings'),
              tooltip: '设置',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AppSettingsPage(settings: widget.settings!),
                ),
              ),
              icon: const Icon(Icons.settings_outlined),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(24),
            shrinkWrap: true,
            children: [
              const CircleAvatar(
                radius: 36,
                child: Icon(Icons.person_outline, size: 38),
              ),
              const SizedBox(height: 16),
              Text(
                '已登录',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 24),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      _AccountField(label: '用户名', value: widget.user.username),
                      const Divider(height: 24),
                      _AccountField(label: '邮箱', value: widget.user.email),
                      const Divider(height: 24),
                      _AccountField(label: '账号 ID', value: widget.user.id),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SocialHubPage(
                      api: SocialApi(authApi: widget.api),
                      currentUserId: widget.user.id,
                    ),
                  ),
                ),
                icon: const Icon(Icons.people_outline),
                label: const Text('好友、消息与笔记分享'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NotesPage(
                      ownerId: widget.user.id,
                      authApi: widget.api,
                      aiAssistApi: AiNoteAssistApi(authApi: widget.api),
                      settings: widget.settings,
                    ),
                  ),
                ),
                icon: const Icon(Icons.note_alt_outlined),
                label: const Text('打开 Markdown 笔记'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                _MessageCard(message: _error!, isError: true),
              ],
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _isRefreshing ? null : _refreshAccount,
                icon: _isRefreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: const Text('刷新账号信息'),
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => widget.onLogout(),
                icon: const Icon(Icons.logout),
                label: const Text('退出登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountField extends StatelessWidget {
  const _AccountField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 88, child: Text(label)),
        Expanded(child: SelectableText(value)),
      ],
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(message, style: TextStyle(color: color)),
      ),
    );
  }
}
