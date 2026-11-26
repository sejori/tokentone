import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'conversation.dart';
import 'doubleword_client.dart';
import 'speech.dart';

void main() => runApp(const TokenToneApp());

const _storage = FlutterSecureStorage();
const _keyApiKey = 'doubleword_api_key';
const _keyModel = 'doubleword_model';

class TokenToneApp extends StatelessWidget {
  const TokenToneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TokenTone',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      home: const Home(),
    );
  }
}

class Settings {
  const Settings(this.apiKey, this.model);
  final String apiKey;
  final String model;
}

/// Loads saved settings and shows either setup or the conversation.
class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Settings? _settings;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = await _storage.read(key: _keyApiKey);
    final model = await _storage.read(key: _keyModel);
    setState(() {
      _settings = key != null && model != null ? Settings(key, model) : null;
      _loaded = true;
    });
  }

  Future<void> _openSettings() async {
    final saved = await Navigator.of(context).push<Settings>(
      MaterialPageRoute(builder: (_) => SettingsScreen(initial: _settings)),
    );
    if (saved != null) setState(() => _settings = saved);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final settings = _settings;
    if (settings == null) {
      return SettingsScreen(
        initial: null,
        onSaved: (s) => setState(() => _settings = s),
      );
    }
    return ConversationScreen(
      // New settings → fresh conversation.
      key: ValueKey('${settings.apiKey}/${settings.model}'),
      settings: settings,
      onOpenSettings: _openSettings,
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.initial, this.onSaved});

  final Settings? initial;

  /// Used for first-run setup; otherwise the screen pops with the result.
  final ValueChanged<Settings>? onSaved;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _keyController = TextEditingController(
    text: widget.initial?.apiKey ?? '',
  );
  List<String> _models = [];
  String? _model;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _model = widget.initial?.model;
    if (_keyController.text.isNotEmpty) _loadModels();
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _loadModels() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final models = await DoublewordClient(apiKey: _keyController.text.trim())
          .listModels();
      setState(() {
        _models = models;
        if (!models.contains(_model)) {
          _model = models.isEmpty ? null : models.first;
        }
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final settings = Settings(_keyController.text.trim(), _model!);
    await _storage.write(key: _keyApiKey, value: settings.apiKey);
    await _storage.write(key: _keyModel, value: settings.model);
    if (!mounted) return;
    if (widget.onSaved != null) {
      widget.onSaved!(settings);
    } else {
      Navigator.of(context).pop(settings);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('TokenTone setup')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _keyController,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Doubleword API key',
              helperText: 'Create one at app.doubleword.ai',
            ),
            onSubmitted: (_) => _loadModels(),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: _loading ? null : _loadModels,
            child: Text(_loading ? 'Loading…' : 'Load models'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_models.isNotEmpty) ...[
            const SizedBox(height: 24),
            DropdownButtonFormField<String>(
              initialValue: _model,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Model'),
              items: [
                for (final m in _models)
                  DropdownMenuItem(value: m, child: Text(m)),
              ],
              onChanged: (m) => setState(() => _model = m),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _model == null ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ],
      ),
    );
  }
}

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    super.key,
    required this.settings,
    required this.onOpenSettings,
  });

  final Settings settings;
  final VoidCallback onOpenSettings;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  late final Conversation _conversation = Conversation(
    client: DoublewordClient(apiKey: widget.settings.apiKey),
    model: widget.settings.model,
    input: DeviceSpeechInput(),
    output: DeviceSpeechOutput(),
  );
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _conversation.addListener(_onChange);
  }

  void _onChange() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _conversation.removeListener(_onChange);
    _conversation.stop();
    _conversation.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onOrbTap() {
    final c = _conversation;
    switch (c.state) {
      case ConversationState.idle:
        c.start();
      case ConversationState.thinking:
      case ConversationState.speaking:
        c.interrupt();
      case ConversationState.listening:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _conversation;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.settings.model, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: c.running ? null : widget.onOpenSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                children: [
                  for (final t in c.turns) _Bubble(turn: t),
                  if (c.partial.isNotEmpty)
                    _Bubble(turn: Turn('user', c.partial), live: true),
                ],
              ),
            ),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(c.error!, style: TextStyle(color: scheme.error)),
              ),
            if (c.notice != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(c.notice!),
              ),
            _TraceLine(trace: c.lastTrace),
            const SizedBox(height: 8),
            _Orb(state: c.state, onTap: _onOrbTap),
            SizedBox(
              height: 48,
              child: c.running
                  ? TextButton(
                      onPressed: c.stop,
                      child: const Text('End conversation'),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _Orb extends StatelessWidget {
  const _Orb({required this.state, required this.onTap});

  final ConversationState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, label, color) = switch (state) {
      ConversationState.idle => (Icons.mic, 'Tap to talk', scheme.primary),
      ConversationState.listening => (
        Icons.hearing,
        'Listening…',
        scheme.tertiary,
      ),
      ConversationState.thinking => (
        Icons.more_horiz,
        'Thinking… tap to cut in',
        scheme.secondary,
      ),
      ConversationState.speaking => (
        Icons.graphic_eq,
        'Speaking… tap to cut in',
        scheme.secondary,
      ),
    };
    return Column(
      children: [
        GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: state == ConversationState.listening ? 112 : 96,
            height: state == ConversationState.listening ? 112 : 96,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(icon, size: 44, color: scheme.onPrimary),
          ),
        ),
        const SizedBox(height: 8),
        Text(label),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.turn, this.live = false});

  final Turn turn;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mine = turn.role == 'user';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: SelectableText(
          turn.interrupted ? '${turn.text} —' : turn.text,
          style: TextStyle(
            fontStyle: live ? FontStyle.italic : FontStyle.normal,
            color: mine ? scheme.onPrimaryContainer : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// Latency of the last exchange, so the PoC is measured, not felt.
class _TraceLine extends StatelessWidget {
  const _TraceLine({required this.trace});

  final TurnTrace? trace;

  @override
  Widget build(BuildContext context) {
    final t = trace;
    if (t == null) return const SizedBox.shrink();
    String ms(Duration? d) => d == null ? '–' : '${d.inMilliseconds} ms';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        'reply in ${ms(t.total)}  ·  endpoint ${ms(t.endpointing)}'
        '  ·  TTFT ${ms(t.timeToFirstToken)}'
        '  ·  to audio ${ms(t.tokenToAudio)}',
        style: Theme.of(context).textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
    );
  }
}
