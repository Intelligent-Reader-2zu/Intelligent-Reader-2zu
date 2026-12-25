import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'api_config.dart';

class HealthCheckPage extends StatefulWidget {
  const HealthCheckPage({super.key});

  @override
  State<HealthCheckPage> createState() => _HealthCheckPageState();
}

class _HealthCheckPageState extends State<HealthCheckPage> {
  bool _isChecking = false;
  Map<String, dynamic>? _health;
  String? _error;

  Future<void> _checkHealth() async {
    setState(() {
      _isChecking = true;
      _error = null;
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(Uri.parse('$apiBaseUrl/api/v1/health/'))
          .timeout(const Duration(seconds: 7));
      final response = await request.close().timeout(
        const Duration(seconds: 7),
      );
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('服务器返回了无法识别的数据。');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          '服务器返回 HTTP ${response.statusCode}：${decoded['status'] ?? '请求失败'}',
        );
      }
      setState(() => _health = decoded);
    } on Object catch (error) {
      setState(() {
        _health = null;
        _error = error is SocketException
            ? '无法连接服务器，请确认服务已启动，并检查设备与 API 地址。'
            : error.toString();
      });
    } finally {
      client.close(force: true);
      if (mounted) {
        setState(() => _isChecking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHealthy =
        _health?['status'] == 'ok' && _health?['database'] == 'ok';
    final statusColor = _error != null
        ? Theme.of(context).colorScheme.error
        : isHealthy
        ? const Color(0xFF287C61)
        : const Color(0xFF75817D);

    return Scaffold(
      appBar: AppBar(
        title: const Text('智能笔记助手'),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
            shrinkWrap: true,
            children: [
              const Icon(
                Icons.menu_book_rounded,
                size: 48,
                color: Color(0xFF287C78),
              ),
              const SizedBox(height: 20),
              Text(
                '客户端开发环境检查',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                '先确认应用能够访问本地服务，为后续账号功能打好基础。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '服务端地址',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        '$apiBaseUrl/api/v1/health/',
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontFamily: 'monospace'),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Icon(
                            _error != null
                                ? Icons.error_outline
                                : isHealthy
                                ? Icons.check_circle_outline
                                : Icons.pending_outlined,
                            color: statusColor,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _error != null
                                  ? '连接失败'
                                  : isHealthy
                                  ? '服务与数据库正常'
                                  : '尚未检查',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: statusColor,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                          if (_isChecking)
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (_health != null) ...[
                        const SizedBox(height: 12),
                        Text('服务状态：${_health!['status'] ?? '未知'}'),
                        Text('数据库状态：${_health!['database'] ?? '未知'}'),
                      ],
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _isChecking ? null : _checkHealth,
                          icon: const Icon(Icons.wifi_tethering_rounded),
                          label: Text(_isChecking ? '正在检查…' : '检查服务连接'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '本地 HTTP 仅用于开发验证；正式部署应使用 HTTPS。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
