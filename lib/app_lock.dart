import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'workspace_ui.dart';

const int lockIterations = 210000;

Uint8List deriveLockKey(String password, List<int> salt, int iterations) {
  final hmac = Hmac(sha256, utf8.encode(password));
  var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

class LockCredential {
  const LockCredential(this.salt, this.digest);
  final List<int> salt, digest;
  static Future<LockCredential> create(String password) async {
    if (password.length < 8 || password.length > 128) {
      throw const FormatException('Use 8–128 characters.');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final digest =
        await Isolate.run(() => deriveLockKey(password, salt, lockIterations));
    return LockCredential(salt, digest);
  }

  static LockCredential decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map ||
        json['version'] != 1 ||
        json['iterations'] != lockIterations) {
      throw const FormatException('Unknown lock format');
    }
    final salt = base64Decode(json['salt'] as String);
    final digest = base64Decode(json['digest'] as String);
    if (salt.length != 16 || digest.length != 32)
      throw const FormatException('Invalid lock record');
    return LockCredential(salt, digest);
  }

  String encode() => jsonEncode({
        'version': 1,
        'iterations': lockIterations,
        'salt': base64Encode(salt),
        'digest': base64Encode(digest)
      });
  Future<bool> verify(String password) async {
    if (password.length > 128) return false;
    final s = List<int>.of(salt);
    final candidate =
        await Isolate.run(() => deriveLockKey(password, s, lockIterations));
    var mismatch = 0;
    for (var i = 0; i < digest.length; i++) {
      mismatch |= candidate[i] ^ digest[i];
    }
    return mismatch == 0;
  }
}

class LockStore {
  LockStore(this.file);
  final File file;
  Future<LockCredential?> read() async {
    if (!await file.exists()) return null;
    if (await file.length() > 4096)
      throw const FormatException('Invalid lock record');
    return LockCredential.decode(await file.readAsString());
  }

  Future<void> write(LockCredential credential) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(credential.encode(), flush: true);
    await temp.rename(file.path);
  }
}

/// Local UI lock, not database encryption. Credentials are deliberately
/// outside the ledger database so restoring a backup cannot replace them.
class AppLock extends StatefulWidget {
  const AppLock(
      {super.key,
      required this.store,
      required this.child,
      required this.request,
      this.clock});
  final LockStore store;
  final Widget child;
  final ValueNotifier<int> request;
  final DateTime Function()? clock;
  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
  LockCredential? credential;
  bool loading = true,
      locked = true,
      setup = false,
      busy = false,
      failed = false;
  int failures = 0;
  DateTime? backgrounded, retryAfter;
  final password = TextEditingController(), confirm = TextEditingController();
  String? message;
  DateTime now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.request.addListener(manualLock);
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      final saved = await widget.store.read();
      if (mounted)
        setState(() {
          credential = saved;
          locked = saved != null;
          setup = false;
          failed = false;
          loading = false;
          message = null;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          failed = true;
          locked = true;
          loading = false;
          message =
              'App lock could not be read. Retry; company data has not been changed.';
        });
    }
  }

  void manualLock() {
    if (loading || busy || failed) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      setup = credential == null;
      locked = true;
      message = null;
      password.clear();
      confirm.clear();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      backgrounded ??= now();
    } else if (state == AppLifecycleState.resumed) {
      final start = backgrounded;
      backgrounded = null;
      if (start != null &&
          credential != null &&
          now().difference(start) >= const Duration(seconds: 30)) manualLock();
    }
  }

  Future<void> submit() async {
    if (busy) return;
    final gate = retryAfter;
    if (gate != null && now().isBefore(gate)) {
      setState(
          () => message = 'Too many attempts. Wait 30 seconds and try again.');
      return;
    }
    if (setup &&
        (password.text.length < 8 ||
            password.text.length > 128 ||
            password.text != confirm.text)) {
      setState(
          () => message = 'Use a matching passphrase of 8–128 characters.');
      return;
    }
    setState(() {
      busy = true;
      message = null;
    });
    try {
      if (setup) {
        final next = await LockCredential.create(password.text);
        await widget.store.write(next);
        credential = next;
      } else if (!await credential!.verify(password.text)) {
        failures++;
        if (failures >= 5) {
          retryAfter = now().add(const Duration(seconds: 30));
          failures = 0;
        }
        if (mounted)
          setState(() => message =
              retryAfter != null && now().isBefore(retryAfter!)
                  ? 'Too many attempts. Wait 30 seconds.'
                  : 'Passphrase incorrect.');
        return;
      }
      if (mounted) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() {
          password.clear();
          confirm.clear();
          locked = false;
          setup = false;
          failures = 0;
          retryAfter = null;
        });
      }
    } catch (_) {
      if (mounted)
        setState(() =>
            message = 'Could not save or verify the app lock. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.request.removeListener(manualLock);
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final show = loading || locked;
    return Stack(fit: StackFit.expand, children: [
      Offstage(
          offstage: show,
          child: ExcludeFocus(excluding: show, child: widget.child)),
      if (show)
        MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: Theme.of(context),
            home: Scaffold(
                body: SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: ListView(
                                shrinkWrap: true,
                                padding: const EdgeInsets.all(24),
                                children: [
                                  Center(child:nexaBrandMark(size:68)),
                                  const SizedBox(height: 16),
                                  Text('NexaLedger',
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineMedium),
                                  if (loading)
                                    const Center(
                                        child: CircularProgressIndicator())
                                  else if (failed) ...[
                                    Text(message ?? 'Lock unavailable'),
                                    FilledButton(
                                        onPressed: load,
                                        child: const Text('Retry'))
                                  ] else ...[
                                    Text(
                                        setup
                                            ? 'Set up app lock'
                                            : 'Enter your passphrase',
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge),
                                    if (setup)
                                      const Text(
                                          'Protect access on this device. This does not encrypt the database or exported backups. Keep your passphrase safe; there is no recovery service.'),
                                    const SizedBox(height: 16),
                                    TextField(
                                        key: const Key('lock-password'),
                                        controller: password,
                                        obscureText: true,
                                        enableSuggestions: false,
                                        autocorrect: false,
                                        maxLength: 128,
                                        decoration: const InputDecoration(
                                            labelText: 'Passphrase',
                                            border: OutlineInputBorder()),
                                        onSubmitted: (_) {
                                          if (!setup) submit();
                                        }),
                                    if (setup)
                                      TextField(
                                          key: const Key('lock-confirm'),
                                          controller: confirm,
                                          obscureText: true,
                                          enableSuggestions: false,
                                          autocorrect: false,
                                          maxLength: 128,
                                          decoration: const InputDecoration(
                                              labelText: 'Confirm passphrase',
                                              border: OutlineInputBorder())),
                                    if (message != null)
                                      Text(message!,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error)),
                                    FilledButton(
                                        onPressed: busy ? null : submit,
                                        child: Text(busy
                                            ? 'Please wait…'
                                            : setup
                                                ? 'Enable app lock'
                                                : 'Unlock')),
                                    if (setup)
                                      TextButton(
                                          onPressed: busy
                                              ? null
                                              : () => setState(() {
                                                    password.clear();
                                                    confirm.clear();
                                                    locked = false;
                                                    setup = false;
                                                    message = null;
                                                  }),
                                          child: const Text('Cancel')),
                                  ]
                                ]))))))
    ]);
  }
}
