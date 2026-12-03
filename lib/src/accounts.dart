import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'engine.dart';
import 'rust/api/accounts.dart' as native;
import 'credentials.dart';

/// Only public account identities belong in SharedPreferences. Sessions are held
/// exclusively by the OS credential vault, never by library/preferences exports.
abstract class AccountBackend {
  Future<List<Json>> accounts();
  Future<Json> begin(String service);
  Future<Json?> poll(String transaction);
  Future<void> cancel(String transaction);
  Future<void> disconnect(String account);
  Future<Json> page(
    String account,
    String kind, {
    String? board,
    String? bookmark,
  });
}

final accountBackendProvider = Provider<AccountBackend>(
  (ref) => NativeAccountBackend(),
);

typedef PrivatePageRequest = Future<String> Function({
  required String session,
  required String kind,
  String? board,
  String? bookmark,
});

class _SessionGate {
  int epoch = 0;
  bool disconnected = false;
  Future<void> tail = Future<void>.value();
  Future<T> run<T>(Future<T> Function() task) async {
    final before = tail;
    final done = Completer<void>();
    tail = done.future;
    await before;
    try {
      return await task();
    } finally {
      done.complete();
    }
  }
}

class NativeAccountBackend implements AccountBackend {
  NativeAccountBackend({
    CredentialStore? vault,
    PrivatePageRequest? pageRequest,
  }) : _vault = vault ?? const CredentialStore(),
       _pageRequest = pageRequest ?? native.pinterestPage;
  final CredentialStore _vault;
  final PrivatePageRequest _pageRequest;
  static final _sessions = <String, _SessionGate>{};
  _SessionGate _session(String account) =>
      _sessions.putIfAbsent(account, _SessionGate.new);

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();
  String _key(String id) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw StateError('Invalid account identity');
    }
    return 'pinterest:$id';
  }

  @override
  Future<List<Json>> accounts() async {
    final prefs = await _prefs;
    return (prefs.getStringList('pinterestAccounts') ?? [])
        .map((s) => jsonDecode(s) as Json)
        .toList();
  }

  @override
  Future<Json> begin(String service) async =>
      jsonDecode(await native.pinterestBegin(service: service)) as Json;
  @override
  Future<Json?> poll(String transaction) async {
    final session = await native.pinterestPoll(transaction: transaction);
    if (session == null) return null;
    final decoded = jsonDecode(session) as Json;
    final profile = decoded['profile'] as Json;
    final gate = _session(profile['id'] as String);
    await gate.run(() async {
      gate.epoch++;
      gate.disconnected = false;
      await _vault.write(key: _key(profile['id'] as String), value: session);
    });
    final identities = await accounts();
    identities.removeWhere((a) => a['id'] == profile['id']);
    identities.add(profile);
    final prefs = await _prefs;
    await prefs.setStringList(
      'pinterestAccounts',
      identities.map(jsonEncode).toList(),
    );
    return profile;
  }

  @override
  Future<void> cancel(String transaction) async {
    await native.pinterestCancel(transaction: transaction);
  }

  @override
  Future<void> disconnect(String account) async {
    _key(account);
    final gate = _session(account);
    gate.epoch++;
    gate.disconnected = true;
    await gate.run(() async {
      await _vault.delete(key: _key(account));
      final identities = await accounts();
      identities.removeWhere((a) => a['id'] == account);
      final prefs = await _prefs;
      await prefs.setStringList(
        'pinterestAccounts',
        identities.map(jsonEncode).toList(),
      );
    });
  }

  @override
  Future<Json> page(
    String account,
    String kind, {
    String? board,
    String? bookmark,
  }) async {
    _key(account);
    final gate = _session(account);
    final epoch = gate.epoch;
    return gate.run(() async {
      void ensureCurrent() {
        if (gate.disconnected || gate.epoch != epoch) {
          throw StateError('Account disconnected');
        }
      }

      ensureCurrent();
      final saved = await _vault.read(key: _key(account));
      ensureCurrent();
      if (saved == null) throw StateError('Account needs reconnection');
      final identity = (jsonDecode(saved) as Json)['profile'] as Json;
      if (identity['id'] != account) {
        throw StateError('Account session identity mismatch');
      }
      final response = jsonDecode(
        await _pageRequest(
          session: saved,
          kind: kind,
          board: board,
          bookmark: bookmark,
        ),
      ) as Json;
      ensureCurrent();
      await _vault.write(
        key: _key(account),
        value: response['session'] as String,
      );
      ensureCurrent();
      return response['page'] as Json;
    });
  }
}

class AccountManager extends ConsumerStatefulWidget {
  const AccountManager({super.key});
  @override
  ConsumerState<AccountManager> createState() => _AccountManagerState();
}

class _AccountManagerState extends ConsumerState<AccountManager> {
  final service = TextEditingController();
  List<Json> identities = [];
  String? error;
  bool busy = false;
  String? transaction;
  int generation = 0;
  late AccountBackend backend;
  @override
  void initState() {
    super.initState();
    backend = ref.read(accountBackendProvider);
    load();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final accounts = await ref.read(accountBackendProvider).accounts();
      if (mounted) {
        setState(() {
          identities = accounts;
          service.text = prefs.getString('pinterestService') ?? '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Account storage is unavailable. Existing credentials have not been overwritten.',
        );
      }
    }
  }

  @override
  void dispose() {
    generation++;
    if (transaction != null) unawaited(backend.cancel(transaction!));
    service.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    final endpoint = publicHttps(service.text.trim());
    if (endpoint == null ||
        endpoint.path != '/' && endpoint.path.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      setState(
        () => error = 'Enter your trusted authentication service HTTPS origin.',
      );
      return;
    }
    final id = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    final backend = this.backend;
    String? ownTransaction;
    try {
      final start = await backend.begin(endpoint.toString());
      if (!mounted || id != generation) return;
      transaction = start['transaction'] as String;
      ownTransaction = transaction;
      final auth = publicHttps(start['authorization_url'] as String?);
      if (auth == null ||
          auth.host != 'www.pinterest.com' ||
          auth.path != '/oauth/') {
        throw StateError('Invalid authorization destination');
      }
      if (!await launchUrl(auth, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open system browser');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pinterestService', endpoint.toString());
      for (
        var attempt = 0;
        attempt < 150 && mounted && id == generation;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || id != generation) break;
        final account = await backend.poll(ownTransaction!);
        if (account != null) {
          if (transaction == ownTransaction) transaction = null;
          ownTransaction = null;
          final accounts = await backend.accounts();
          if (mounted && id == generation) {
            setState(() => identities = accounts);
          }
          return;
        }
      }
      if (mounted && id == generation) {
        setState(() => error = 'Connection timed out. You can try again.');
      }
    } catch (_) {
      if (mounted && id == generation) {
        setState(
          () => error = 'Could not connect. Check service configuration, approved app access and secure credential storage.',
        );
      }
    } finally {
      if (ownTransaction != null) {
        await backend.cancel(ownTransaction);
        if (transaction == ownTransaction) transaction = null;
      }
      if (mounted && id == generation) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Account manager')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Pinterest', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        const Text(
          'Connect through an approved Pinterest application using your system browser. The separately deployed authentication service holds the confidential application secret. Yasomi never asks for passwords or session cookies.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: service,
          enabled: !busy,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Trusted authentication service',
            hintText: 'https://auth.your-domain.example',
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Only connect to an authentication service you trust. It receives authorization tokens. Initial access is limited to reading your profile, boards and Pins.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy ? null : connect,
          icon: const Icon(Icons.open_in_browser),
          label: const Text('Connect Pinterest account'),
        ),
        if (busy) ...[
          const LinearProgressIndicator(),
          TextButton(
            onPressed: () {
              generation++;
              if (transaction != null) {
                ref.read(accountBackendProvider).cancel(transaction!);
              }
              setState(() => busy = false);
            },
            child: const Text('Cancel connection'),
          ),
        ],
        if (error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(error!)),
        const SizedBox(height: 24),
        ...identities.map(
          (account) => Card(
            child: ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(
                account['username'] as String? ?? 'Pinterest account',
              ),
              subtitle: const Text(
                'Private data stays in this account session',
              ),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => AccountContent(account: account),
                ),
              ),
              trailing: IconButton(
                tooltip: 'Disconnect account',
                icon: const Icon(Icons.link_off),
                onPressed: () async {
                  final backend = ref.read(accountBackendProvider);
                  try {
                    await backend.disconnect(account['id'] as String);
                    if (mounted) {
                      setState(() => identities.remove(account));
                    }
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => error =
                            'Could not remove the secure account credential.',
                      );
                    }
                  }
                },
              ),
            ),
          ),
        ),
        if (identities.isEmpty && !busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'No connected accounts. An approved developer application and deployed authentication service are required.',
            ),
          ),
      ],
    ),
  );
}

class AccountContent extends ConsumerStatefulWidget {
  const AccountContent({super.key, required this.account});
  final Json account;
  @override
  ConsumerState<AccountContent> createState() => _AccountContentState();
}

class _AccountContentState extends ConsumerState<AccountContent> {
  final query = TextEditingController();
  List<Json> items = [];
  String kind = 'boards';
  String? board;
  String? bookmark;
  String? error;
  bool loading = false;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    generation++;
    query.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    final id = ++generation;
    setState(() {
      loading = true;
      error = null;
      if (!more) {
        items = [];
        bookmark = null;
      }
    });
    try {
      final page = await ref
          .read(accountBackendProvider)
          .page(
            widget.account['id'] as String,
            kind,
            board: board,
            bookmark: more ? bookmark : null,
          );
      if (mounted && id == generation) {
        setState(() {
          items.addAll((page['items'] as List).cast<Json>());
          bookmark = page['bookmark'] as String?;
        });
      }
    } catch (_) {
      if (mounted && id == generation) {
        setState(
          () => error = 'Account data unavailable. Reconnect if authorization expired or the approved scopes changed.',
        );
      }
    } finally {
      if (mounted && id == generation) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.account['username'] as String? ?? 'Pinterest'),
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('Boards'),
                selected: kind == 'boards',
                onSelected: (_) {
                  setState(() {
                    kind = 'boards';
                    board = null;
                  });
                  load();
                },
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Saved Pins'),
                selected: kind == 'pins' && board == null,
                onSelected: (_) {
                  setState(() {
                    kind = 'pins';
                    board = null;
                  });
                  load();
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: query,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Filter loaded account content',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null)
          ListTile(
            title: Text(error!),
            trailing: TextButton(
              onPressed: () => load(),
              child: const Text('Retry'),
            ),
          ),
        Expanded(
          child: ListView(
            children: items
                .where(
                  (item) =>
                      '${item['name']} ${item['title']} ${item['description']}'
                          .toLowerCase()
                          .contains(query.text.toLowerCase()),
                )
                .map(
                  (item) => ListTile(
                    leading: Icon(
                      kind == 'boards'
                          ? Icons.dashboard_outlined
                          : Icons.push_pin_outlined,
                    ),
                    title: Text(
                      item['name'] as String? ??
                          item['title'] as String? ??
                          'Untitled',
                    ),
                    subtitle: Text(
                      item['description'] as String? ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      if (kind == 'boards') {
                        setState(() {
                          kind = 'pins';
                          board = item['id'] as String;
                        });
                        load();
                      } else {
                        final id = item['id'] as String?;
                        if (id != null && RegExp(r'^\d+$').hasMatch(id)) {
                          launchUrl(
                            Uri.parse('https://www.pinterest.com/pin/$id/'),
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      }
                    },
                  ),
                )
                .toList(),
          ),
        ),
        if (bookmark != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: loading ? null : () => load(more: true),
              child: const Text('Load more'),
            ),
          ),
      ],
    ),
  );
}
