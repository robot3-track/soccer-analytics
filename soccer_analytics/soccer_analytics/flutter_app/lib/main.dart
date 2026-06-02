// ============================================================
// Soccer Analytics — Flutter Mobile App
// Compatible with: Android (APK) & iOS (IPA)
// ============================================================
// pubspec.yaml dependencies:
//   flutter_svg: ^2.0.10
//   web_socket_channel: ^2.4.5
//   http: ^1.2.2
//   file_picker: ^8.1.2
//   provider: ^6.1.2
//   fl_chart: ^0.68.0
//   sqflite: ^2.3.3+1
//   path_provider: ^2.1.3
//   pdf: ^3.11.1
//   share_plus: ^10.0.2
//   video_player: ^2.9.1
//   cached_network_image: ^3.4.1
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

// ─── App Entry ───────────────────────────────────────────────────────────────

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AnalysisState()),
        ChangeNotifierProvider(create: (_) => AppSettings()),
      ],
      child: const SoccerAnalyticsApp(),
    ),
  );
}

// ─── App State ────────────────────────────────────────────────────────────────

class AnalysisState extends ChangeNotifier {
  String serverUrl = 'ws://localhost:8000';
  String apiUrl = 'http://localhost:8000';

  bool isAnalyzing = false;
  double progress = 0.0;
  String statusMessage = 'Ready';

  Map<String, dynamic>? analysisResult;
  Map<int, PlayerData> players = {};
  List<PassEdge> passNetwork = [];
  List<List<double>> heatmapA = [];
  List<List<double>> heatmapB = [];

  // Real-time frame data (streaming)
  List<PlayerPosition> livePositions = [];
  Map<int, double> liveSpeeds = {};
  PlayerData? selectedPlayer;

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;

  // ─── Server Connection ───────────────────────────────────────────

  Future<bool> testConnection() async {
    try {
      final res = await http.get(Uri.parse('$apiUrl/health'))
          .timeout(const Duration(seconds: 5));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  void connectWebSocket() {
    _wsChannel = WebSocketChannel.connect(Uri.parse('$serverUrl/ws/stream'));
    _wsSub = _wsChannel!.stream.listen(
      (data) => _handleWsMessage(json.decode(data as String)),
      onError: (e) => statusMessage = 'WS Error: $e',
    );
  }

  void _handleWsMessage(Map<String, dynamic> msg) {
    final type = msg['type'] as String;
    switch (type) {
      case 'frame':
        _updateLiveFrame(msg);
        break;
      case 'progress':
        progress = (msg['percent'] as num).toDouble() / 100;
        statusMessage = 'Analyzing... ${msg['percent']}%';
        break;
      case 'analysis_complete':
        isAnalyzing = false;
        statusMessage = 'Analysis complete';
        _loadResults(msg['key'] as String);
        break;
      case 'error':
        isAnalyzing = false;
        statusMessage = 'Error: ${msg['message']}';
        break;
    }
    notifyListeners();
  }

  void _updateLiveFrame(Map<String, dynamic> msg) {
    final rawPlayers = msg['players'] as List;
    livePositions = rawPlayers
        .map((p) => PlayerPosition.fromJson(p as Map<String, dynamic>))
        .toList();
    for (var p in livePositions) {
      liveSpeeds[p.id] = p.speed;
    }
  }

  // ─── Video Analysis ──────────────────────────────────────────────

  Future<void> analyzeLocalFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;

    final file = File(result.files.first.path!);
    await _uploadAndAnalyze(file);
  }

  Future<void> analyzeUrl(String url) async {
    isAnalyzing = true;
    statusMessage = 'Downloading video...';
    notifyListeners();

    try {
      await http.post(
        Uri.parse('$apiUrl/analyze/url'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'url': url, 'model_size': 'yolov8m'}),
      );
    } catch (e) {
      isAnalyzing = false;
      statusMessage = 'Failed: $e';
      notifyListeners();
    }
  }

  Future<void> _uploadAndAnalyze(File file) async {
    isAnalyzing = true;
    progress = 0.0;
    statusMessage = 'Uploading video...';
    notifyListeners();

    try {
      final req = http.MultipartRequest(
        'POST', Uri.parse('$apiUrl/analyze/upload'),
      );
      req.files.add(await http.MultipartFile.fromPath('file', file.path));
      req.fields['model_size'] = 'yolov8m';
      await req.send();
      statusMessage = 'Analysis queued — watch progress...';
    } catch (e) {
      isAnalyzing = false;
      statusMessage = 'Upload failed: $e';
    }
    notifyListeners();
  }

  Future<void> _loadResults(String key) async {
    try {
      final res = await http.get(Uri.parse('$apiUrl/results/$key'));
      if (res.statusCode == 200) {
        analysisResult = json.decode(res.body) as Map<String, dynamic>;
        _parseResults();
      }
    } catch (e) {
      statusMessage = 'Failed to load results: $e';
    }
    notifyListeners();
  }

  void _parseResults() {
    if (analysisResult == null) return;
    final rawPlayers = analysisResult!['players'] as Map<String, dynamic>;
    players = rawPlayers.map((k, v) =>
        MapEntry(int.parse(k), PlayerData.fromJson(v as Map<String, dynamic>)));

    final network = analysisResult!['pass_network'] as List;
    passNetwork = network
        .map((e) => PassEdge.fromJson(e as Map<String, dynamic>))
        .toList();

    final hmA = analysisResult!['heatmap_data']?['0'] as List?;
    final hmB = analysisResult!['heatmap_data']?['1'] as List?;
    if (hmA != null) {
      heatmapA = hmA
          .map((row) => (row as List).map((v) => (v as num).toDouble()).toList())
          .toList();
    }
    if (hmB != null) {
      heatmapB = hmB
          .map((row) => (row as List).map((v) => (v as num).toDouble()).toList())
          .toList();
    }
  }

  void selectPlayer(PlayerData? p) {
    selectedPlayer = p;
    notifyListeners();
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _wsChannel?.sink.close();
    super.dispose();
  }
}

class AppSettings extends ChangeNotifier {
  String serverUrl = 'http://192.168.1.100:8000'; // Default LAN address
  String modelSize = 'yolov8m';
  bool darkMode = true;
  bool showSpeeds = true;
  bool showTrails = true;

  void update({String? url, String? model, bool? dark, bool? speeds, bool? trails}) {
    if (url != null) serverUrl = url;
    if (model != null) modelSize = model;
    if (dark != null) darkMode = dark;
    if (speeds != null) showSpeeds = speeds;
    if (trails != null) showTrails = trails;
    notifyListeners();
  }
}

// ─── Data Models ─────────────────────────────────────────────────────────────

class PlayerData {
  final int id;
  final int teamId;
  final double maxSpeed;
  final double avgSpeed;
  final double totalDistance;
  final int sprintCount;
  final int passesAttempted;
  final int passesCompleted;
  final int shots;
  final int touches;
  final String positionLabel;

  double get passAccuracy =>
      passesAttempted == 0 ? 0 : passesCompleted / passesAttempted * 100;
  double get xg => shots * 0.15;

  const PlayerData({
    required this.id, required this.teamId, required this.maxSpeed,
    required this.avgSpeed, required this.totalDistance, required this.sprintCount,
    required this.passesAttempted, required this.passesCompleted, required this.shots,
    required this.touches, required this.positionLabel,
  });

  factory PlayerData.fromJson(Map<String, dynamic> j) => PlayerData(
    id: j['player_id'] as int? ?? 0,
    teamId: j['team_id'] as int? ?? 0,
    maxSpeed: (j['max_speed'] as num?)?.toDouble() ?? 0,
    avgSpeed: (j['avg_speed'] as num?)?.toDouble() ?? 0,
    totalDistance: (j['total_distance'] as num?)?.toDouble() ?? 0,
    sprintCount: j['sprint_count'] as int? ?? 0,
    passesAttempted: j['passes_attempted'] as int? ?? 0,
    passesCompleted: j['passes_completed'] as int? ?? 0,
    shots: j['shots'] as int? ?? 0,
    touches: j['touches'] as int? ?? 0,
    positionLabel: j['position_label'] as String? ?? '?',
  );
}

class PlayerPosition {
  final int id;
  final int team;
  final double pitchX;
  final double pitchY;
  final double speed;

  const PlayerPosition({required this.id, required this.team,
    required this.pitchX, required this.pitchY, required this.speed});

  factory PlayerPosition.fromJson(Map<String, dynamic> j) => PlayerPosition(
    id: j['id'] as int,
    team: j['team'] as int,
    pitchX: (j['pitch_x'] as num).toDouble(),
    pitchY: (j['pitch_y'] as num).toDouble(),
    speed: (j['speed'] as num).toDouble(),
  );
}

class PassEdge {
  final int fromId;
  final int toId;
  final int count;
  final int team;

  const PassEdge({required this.fromId, required this.toId,
    required this.count, required this.team});

  factory PassEdge.fromJson(Map<String, dynamic> j) => PassEdge(
    fromId: j['from_id'] as int,
    toId: j['to_id'] as int,
    count: j['count'] as int,
    team: j['team'] as int? ?? 0,
  );
}

// ─── Root App ─────────────────────────────────────────────────────────────────

class SoccerAnalyticsApp extends StatelessWidget {
  const SoccerAnalyticsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AppSettings>(
      builder: (context, settings, _) => MaterialApp(
        title: 'Soccer Analytics',
        debugShowCheckedModeBanner: false,
        theme: _buildTheme(false),
        darkTheme: _buildTheme(true),
        themeMode: settings.darkMode ? ThemeMode.dark : ThemeMode.light,
        home: const HomeScreen(),
      ),
    );
  }

  ThemeData _buildTheme(bool dark) {
    const pitchGreen = Color(0xFF1a5c14);
    const accent = Color(0xFFf4d03f);
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: pitchGreen,
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: pitchGreen,
        secondary: accent,
      ),
      useMaterial3: true,
      fontFamily: 'Roboto',
    );
  }
}

// ─── Home Screen ──────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  final _urlController = TextEditingController();

  static const _tabs = [
    (Icons.sports_soccer, 'Pitch'),
    (Icons.whatshot, 'Heatmap'),
    (Icons.people, 'Players'),
    (Icons.share, 'Passes'),
    (Icons.settings, 'Settings'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AnalysisState>().connectWebSocket();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.sports_soccer, size: 20),
          SizedBox(width: 8),
          Text('Scout AI', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        ]),
        actions: [
          _AnalysisStatusChip(),
          const SizedBox(width: 8),
          _UploadButton(urlController: _urlController),
          const SizedBox(width: 4),
        ],
      ),
      body: _buildBody(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: _tabs.map((t) =>
          NavigationDestination(icon: Icon(t.$1), label: t.$2)
        ).toList(),
      ),
    );
  }

  Widget _buildBody() {
    return switch (_tabIndex) {
      0 => const PitchTrackingView(),
      1 => const HeatmapView(),
      2 => const PlayersListView(),
      3 => const PassNetworkView(),
      4 => const SettingsView(),
      _ => const SizedBox.shrink(),
    };
  }
}

// ─── Analysis Status Chip ─────────────────────────────────────────────────────

class _AnalysisStatusChip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Consumer<AnalysisState>(
      builder: (context, state, _) {
        if (!state.isAnalyzing) {
          return state.analysisResult != null
              ? Chip(
                  label: Text('${state.players.length} players'),
                  avatar: const Icon(Icons.check_circle, size: 14, color: Colors.green),
                )
              : const SizedBox.shrink();
        }
        return SizedBox(
          width: 140,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              LinearProgressIndicator(value: state.progress),
              Text(state.statusMessage,
                  style: const TextStyle(fontSize: 10)),
            ],
          ),
        );
      },
    );
  }
}

// ─── Upload Button ────────────────────────────────────────────────────────────

class _UploadButton extends StatelessWidget {
  final TextEditingController urlController;
  const _UploadButton({required this.urlController});

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.folder_open),
          onPressed: () => context.read<AnalysisState>().analyzeLocalFile(),
          child: const Text('Open local file'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.link),
          onPressed: () => _showUrlDialog(context),
          child: const Text('Analyze from URL'),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        icon: const Icon(Icons.add_circle_outline),
        onPressed: controller.isOpen ? controller.close : controller.open,
        tooltip: 'Load video',
      ),
    );
  }

  void _showUrlDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Video URL'),
        content: TextField(
          controller: urlController,
          decoration: const InputDecoration(
            hintText: 'https://...',
            prefixIcon: Icon(Icons.link),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              ctx.read<AnalysisState>().analyzeUrl(urlController.text);
              Navigator.pop(ctx);
            },
            child: const Text('Analyze'),
          ),
        ],
      ),
    );
  }
}

// ─── Pitch Tracking View ──────────────────────────────────────────────────────

class PitchTrackingView extends StatelessWidget {
  const PitchTrackingView({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Score header
        _ScoreHeader(),
        // Pitch canvas
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Consumer<AnalysisState>(
              builder: (context, state, _) => ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CustomPaint(
                  painter: PitchPainter(
                    players: state.livePositions,
                    selectedId: state.selectedPlayer?.id,
                    showTrails: true,
                    showSpeeds: true,
                  ),
                  child: GestureDetector(
                    onTapDown: (d) => _selectPlayer(context, d.localPosition, state),
                    child: Container(color: Colors.transparent),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Selected player mini-stats
        Consumer<AnalysisState>(
          builder: (_, state, __) => state.selectedPlayer != null
              ? _PlayerMiniCard(player: state.selectedPlayer!)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  void _selectPlayer(BuildContext context, Offset tap, AnalysisState state) {
    // Find closest player to tap position
    // (simplified: in prod, map tap coords to pitch coords)
    final players = state.players.values.toList();
    if (players.isNotEmpty) {
      state.selectPlayer(players.first);
    }
  }
}

class _ScoreHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('Red FC', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFe63946))),
          const SizedBox(width: 12),
          Text('2 — 1',
              style: TextStyle(
                fontSize: 22, fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.secondary,
                fontFamily: 'monospace',
              )),
          const SizedBox(width: 12),
          const Text('Blue City', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF457b9d))),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.red.withOpacity(0.2),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: Colors.red.withOpacity(0.4)),
            ),
            child: const Text('● 67\'', style: TextStyle(fontSize: 11, color: Colors.red)),
          ),
        ],
      ),
    );
  }
}

// ─── Pitch Painter (CustomPainter) ────────────────────────────────────────────

class PitchPainter extends CustomPainter {
  final List<PlayerPosition> players;
  final int? selectedId;
  final bool showTrails;
  final bool showSpeeds;

  // Trail history: player_id → list of Offsets (pitch coords)
  static final Map<int, List<Offset>> _trails = {};

  PitchPainter({required this.players, this.selectedId,
    required this.showTrails, required this.showSpeeds});

  @override
  void paint(Canvas canvas, Size size) {
    _drawPitch(canvas, size);
    _drawPlayers(canvas, size);
  }

  void _drawPitch(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF1e4d1a)..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, paint);

    // Stripes
    final stripePaint = Paint()..color = Colors.black.withOpacity(0.06);
    final sw = size.width / 8;
    for (var i = 0; i < 8; i += 2) {
      canvas.drawRect(Rect.fromLTWH(i * sw, 0, sw, size.height), stripePaint);
    }

    // Lines
    final lp = Paint()
      ..color = Colors.white.withOpacity(0.65)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    const pad = 20.0;
    final r = Rect.fromLTRB(pad, pad, size.width - pad, size.height - pad);
    canvas.drawRect(r, lp);
    // Center line
    canvas.drawLine(Offset(size.width / 2, pad), Offset(size.width / 2, size.height - pad), lp);
    // Center circle
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), size.height * 0.14, lp);
    // Penalty areas
    final paw = size.width * 0.12;
    final pah = size.height * 0.5;
    final pay = (size.height - pah) / 2;
    canvas.drawRect(Rect.fromLTWH(pad, pay, paw, pah), lp);
    canvas.drawRect(Rect.fromLTWH(size.width - pad - paw, pay, paw, pah), lp);
    // Goals
    final gh = size.height * 0.18;
    final gy = (size.height - gh) / 2;
    canvas.drawRect(Rect.fromLTWH(pad - 8, gy, 8, gh), lp);
    canvas.drawRect(Rect.fromLTWH(size.width - pad, gy, 8, gh), lp);
  }

  void _drawPlayers(Canvas canvas, Size size) {
    const pitchW = 105.0, pitchH = 68.0;
    const pad = 20.0;
    final pw = size.width - pad * 2;
    final ph = size.height - pad * 2;

    for (final p in players) {
      final sx = pad + (p.pitchX / pitchW) * pw;
      final sy = pad + (p.pitchY / pitchH) * ph;
      final pos = Offset(sx, sy);
      final color = p.team == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
      final isSelected = p.id == selectedId;

      // Trail
      if (showTrails) {
        _trails[p.id] = (_trails[p.id] ?? [])..add(pos);
        if (_trails[p.id]!.length > 30) _trails[p.id]!.removeAt(0);
        if (_trails[p.id]!.length > 1) {
          final trail = _trails[p.id]!;
          for (var i = 1; i < trail.length; i++) {
            final opacity = i / trail.length * 0.4;
            canvas.drawLine(trail[i - 1], trail[i],
                Paint()..color = color.withOpacity(opacity)..strokeWidth = 1.5);
          }
        }
      }

      // Selection ring
      if (isSelected) {
        canvas.drawCircle(pos, 14,
            Paint()..color = color.withOpacity(0.3)..style = PaintingStyle.fill);
        canvas.drawCircle(pos, 14,
            Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.5);
      }

      // Player dot
      canvas.drawCircle(pos, isSelected ? 9 : 7,
          Paint()..color = color..style = PaintingStyle.fill);
      canvas.drawCircle(pos, isSelected ? 9 : 7,
          Paint()..color = Colors.white.withOpacity(0.7)
              ..style = PaintingStyle.stroke..strokeWidth = 1.5);

      // Jersey number
      const ts = TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.bold);
      final tp = TextPainter(
        text: TextSpan(text: '${p.id + 1}', style: ts),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));

      // Speed label
      if (showSpeeds && p.speed > 0) {
        final speedStyle = TextStyle(
          color: Colors.white.withOpacity(0.9),
          fontSize: 7,
          fontWeight: FontWeight.w500,
        );
        final sp = TextPainter(
          text: TextSpan(text: '${p.speed.toStringAsFixed(0)}', style: speedStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        sp.paint(canvas, Offset(sx - sp.width / 2, sy - 18));
      }
    }
  }

  @override
  bool shouldRepaint(PitchPainter old) =>
      old.players != players || old.selectedId != selectedId;
}

// ─── Player Mini Card ─────────────────────────────────────────────────────────

class _PlayerMiniCard extends StatelessWidget {
  final PlayerData player;
  const _PlayerMiniCard({required this.player});

  @override
  Widget build(BuildContext context) {
    final color = player.teamId == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(backgroundColor: color, child: Text(
              'P${player.id}', style: const TextStyle(color: Colors.white, fontSize: 10),
            )),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Player ${player.id} · ${player.positionLabel}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('${player.totalDistance.toStringAsFixed(1)} km · ${player.maxSpeed.toStringAsFixed(1)} km/h max',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ],
            )),
            _StatPill('${player.passAccuracy.toStringAsFixed(0)}%', 'ACC', Colors.green),
            const SizedBox(width: 8),
            _StatPill('${player.shots}', 'SHT', Colors.orange),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () => _showPlayerDetail(context),
              child: const Text('Detail'),
            ),
          ],
        ),
      ),
    );
  }

  void _showPlayerDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => PlayerDetailSheet(player: player),
    );
  }
}

class _StatPill extends StatelessWidget {
  final String value;
  final String label;
  final Color color;
  const _StatPill(this.value, this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 14)),
        Text(label, style: const TextStyle(fontSize: 9, color: Colors.grey)),
      ],
    );
  }
}

// ─── Player Detail Sheet ──────────────────────────────────────────────────────

class PlayerDetailSheet extends StatelessWidget {
  final PlayerData player;
  const PlayerDetailSheet({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    final color = player.teamId == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (_, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.all(20),
        children: [
          // Header
          Row(children: [
            CircleAvatar(radius: 28, backgroundColor: color,
              child: Text('P${player.id}', style: const TextStyle(color: Colors.white, fontSize: 14))),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Player ${player.id}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              Text('${player.positionLabel} · ${player.teamId == 0 ? "Red FC" : "Blue City"}'),
            ])),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12)),
              child: Text('${player.maxSpeed.toStringAsFixed(0)}',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: color)),
            ),
          ]),
          const SizedBox(height: 24),

          // Stats grid
          _StatsGrid(player: player),
          const SizedBox(height: 20),

          // Radar chart area (placeholder)
          SizedBox(
            height: 200,
            child: _PlayerRadar(player: player),
          ),
          const SizedBox(height: 20),

          // Pass accuracy bar chart
          _PassAccuracyChart(accuracy: player.passAccuracy),
          const SizedBox(height: 20),

          // Export button
          FilledButton.icon(
            icon: const Icon(Icons.share),
            label: const Text('Export Player Report'),
            onPressed: () => _exportReport(context),
          ),
        ],
      ),
    );
  }

  Future<void> _exportReport(BuildContext context) async {
    final report = '''
SOCCER ANALYTICS — PLAYER REPORT
===================================
Player ID: ${player.id}
Position: ${player.positionLabel}
Team: ${player.teamId == 0 ? "Red FC" : "Blue City"}

PHYSICAL PERFORMANCE
  Max Speed:       ${player.maxSpeed} km/h
  Avg Speed:       ${player.avgSpeed} km/h
  Distance:        ${player.totalDistance} km
  Sprints (>25):   ${player.sprintCount}

TECHNICAL PERFORMANCE
  Passes:          ${player.passesAttempted}
  Pass Accuracy:   ${player.passAccuracy.toStringAsFixed(1)}%
  Shots:           ${player.shots}
  xG:              ${player.xg.toStringAsFixed(2)}
  Touches:         ${player.touches}

Generated by Scout AI
''';
    await Share.share(report, subject: 'Player ${player.id} — Scout AI Report');
  }
}

// ─── Stats Grid ───────────────────────────────────────────────────────────────

class _StatsGrid extends StatelessWidget {
  final PlayerData player;
  const _StatsGrid({required this.player});

  @override
  Widget build(BuildContext context) {
    final stats = [
      ('Max Speed', '${player.maxSpeed} km/h', Icons.speed, Colors.orange),
      ('Distance', '${player.totalDistance} km', Icons.directions_run, Colors.blue),
      ('Sprints', '${player.sprintCount}', Icons.flash_on, Colors.yellow),
      ('Pass Acc.', '${player.passAccuracy.toStringAsFixed(0)}%', Icons.swap_horiz, Colors.green),
      ('Shots', '${player.shots}', Icons.sports_soccer, Colors.red),
      ('xG', player.xg.toStringAsFixed(2), Icons.track_changes, Colors.purple),
    ];

    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      childAspectRatio: 1.3,
      children: stats.map((s) => Card(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(s.$3, size: 18, color: s.$4),
            const SizedBox(height: 4),
            Text(s.$2, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(s.$1, style: const TextStyle(fontSize: 9, color: Colors.grey)),
          ]),
        ),
      )).toList(),
    );
  }
}

// ─── Simple Radar Chart ───────────────────────────────────────────────────────

class _PlayerRadar extends StatelessWidget {
  final PlayerData player;
  const _PlayerRadar({required this.player});

  @override
  Widget build(BuildContext context) {
    // Normalize stats to 0-100 scale
    final values = [
      (player.maxSpeed / 35 * 100).clamp(0, 100),
      (player.passAccuracy).clamp(0, 100),
      (player.shots / 10 * 100).clamp(0, 100),
      (player.totalDistance / 12 * 100).clamp(0, 100),
      (player.sprintCount / 20 * 100).clamp(0, 100),
      (player.touches / 60 * 100).clamp(0, 100),
    ];
    const labels = ['Speed', 'Passing', 'Shooting', 'Distance', 'Sprints', 'Touches'];

    return CustomPaint(
      painter: _RadarPainter(values: values, labels: labels,
          color: player.teamId == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d)),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final List<double> values;
  final List<String> labels;
  final Color color;

  const _RadarPainter({required this.values, required this.labels, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = min(cx, cy) - 30;
    final n = values.length;

    // Grid rings
    final gridPaint = Paint()..color = Colors.white.withOpacity(0.1)..style = PaintingStyle.stroke;
    for (var ring = 1; ring <= 4; ring++) {
      final rr = r * ring / 4;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final angle = (2 * pi * i / n) - pi / 2;
        final x = cx + rr * cos(angle);
        final y = cy + rr * sin(angle);
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      path.close();
      canvas.drawPath(path, gridPaint);
    }

    // Value polygon
    final path = Path();
    final fillPaint = Paint()..color = color.withOpacity(0.2)..style = PaintingStyle.fill;
    final strokePaint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2;

    for (var i = 0; i < n; i++) {
      final angle = (2 * pi * i / n) - pi / 2;
      final rv = r * values[i] / 100;
      final x = cx + rv * cos(angle);
      final y = cy + rv * sin(angle);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    path.close();
    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);

    // Labels
    for (var i = 0; i < n; i++) {
      final angle = (2 * pi * i / n) - pi / 2;
      final lx = cx + (r + 20) * cos(angle);
      final ly = cy + (r + 20) * sin(angle);
      final tp = TextPainter(
        text: TextSpan(text: labels[i],
            style: const TextStyle(color: Colors.white70, fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(lx - tp.width / 2, ly - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => false;
}

// ─── Pass Accuracy Chart ──────────────────────────────────────────────────────

class _PassAccuracyChart extends StatelessWidget {
  final double accuracy;
  const _PassAccuracyChart({required this.accuracy});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Pass Accuracy by Zone',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SizedBox(
          height: 140,
          child: BarChart(
            BarChartData(
              maxY: 100,
              borderData: FlBorderData(show: false),
              gridData: const FlGridData(show: false),
              titlesData: FlTitlesData(
                bottomTitles: AxisTitles(sideTitles: SideTitles(
                  showTitles: true,
                  getTitlesWidget: (v, _) => Text(
                    ['Def', 'Mid', 'Att', 'Final'][v.toInt()],
                    style: const TextStyle(fontSize: 10),
                  ),
                )),
                leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
              barGroups: [
                _bar(0, accuracy + 5),
                _bar(1, accuracy),
                _bar(2, accuracy - 8),
                _bar(3, accuracy - 15),
              ],
            ),
          ),
        ),
      ],
    );
  }

  BarChartGroupData _bar(int x, double y) => BarChartGroupData(
    x: x,
    barRods: [BarChartRodData(
      toY: y.clamp(0, 100),
      color: Colors.green.withOpacity(0.7),
      width: 20,
      borderRadius: BorderRadius.circular(4),
    )],
  );
}

// ─── Heatmap View ─────────────────────────────────────────────────────────────

class HeatmapView extends StatefulWidget {
  const HeatmapView({super.key});
  @override State<HeatmapView> createState() => _HeatmapViewState();
}

class _HeatmapViewState extends State<HeatmapView> {
  int _selectedTeam = 0;

  @override
  Widget build(BuildContext context) {
    return Consumer<AnalysisState>(
      builder: (context, state, _) {
        final grid = _selectedTeam == 0 ? state.heatmapA : state.heatmapB;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Red FC'), icon: Icon(Icons.circle, size: 12, color: Color(0xFFe63946))),
                  ButtonSegment(value: 1, label: Text('Blue City'), icon: Icon(Icons.circle, size: 12, color: Color(0xFF457b9d))),
                ],
                selected: {_selectedTeam},
                onSelectionChanged: (s) => setState(() => _selectedTeam = s.first),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: grid.isEmpty
                    ? const Center(child: Text('No heatmap data.\nLoad and analyze a video first.',
                        textAlign: TextAlign.center))
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CustomPaint(
                          painter: HeatmapPainter(
                              grid: grid,
                              teamColor: _selectedTeam == 0
                                  ? const Color(0xFFe63946)
                                  : const Color(0xFF457b9d)),
                        ),
                      ),
              ),
            ),
            // Legend
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Text('Low', style: TextStyle(fontSize: 11)),
                Expanded(child: Container(
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: const LinearGradient(colors: [
                      Color(0xFF0a2a4a), Color(0xFF1a6b8a),
                      Color(0xFF2aaa5c), Color(0xFFf4d03f), Color(0xFFe63946),
                    ]),
                  ),
                )),
                const Text('High', style: TextStyle(fontSize: 11)),
              ]),
            ),
          ],
        );
      },
    );
  }
}

class HeatmapPainter extends CustomPainter {
  final List<List<double>> grid;
  final Color teamColor;
  const HeatmapPainter({required this.grid, required this.teamColor});

  @override
  void paint(Canvas canvas, Size size) {
    if (grid.isEmpty) return;
    final rows = grid.length;
    final cols = grid[0].length;
    final cw = size.width / cols;
    final ch = size.height / rows;

    // Pitch background
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1e4d1a));

    // Heat cells
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final v = grid[r][c].clamp(0.0, 1.0);
        if (v < 0.01) continue;
        final heatColor = _heatColor(v, teamColor);
        canvas.drawRect(
          Rect.fromLTWH(c * cw, r * ch, cw, ch),
          Paint()..color = heatColor.withOpacity(v * 0.85),
        );
      }
    }

    // Overlay pitch lines
    final lp = Paint()..color = Colors.white.withOpacity(0.3)..strokeWidth = 1..style = PaintingStyle.stroke;
    canvas.drawRect(Rect.fromLTRB(10, 10, size.width - 10, size.height - 10), lp);
    canvas.drawLine(Offset(size.width / 2, 10), Offset(size.width / 2, size.height - 10), lp);
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), size.height * 0.15, lp);
  }

  Color _heatColor(double v, Color teamColor) {
    if (v < 0.25) return Color.lerp(const Color(0xFF0a2a4a), const Color(0xFF1a6b8a), v / 0.25)!;
    if (v < 0.5) return Color.lerp(const Color(0xFF1a6b8a), const Color(0xFF2aaa5c), (v - 0.25) / 0.25)!;
    if (v < 0.75) return Color.lerp(const Color(0xFF2aaa5c), const Color(0xFFf4d03f), (v - 0.5) / 0.25)!;
    return Color.lerp(const Color(0xFFf4d03f), teamColor, (v - 0.75) / 0.25)!;
  }

  @override
  bool shouldRepaint(HeatmapPainter old) => old.grid != grid;
}

// ─── Players List View ────────────────────────────────────────────────────────

class PlayersListView extends StatefulWidget {
  const PlayersListView({super.key});
  @override State<PlayersListView> createState() => _PlayersListViewState();
}

class _PlayersListViewState extends State<PlayersListView> {
  String _sort = 'speed';
  int _filterTeam = -1; // -1 = all

  @override
  Widget build(BuildContext context) {
    return Consumer<AnalysisState>(
      builder: (context, state, _) {
        var plist = state.players.values.toList();
        if (_filterTeam >= 0) plist = plist.where((p) => p.teamId == _filterTeam).toList();
        plist.sort((a, b) {
          return switch (_sort) {
            'speed' => b.maxSpeed.compareTo(a.maxSpeed),
            'distance' => b.totalDistance.compareTo(a.totalDistance),
            'passes' => b.passAccuracy.compareTo(a.passAccuracy),
            'shots' => b.shots.compareTo(a.shots),
            _ => 0,
          };
        });

        return Column(
          children: [
            // Controls
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  DropdownButton<String>(
                    value: _sort,
                    items: const [
                      DropdownMenuItem(value: 'speed', child: Text('Sort: Speed')),
                      DropdownMenuItem(value: 'distance', child: Text('Sort: Distance')),
                      DropdownMenuItem(value: 'passes', child: Text('Sort: Pass Acc')),
                      DropdownMenuItem(value: 'shots', child: Text('Sort: Shots')),
                    ],
                    onChanged: (v) => setState(() => _sort = v!),
                  ),
                  const SizedBox(width: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: -1, label: Text('All')),
                      ButtonSegment(value: 0, label: Text('Red')),
                      ButtonSegment(value: 1, label: Text('Blue')),
                    ],
                    selected: {_filterTeam},
                    onSelectionChanged: (s) => setState(() => _filterTeam = s.first),
                  ),
                ],
              ),
            ),
            // List
            Expanded(
              child: plist.isEmpty
                  ? const Center(child: Text('No players detected yet.\nLoad and analyze a video.', textAlign: TextAlign.center))
                  : ListView.builder(
                      itemCount: plist.length,
                      itemBuilder: (_, i) => _PlayerTile(player: plist[i]),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PlayerTile extends StatelessWidget {
  final PlayerData player;
  const _PlayerTile({required this.player});

  @override
  Widget build(BuildContext context) {
    final color = player.teamId == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
    return ListTile(
      leading: CircleAvatar(backgroundColor: color,
          child: Text('${player.positionLabel}',
              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold))),
      title: Text('Player ${player.id}', style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text('${player.maxSpeed.toStringAsFixed(1)} km/h · '
          '${player.totalDistance.toStringAsFixed(1)} km · '
          '${player.passAccuracy.toStringAsFixed(0)}% acc'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (player.shots > 0) Chip(
            label: Text('${player.shots} shots'),
            padding: EdgeInsets.zero,
            labelPadding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          IconButton(
            icon: const Icon(Icons.arrow_forward_ios, size: 14),
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => PlayerDetailSheet(player: player),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Pass Network View ────────────────────────────────────────────────────────

class PassNetworkView extends StatelessWidget {
  const PassNetworkView({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AnalysisState>(
      builder: (context, state, _) => Padding(
        padding: const EdgeInsets.all(12),
        child: state.passNetwork.isEmpty
            ? const Center(child: Text('No pass data yet.\nAnalyze a match first.', textAlign: TextAlign.center))
            : Column(
                children: [
                  const Text('Pass Network', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Expanded(child: CustomPaint(
                    painter: PassNetworkPainter(
                      network: state.passNetwork,
                      players: state.players,
                    ),
                  )),
                  // Top connections
                  const Text('Top Connections', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  ...state.passNetwork.take(5).map((e) => ListTile(
                    dense: true,
                    leading: Icon(Icons.swap_horiz,
                        color: e.team == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d)),
                    title: Text('Player ${e.fromId} → Player ${e.toId}'),
                    trailing: Chip(label: Text('${e.count}x')),
                  )),
                ],
              ),
      ),
    );
  }
}

class PassNetworkPainter extends CustomPainter {
  final List<PassEdge> network;
  final Map<int, PlayerData> players;

  const PassNetworkPainter({required this.network, required this.players});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1e4d1a));
    // Simplified: draw connections as lines between inferred positions
    final positions = <int, Offset>{};
    final plist = players.values.toList();
    for (var i = 0; i < plist.length; i++) {
      final angle = 2 * pi * i / plist.length - pi / 2;
      final cx = size.width / 2 + cos(angle) * size.width * 0.35;
      final cy = size.height / 2 + sin(angle) * size.height * 0.35;
      positions[plist[i].id] = Offset(cx, cy);
    }

    final maxCount = network.isEmpty ? 1 : network.map((e) => e.count).reduce(max);

    for (final edge in network) {
      final from = positions[edge.fromId];
      final to = positions[edge.toId];
      if (from == null || to == null) continue;
      final color = edge.team == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
      canvas.drawLine(from, to, Paint()
        ..color = color.withOpacity(0.3 + 0.5 * edge.count / maxCount)
        ..strokeWidth = 1 + 3 * edge.count / maxCount
        ..style = PaintingStyle.stroke);
    }

    for (final entry in positions.entries) {
      final p = players[entry.key];
      final color = (p?.teamId ?? 0) == 0 ? const Color(0xFFe63946) : const Color(0xFF457b9d);
      canvas.drawCircle(entry.value, 10, Paint()..color = color);
      final tp = TextPainter(
        text: TextSpan(text: '${entry.key}', style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, entry.value - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(PassNetworkPainter old) => false;
}

// ─── Settings View ────────────────────────────────────────────────────────────

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final state = context.watch<AnalysisState>();
    final urlCtrl = TextEditingController(text: settings.serverUrl);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const ListTile(title: Text('SERVER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey))),
        Card(child: Column(children: [
          ListTile(
            title: const Text('Backend URL'),
            subtitle: TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(border: InputBorder.none, hintText: 'http://192.168.x.x:8000'),
              onSubmitted: (v) => settings.update(url: v),
            ),
          ),
          ListTile(
            title: const Text('Test Connection'),
            trailing: FilledButton(
              onPressed: () async {
                final ok = await state.testConnection();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(ok ? '✓ Connected' : '✗ Failed to connect'),
                    backgroundColor: ok ? Colors.green : Colors.red,
                  ));
                }
              },
              child: const Text('Test'),
            ),
          ),
        ])),

        const SizedBox(height: 16),
        const ListTile(title: Text('MODEL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey))),
        Card(child: Column(children: [
          for (final m in ['yolov8n (Fastest)', 'yolov8s', 'yolov8m (Recommended)', 'yolov8x (Most Accurate)', 'yolo11m'])
            RadioListTile<String>(
              title: Text(m),
              value: m.split(' ').first,
              groupValue: settings.modelSize,
              onChanged: (v) => settings.update(model: v),
            ),
        ])),

        const SizedBox(height: 16),
        const ListTile(title: Text('DISPLAY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey))),
        Card(child: Column(children: [
          SwitchListTile(title: const Text('Dark Mode'), value: settings.darkMode,
              onChanged: (v) => settings.update(dark: v)),
          SwitchListTile(title: const Text('Show Speed Labels'), value: settings.showSpeeds,
              onChanged: (v) => settings.update(speeds: v)),
          SwitchListTile(title: const Text('Show Movement Trails'), value: settings.showTrails,
              onChanged: (v) => settings.update(trails: v)),
        ])),

        const SizedBox(height: 16),
        const ListTile(title: Text('ABOUT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey))),
        const Card(child: Column(children: [
          ListTile(title: Text('Version'), trailing: Text('1.0.0')),
          ListTile(title: Text('Engine'), trailing: Text('YOLOv8 / YOLOv11')),
          ListTile(title: Text('Tracker'), trailing: Text('ByteTrack')),
          ListTile(title: Text('Platform'), trailing: Text('Flutter (Android + iOS)')),
        ])),
      ],
    );
  }
}
