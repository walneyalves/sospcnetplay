import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(MaterialApp(
    title: 'Meu Player',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: Colors.amber,
        scaffoldBackgroundColor: const Color(0xFF0B1026),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF0B1026)),
        focusColor: Colors.amber.withOpacity(0.35)),
    // Setas do controle remoto saem dos campos de texto
    builder: (c, child) => Shortcuts(shortcuts: const {
      SingleActivator(LogicalKeyboardKey.arrowUp):
          DirectionalFocusIntent(TraversalDirection.up, ignoreTextFields: false),
      SingleActivator(LogicalKeyboardKey.arrowDown):
          DirectionalFocusIntent(TraversalDirection.down, ignoreTextFields: false),
    }, child: child!),
    home: const Login(),
  ));
}

const abas = ['TV', 'Filmes', 'Séries'];

class Item {
  Item(this.nome, this.grupo, this.url, {this.serie, this.logo = ''});
  final String nome, grupo, url, logo;
  final String? serie;
}

class Fonte {
  Fonte(this.host, this.user, this.pass);
  final String host, user, pass;
  bool get xtream => user.isNotEmpty;
  String get base => (host.startsWith('http') ? host : 'http://$host').replaceAll(RegExp(r'/+$'), '');
  String get cred => '${Uri.encodeComponent(user)}/${Uri.encodeComponent(pass)}';

  Future<String> _get(String url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
    if (r.statusCode != 200) throw 'Servidor respondeu ${r.statusCode}';
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  Future<dynamic> api(String acao) async => jsonDecode(await _get(
      '$base/player_api.php?username=${Uri.encodeQueryComponent(user)}&password=${Uri.encodeQueryComponent(pass)}&action=$acao'));

  Future<List<List<Item>>> carregar() async {
    final out = <List<Item>>[[], [], []];
    if (!xtream) {
      var nome = '', grupo = 'Outros', logo = '';
      for (var l in const LineSplitter().convert(await _get(host))) {
        l = l.trim();
        if (l.startsWith('#EXTINF')) {
          grupo = RegExp('group-title="([^"]*)"').firstMatch(l)?.group(1) ?? 'Outros';
          logo = RegExp('tvg-logo="([^"]*)"').firstMatch(l)?.group(1) ?? '';
          nome = l.substring(l.lastIndexOf(',') + 1).trim();
        } else if (l.isNotEmpty && !l.startsWith('#')) {
          final t = l.contains('/series/') ? 2 : l.contains('/movie/') ? 1 : 0;
          out[t].add(Item(nome, grupo, l, logo: logo));
        }
      }
    } else {
      const tipos = [['live', 'streams'], ['vod', 'streams'], ['series', '']];
      for (var t = 0; t < 3; t++) {
        final p = tipos[t][0];
        final cats = {for (final c in await api('get_${p}_categories')) '${c['category_id']}': '${c['category_name']}'};
        final lista = await api(t == 2 ? 'get_series' : 'get_${p}_streams');
        for (final s in lista) {
          final grupo = cats['${s['category_id']}'] ?? 'Outros';
          final id = s['stream_id'];
          final logo = '${s[t == 2 ? 'cover' : 'stream_icon'] ?? ''}';
          out[t].add(t == 0
              ? Item('${s['name']}', grupo, '$base/live/$cred/$id.ts', logo: logo)
              : t == 1
                  ? Item('${s['name']}', grupo, '$base/movie/$cred/$id.${s['container_extension'] ?? 'mp4'}', logo: logo)
                  : Item('${s['name']}', grupo, '', serie: '${s['series_id']}', logo: logo));
        }
      }
    }
    return out;
  }

  Future<List<Item>> episodios(String id) async {
    final dados = await api('get_series_info&series_id=$id');
    final eps = dados['episodes'];
    final temporadas = eps is Map ? eps.values : eps as List;
    return [
      for (final temp in temporadas)
        for (final e in temp)
          Item('T${e['season']} E${e['episode_num']}  ${e['title']}', '',
              '$base/series/$cred/${e['id']}.${e['container_extension'] ?? 'mp4'}')
    ];
  }
}

void abrir(BuildContext c, Widget tela) => Navigator.push(c, MaterialPageRoute(builder: (_) => tela));
void avisar(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final campos = List.generate(3, (_) => TextEditingController());
  bool xtream = true, carregando = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getStringList('fonte');
      if (v == null || !mounted) return;
      setState(() {
        for (var i = 0; i < 3; i++) campos[i].text = v[i];
        xtream = v[1].isNotEmpty;
      });
    });
  }

  Future<void> entrar() async {
    final v = [for (var i = 0; i < 3; i++) i == 0 || xtream ? campos[i].text.trim() : ''];
    if (v[0].isEmpty || (xtream && (v[1].isEmpty || v[2].isEmpty))) {
      return avisar(context, 'Preencha todos os campos');
    }
    setState(() => carregando = true);
    try {
      final fonte = Fonte(v[0], v[1], v[2]);
      final dados = await fonte.carregar();
      if (dados.every((l) => l.isEmpty)) throw 'Lista vazia';
      (await SharedPreferences.getInstance()).setStringList('fonte', v);
      if (mounted) abrir(context, Inicio(fonte, dados));
    } catch (_) {
      // Não mostra o erro bruto: ele traz a senha na URL
      if (mounted) avisar(context, 'Não foi possível carregar. Confira o endereço, usuário e senha.');
    }
    if (mounted) setState(() => carregando = false);
  }

  Widget campo(int i, String rotulo) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(controller: campos[i], obscureText: i == 2, autocorrect: false,
          decoration: InputDecoration(labelText: rotulo, border: const OutlineInputBorder())));

  @override
  Widget build(BuildContext context) => Scaffold(
      body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480),
              child: Column(children: [
                const Text('Meu Player', style: TextStyle(fontSize: 32)),
                const SizedBox(height: 16),
                SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('Xtream')),
                      ButtonSegment(value: false, label: Text('Lista M3U')),
                    ],
                    selected: {xtream},
                    onSelectionChanged: (s) => setState(() => xtream = s.first)),
                campo(0, xtream ? 'DNS (ex.: http://servidor.com:8080)' : 'Link da lista M3U'),
                if (xtream) campo(1, 'Usuário'),
                if (xtream) campo(2, 'Senha'),
                const SizedBox(height: 16),
                FilledButton(autofocus: true, onPressed: carregando ? null : entrar,
                    child: Text(carregando ? 'Carregando...' : 'Entrar')),
              ])))));
}

class Inicio extends StatelessWidget {
  const Inicio(this.fonte, this.dados, {super.key});
  final Fonte fonte;
  final List<List<Item>> dados;

  @override
  Widget build(BuildContext context) {
    const icones = [Icons.live_tv, Icons.movie, Icons.video_library];
    const cores = [
      [Color(0xFF2563EB), Color(0xFF1E1B4B)],
      [Color(0xFFDB2777), Color(0xFF3B0A2A)],
      [Color(0xFF0D9488), Color(0xFF042F2E)],
    ];
    final deitado = MediaQuery.of(context).orientation == Orientation.landscape;
    return Scaffold(
        appBar: AppBar(title: const Text('Meu Player')),
        body: SafeArea(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Flex(direction: deitado ? Axis.horizontal : Axis.vertical, children: [
              for (var t = 0; t < 3; t++)
                Expanded(child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Bloco(abas[t], '${dados[t].length} títulos', icones[t], cores[t], t == 0,
                        () => abrir(context, Categorias(abas[t], fonte, dados[t]))))),
            ]))));
  }
}

class Bloco extends StatefulWidget {
  const Bloco(this.nome, this.info, this.icone, this.cores, this.primeiro, this.tocar, {super.key});
  final String nome, info;
  final IconData icone;
  final List<Color> cores;
  final bool primeiro;
  final VoidCallback tocar;
  @override
  State<Bloco> createState() => _BlocoState();
}

class _BlocoState extends State<Bloco> {
  bool foco = false;

  @override
  Widget build(BuildContext context) => AnimatedScale(
      scale: foco ? 1.04 : 1,
      duration: const Duration(milliseconds: 150),
      child: InkWell(
          autofocus: widget.primeiro,
          onTap: widget.tocar,
          onFocusChange: (f) => setState(() => foco = f),
          child: Container(
              width: double.infinity,
              height: double.infinity,
              decoration: BoxDecoration(
                  gradient: LinearGradient(colors: widget.cores,
                      begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(width: 4, color: foco ? Colors.amber : Colors.transparent)),
              child: FittedBox(fit: BoxFit.scaleDown, child: Column(children: [
                Icon(widget.icone, size: 56),
                Text(widget.nome, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                Text(widget.info),
              ])))));
}

class Categorias extends StatelessWidget {
  const Categorias(this.titulo, this.fonte, this.itens, {super.key});
  final String titulo;
  final Fonte fonte;
  final List<Item> itens;

  @override
  Widget build(BuildContext context) {
    final grupos = <String, List<Item>>{};
    for (final i in itens) (grupos[i.grupo] ??= []).add(i);
    final nomes = grupos.keys.toList();
    return Scaffold(
        appBar: AppBar(title: Text(titulo)),
        body: ListView.builder(
            itemCount: nomes.length,
            itemBuilder: (_, n) => ListTile(
                autofocus: n == 0,
                title: Text(nomes[n]),
                trailing: Text('${grupos[nomes[n]]!.length}'),
                onTap: () => abrir(context, Lista(nomes[n], fonte, grupos[nomes[n]]!)))));
  }
}

class Lista extends StatefulWidget {
  const Lista(this.titulo, this.fonte, this.itens, {super.key});
  final String titulo;
  final Fonte fonte;
  final List<Item> itens;
  @override
  State<Lista> createState() => _ListaState();
}

class _ListaState extends State<Lista> {
  String busca = '';

  Future<void> tocar(Item i) async {
    if (i.serie == null) return abrir(context, Tocador(i));
    try {
      final eps = await widget.fonte.episodios(i.serie!);
      if (mounted) abrir(context, Lista(i.nome, widget.fonte, eps));
    } catch (_) {
      if (mounted) avisar(context, 'Não foi possível abrir a série');
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.itens.where((i) => i.nome.toLowerCase().contains(busca)).toList();
    return Scaffold(
        appBar: AppBar(title: Text(widget.titulo)),
        body: Column(children: [
          Padding(padding: const EdgeInsets.all(8), child: TextField(
              decoration: const InputDecoration(hintText: 'Buscar nesta categoria'),
              onChanged: (t) => setState(() => busca = t.toLowerCase()))),
          Expanded(child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170, childAspectRatio: 0.65,
                  crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: v.length,
              itemBuilder: (_, n) => Cartao(v[n], n == 0, () => tocar(v[n])))),
        ]));
  }
}

class Cartao extends StatefulWidget {
  const Cartao(this.item, this.primeiro, this.tocar, {super.key});
  final Item item;
  final bool primeiro;
  final VoidCallback tocar;
  @override
  State<Cartao> createState() => _CartaoState();
}

class _CartaoState extends State<Cartao> {
  bool foco = false;

  @override
  Widget build(BuildContext context) {
    const semImagem = Center(child: Icon(Icons.live_tv, size: 48));
    return InkWell(
        autofocus: widget.primeiro,
        onTap: widget.tocar,
        onFocusChange: (f) => setState(() => foco = f),
        child: Container(
            decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(width: 3, color: foco ? Colors.amber : Colors.transparent)),
            padding: const EdgeInsets.all(4),
            child: Column(children: [
              Expanded(child: widget.item.logo.isEmpty
                  ? semImagem
                  : Image.network(widget.item.logo,
                      width: double.infinity, fit: BoxFit.contain, cacheWidth: 300,
                      errorBuilder: (_, __, ___) => semImagem)),
              const SizedBox(height: 4),
              Text(widget.item.nome, maxLines: 2, overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center),
            ])));
  }
}

class Tocador extends StatefulWidget {
  const Tocador(this.item, {super.key});
  final Item item;
  @override
  State<Tocador> createState() => _TocadorState();
}

class _TocadorState extends State<Tocador> {
  final player = Player();
  late final video = VideoController(player);
  final raiz = FocusNode(), botaoPlay = FocusNode();
  Timer? timer;
  bool visivel = true;
  bool get aoVivo => widget.item.url.contains('/live/');
  String get chave => 'pos:${widget.item.url}';

  @override
  void initState() {
    super.initState();
    iniciar();
    mostrar();
  }

  Future<void> iniciar() async {
    final s = (await SharedPreferences.getInstance()).getInt(chave) ?? 0;
    if (mounted) player.open(Media(widget.item.url, start: s > 0 ? Duration(seconds: s) : null));
  }

  Future<void> salvar(Duration pos, Duration total) async {
    if (aoVivo || total.inSeconds == 0 || pos.inSeconds < 10) return;
    final p = await SharedPreferences.getInstance();
    pos.inSeconds > total.inSeconds * 0.95 ? p.remove(chave) : p.setInt(chave, pos.inSeconds);
  }

  @override
  void dispose() {
    salvar(player.state.position, player.state.duration);
    timer?.cancel();
    raiz.dispose();
    botaoPlay.dispose();
    player.dispose();
    super.dispose();
  }

  void mostrar() {
    timer?.cancel();
    if (!visivel) {
      setState(() => visivel = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => botaoPlay.requestFocus());
    }
    timer = Timer(const Duration(seconds: 5), esconder);
  }

  void esconder() {
    if (!mounted) return;
    raiz.requestFocus();
    setState(() => visivel = false);
  }

  void pular(int s) {
    player.seek(player.state.position + Duration(seconds: s));
    mostrar();
  }

  KeyEventResult tecla(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.mediaPlayPause) player.playOrPause();
    if (k == LogicalKeyboardKey.mediaFastForward) pular(30);
    if (k == LogicalKeyboardKey.mediaRewind) pular(-30);
    if (!visivel) {
      if (k == LogicalKeyboardKey.arrowLeft) pular(-10);
      if (k == LogicalKeyboardKey.arrowRight) pular(10);
      mostrar();
      return KeyEventResult.handled;
    }
    mostrar();
    return KeyEventResult.ignored;
  }

  String idioma(String id, String? titulo, String? lingua) {
    if (id == 'auto') return 'Automático';
    if (id == 'no') return 'Desligado';
    const nomes = {'por': 'Português', 'pt': 'Português', 'eng': 'Inglês', 'en': 'Inglês',
        'spa': 'Espanhol', 'es': 'Espanhol'};
    final partes = [if (lingua != null) nomes[lingua] ?? lingua, if (titulo != null) titulo];
    return partes.isEmpty ? 'Faixa $id' : partes.join(' - ');
  }

  Future<void> escolher(String titulo, List<(String, VoidCallback)> opcoes) async {
    timer?.cancel();
    await showDialog(context: context, builder: (c) => SimpleDialog(title: Text(titulo), children: [
      for (var i = 0; i < opcoes.length; i++)
        ListTile(autofocus: i == 0, title: Text(opcoes[i].$1), onTap: () {
          opcoes[i].$2();
          Navigator.pop(c);
        })
    ]));
    if (mounted) mostrar();
  }

  String hora(Duration d) => d.toString().split('.').first;

  Widget controles() => Container(
      color: Colors.black54,
      padding: const EdgeInsets.all(24),
      child: SafeArea(child: Column(children: [
        Text(widget.item.nome, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        const Spacer(),
        if (!aoVivo)
          StreamBuilder(stream: player.stream.position, builder: (_, __) {
            final pos = player.state.position, total = player.state.duration;
            final max = total.inSeconds.toDouble();
            return Row(children: [
              Text(hora(pos)),
              Expanded(child: ExcludeFocus(child: Slider(
                  max: max > 0 ? max : 1,
                  value: pos.inSeconds.toDouble().clamp(0, max > 0 ? max : 1),
                  onChanged: (v) {
                    player.seek(Duration(seconds: v.toInt()));
                    mostrar();
                  }))),
              Text(hora(total)),
            ]);
          }),
        Wrap(alignment: WrapAlignment.center, spacing: 16, children: [
          if (!aoVivo)
            IconButton(iconSize: 40, icon: const Icon(Icons.replay_10), onPressed: () => pular(-10)),
          StreamBuilder(stream: player.stream.playing, builder: (_, __) => IconButton.filled(
              focusNode: botaoPlay, autofocus: true, iconSize: 40,
              icon: Icon(player.state.playing ? Icons.pause : Icons.play_arrow),
              onPressed: player.playOrPause)),
          if (!aoVivo)
            IconButton(iconSize: 40, icon: const Icon(Icons.forward_10), onPressed: () => pular(10)),
          TextButton.icon(icon: const Icon(Icons.audiotrack), label: const Text('Áudio'),
              onPressed: () => escolher('Áudio', [
                    for (final a in player.state.tracks.audio)
                      (idioma(a.id, a.title, a.language), () => player.setAudioTrack(a))
                  ])),
          TextButton.icon(icon: const Icon(Icons.subtitles), label: const Text('Legendas'),
              onPressed: () => escolher('Legendas', [
                    for (final l in player.state.tracks.subtitle)
                      (idioma(l.id, l.title, l.language), () => player.setSubtitleTrack(l))
                  ])),
        ]),
      ])));

  @override
  Widget build(BuildContext context) => Scaffold(
      backgroundColor: Colors.black,
      body: Focus(focusNode: raiz, onKeyEvent: tecla, child: GestureDetector(
          onTap: () => visivel ? esconder() : mostrar(),
          child: Stack(fit: StackFit.expand, children: [
            Video(controller: video, controls: NoVideoControls),
            if (visivel) controles(),
          ]))));
}
