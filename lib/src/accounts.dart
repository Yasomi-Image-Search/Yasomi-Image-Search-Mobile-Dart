import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'engine.dart';
import 'rust/api/accounts.dart' as native;
import 'credentials.dart';
import 'media.dart';
import 'private_account_rows.dart';
import 'rust/api/simple.dart' as media_native;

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
final connectedAccountsProvider = FutureProvider<List<Json>>(
  (ref) => ref.watch(accountBackendProvider).accounts(),
);

abstract interface class PrivateAccountMedia {
  Future<Uint8List> image(String account, String url, String job);
  Future<void> cancelImage(String job);
}

abstract interface class AccountImageTransport {
  void register(String job);
  void cancel(String job);
  void discard(String job);
  Future<Uint8List> bytes(String url, String job);
}

class _NativeAccountImageTransport implements AccountImageTransport {
  const _NativeAccountImageTransport();
  @override
  void register(String job) {
    media_native.registerMediaJob(jobId: job);
  }

  @override
  void cancel(String job) {
    media_native.cancelMediaJob(jobId: job);
  }

  @override
  void discard(String job) {
    media_native.discardUnstartedMediaJob(jobId: job);
  }

  @override
  Future<Uint8List> bytes(String url, String job) =>
      media_native.pinterestMediaBytes(url: url, jobId: job);
}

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

class NativeAccountBackend implements AccountBackend, PrivateAccountMedia {
  NativeAccountBackend({
    CredentialStore? vault,
    PrivatePageRequest? pageRequest,
    AccountImageTransport? imageTransport,
  }) : _vault = vault ?? const CredentialStore(),
       _pageRequest = pageRequest ?? native.pinterestPage,
       _images = imageTransport ?? const _NativeAccountImageTransport();
  final CredentialStore _vault;
  final PrivatePageRequest _pageRequest;
  final AccountImageTransport _images;
  static final _sessions = <String, _SessionGate>{};
  static final _mediaAccounts =
      <String, ({String account, AccountImageTransport transport})>{};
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
    for (final entry
        in _mediaAccounts.entries
            .where((entry) => entry.value.account == account)
            .toList()) {
      entry.value.transport.cancel(entry.key);
    }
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
  Future<Uint8List> image(String account, String url, String job) async {
    final key = _key(account);
    final gate = _session(account);
    final epoch = gate.epoch;
    _images.register(job);
    _mediaAccounts[job] = (account: account, transport: _images);
    try {
      final saved = await _vault.read(key: key);
      if (saved == null || gate.disconnected || gate.epoch != epoch) {
        throw StateError('Account disconnected');
      }
      final bytes = await _images.bytes(url, job);
      if (gate.disconnected || gate.epoch != epoch) {
        throw StateError('Account disconnected');
      }
      return bytes;
    } finally {
      _images.discard(job);
      _mediaAccounts.remove(job);
    }
  }

  @override
  Future<void> cancelImage(String job) async {
    _mediaAccounts[job]?.transport.cancel(job);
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

class PrivateAccountImage extends ConsumerStatefulWidget {
  const PrivateAccountImage({
    super.key,
    required this.account,
    required this.url,
    this.size = 64,
  });
  final String account;
  final String? url;
  final double size;
  @override
  ConsumerState<PrivateAccountImage> createState() =>
      _PrivateAccountImageState();
}

class _PrivateAccountImageState extends ConsumerState<PrivateAccountImage> {
  static int sequence = 0;
  int generation = 0;
  String? job;
  PrivateAccountMedia? loader;
  Uint8List? bytes;
  bool loading = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant PrivateAccountImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account || oldWidget.url != widget.url) {
      load();
    }
  }

  void cancel() {
    generation++;
    final old = job;
    final backend = loader;
    job = null;
    if (old != null && backend != null) {
      unawaited(backend.cancelImage(old).catchError((Object _) {}));
    }
  }

  Future<void> load() async {
    cancel();
    bytes = null;
    final id = generation;
    final url = privateImageUrl(widget.url);
    final backend = ref.read(accountBackendProvider);
    if (url == null || backend is! PrivateAccountMedia) {
      loading = false;
      return;
    }
    final images = backend as PrivateAccountMedia;
    loader = images;
    final own =
        'private-image-${DateTime.now().microsecondsSinceEpoch}-${sequence++}';
    job = own;
    loading = true;
    try {
      final result = await images.image(widget.account, url, own);
      if (mounted && id == generation) {
        setState(() => bytes = result);
      }
    } catch (_) {
      // Private URLs and account failures are intentionally absent from diagnostics.
    } finally {
      if (mounted && id == generation) {
        setState(() {
          loading = false;
          job = null;
        });
      }
    }
  }

  @override
  void dispose() {
    cancel();
    bytes = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: bytes != null
          ? BoundedMedia(
              bytes: bytes!,
              size: widget.size.round(),
              fit: BoxFit.cover,
            )
          : loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.account_circle_outlined),
    ),
  );
}

class _AccountManagerState extends ConsumerState<AccountManager> {
  final service = TextEditingController();
  bool showServiceSettings = false;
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
        ref.invalidate(connectedAccountsProvider);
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
      // Own it before the early return so a cancelled sign-in is released below.
      ownTransaction = start['transaction'] as String;
      if (!mounted || id != generation) return;
      transaction = ownTransaction;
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
            ref.invalidate(connectedAccountsProvider);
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
        if (service.text.trim().isEmpty)
          const Text(
            'Pinterest account access is unavailable until an approved service is configured.',
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy
                ? null
                : () => setState(
                    () => showServiceSettings = !showServiceSettings,
                  ),
            child: Text(
              showServiceSettings
                  ? 'Hide service settings'
                  : 'Advanced service settings',
            ),
          ),
        ),
        if (showServiceSettings) ...[
          TextField(
            controller: service,
            enabled: !busy,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Trusted authentication service HTTPS URL',
            ),
          ),
          const Text(
            'The service receives the authorization tokens for reading your profile, boards and Pins.',
          ),
        ],
        if (service.text.trim().isNotEmpty)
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
              leading: PrivateAccountImage(
                account: account['id'] as String,
                url: privateImageUrl(account['avatar_url']),
                size: 48,
              ),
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
                      ref.invalidate(connectedAccountsProvider);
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
  int releasedRows = 0;
  bool retryMore = false;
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

  @override
  void didUpdateWidget(covariant AccountContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account['id'] != widget.account['id']) {
      query.clear();
      load();
    }
  }

  Future<void> load({bool more = false}) async {
    final id = ++generation;
    setState(() {
      retryMore = more;
      loading = true;
      error = null;
      if (!more) {
        items = [];
        bookmark = null;
        releasedRows = 0;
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
        final next = page['bookmark'];
        if (next != null && (next is! String || next.length > 4096)) {
          throw const FormatException('Invalid account page cursor');
        }
        setState(() {
          final incoming = (page['items'] as List).cast<Json>();
          final distinct = {
            ...items.map((row) => row['id']),
            ...incoming.map((row) => row['id']),
          }.length;
          final window = privateAccountWindow(items, incoming);
          releasedRows += distinct - window.length;
          items = window;
          bookmark = next as String?;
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

  Future<void> showDetails(Json item) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        item['name'] as String? ?? item['title'] as String? ?? 'Account item',
      ),
      content: SizedBox(
        width: 440,
        height: 360,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PrivateAccountImage(
                account: widget.account['id'] as String,
                url: item['preview_url'] as String?,
                size: 192,
              ),
              const SizedBox(height: 12),
              if (item['owner_username'] != null)
                Text('Board owner: ${item['owner_username']}'),
              if (item['privacy'] != null)
                Text('Provider privacy: ${item['privacy']}'),
              SelectableText(item['description'] as String? ?? ''),
              const SizedBox(height: 12),
              const Text(
                'Private read-only content. No favorite, public cache, export or download action is enabled here.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.account['username'] as String? ?? 'Pinterest'),
    ),
    body: Column(
      children: [
        ListTile(
          leading: PrivateAccountImage(
            account: widget.account['id'] as String,
            url: privateImageUrl(widget.account['avatar_url']),
            size: 48,
          ),
          title: Text(
            widget.account['username'] as String? ?? 'Pinterest account',
          ),
          subtitle: const Text(
            'Read-only private account session · no public cache or library export',
          ),
        ),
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
        if (releasedRows > 0)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '$releasedRows earlier account rows released from memory; current window is limited to 300 rows / 2 MiB.',
            ),
          ),
        if (error != null)
          ListTile(
            title: Text(error!),
            trailing: TextButton(
              onPressed: () => load(more: retryMore),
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
                    leading: PrivateAccountImage(
                      account: widget.account['id'] as String,
                      url: item['preview_url'] as String?,
                      size: 64,
                    ),
                    trailing: IconButton(
                      tooltip: 'Account item details',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDetails(item),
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
