import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const RadarApp());

const ungu = Color(0xFF6C2BD9);
const unguMuda = Color(0xFFEDE7FB);
const latar = Color(0xFFF4F4F7);
const layanan = ['GrabBike Hemat','GrabBike Standar','GrabFood','GrabMart','GrabExpress'];
bool isBike(String s) => s.startsWith('GrabBike');

String rp(int v) {
  final s = v.toString();
  final b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return 'Rp$b';
}
String dur(int detik) {
  if (detik < 0) detik = 0;
  final h = detik ~/ 3600, m = (detik % 3600) ~/ 60, s = detik % 60;
  String dua(int x) => x.toString().padLeft(2, '0');
  return h > 0 ? '$h:${dua(m)}:${dua(s)}' : '${dua(m)}:${dua(s)}';
}
String kmFmt(double v) => '${v.toStringAsFixed(1).replaceAll('.', ',')} km';

class RadarApp extends StatelessWidget {
  const RadarApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          scaffoldBackgroundColor: latar,
          colorScheme: ColorScheme.fromSeed(seedColor: ungu),
          fontFamily: 'Roboto',
        ),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String service = 'GrabFood';
  final namaC = TextEditingController();
  final argoC = TextEditingController();

  List<dynamic> orders = [];      // riwayat selesai/batal
  List<dynamic> trips = [];       // trip aktif (bisa gabungan)
  List<dynamic> titik = [];       // titik standby yang diingat

  int target = 200000;
  bool kerja = false;
  bool istirahat = false;
  int? mulaiKerja;      // epoch ms
  int istirahatTotal = 0; // detik
  int? istirahatMulai;
  int? nungguMulai;     // total nunggu sejak order terakhir
  int? segmenMulai;     // nunggu di titik ini
  String standbyNama = 'Belum catat titik';
  double? standbyLat, standbyLng;
  bool gpsSibuk = false;

  Timer? timer;
  int get nowMs => DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    muat();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  Future<void> muat() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('radar_v3');
    if (raw == null) return;
    final d = jsonDecode(raw) as Map<String, dynamic>;
    setState(() {
      orders = d['orders'] ?? [];
      trips = d['trips'] ?? [];
      titik = d['titik'] ?? [];
      target = d['target'] ?? 200000;
      kerja = d['kerja'] ?? false;
      istirahat = d['istirahat'] ?? false;
      mulaiKerja = d['mulaiKerja'];
      istirahatTotal = d['istirahatTotal'] ?? 0;
      istirahatMulai = d['istirahatMulai'];
      nungguMulai = d['nungguMulai'];
      segmenMulai = d['segmenMulai'];
      standbyNama = d['standbyNama'] ?? standbyNama;
      standbyLat = (d['standbyLat'] as num?)?.toDouble();
      standbyLng = (d['standbyLng'] as num?)?.toDouble();
    });
  }

  Future<void> simpan() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('radar_v3', jsonEncode({
      'orders': orders, 'trips': trips, 'titik': titik, 'target': target,
      'kerja': kerja, 'istirahat': istirahat, 'mulaiKerja': mulaiKerja,
      'istirahatTotal': istirahatTotal, 'istirahatMulai': istirahatMulai,
      'nungguMulai': nungguMulai, 'segmenMulai': segmenMulai,
      'standbyNama': standbyNama, 'standbyLat': standbyLat, 'standbyLng': standbyLng,
    }));
  }

  // ---------- hitungan hari ini ----------
  bool hariIni(dynamic o) =>
      (o['tgl'] as String).startsWith(DateTime.now().toIso8601String().substring(0, 10));
  List<dynamic> get orderHariIni =>
      orders.where((o) => hariIni(o) && o['status'] == 'selesai').toList();
  int get duitHariIni => orderHariIni.fold(0, (a, o) => a + (o['argo'] as int));
  double get kmHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['km'] as num?)?.toDouble() ?? 0));
  double get kosongHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['kosong'] as num?)?.toDouble() ?? 0));
  int get detikKerja {
    if (!kerja || mulaiKerja == null) return 0;
    var d = (nowMs - mulaiKerja!) ~/ 1000 - istirahatTotal;
    if (istirahat && istirahatMulai != null) d -= (nowMs - istirahatMulai!) ~/ 1000;
    return d < 0 ? 0 : d;
  }
  int get rpPerJam => detikKerja > 60 ? (duitHariIni * 3600 ~/ detikKerja) : 0;
  int get detikNunggu {
    if (!kerja || istirahat || trips.isNotEmpty || nungguMulai == null) return 0;
    return (nowMs - nungguMulai!) ~/ 1000;
  }
  int get detikSegmen {
    if (!kerja || istirahat || trips.isNotEmpty || segmenMulai == null) return 0;
    return (nowMs - segmenMulai!) ~/ 1000;
  }

  // ---------- GPS ----------
  Future<Position?> ambilGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var izin = await Geolocator.checkPermission();
      if (izin == LocationPermission.denied) izin = await Geolocator.requestPermission();
      if (izin == LocationPermission.denied || izin == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
    } catch (_) { return null; }
  }

  Future<String?> namaJalan(double lat, double lng) async {
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      final req = await client.getUrl(Uri.parse(
          'https://nominatim.openstreetmap.org/reverse?format=json&lat=$lat&lon=$lng&zoom=17'));
      req.headers.set('User-Agent', 'RadarOjol/3.0');
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await res.transform(utf8.decoder).join();
      final alamat = (jsonDecode(body) as Map)['address'] as Map?;
      if (alamat == null) return null;
      final jalan = alamat['road'] ?? alamat['pedestrian'] ?? alamat['neighbourhood'];
      final area = alamat['suburb'] ?? alamat['village'] ?? alamat['city_district'];
      if (jalan != null && area != null) return '$jalan, $area';
      return (jalan ?? area)?.toString();
    } catch (_) { return null; }
  }

  Future<void> catatStandby() async {
    setState(() => gpsSibuk = true);
    final pos = await ambilGps();
    if (!mounted) return;
    setState(() => gpsSibuk = false);
    if (pos == null) { pesan('GPS nggak kebaca bro, cek izin lokasi'); return; }

    // titik lama dalam radius 150 m?
    String? namaDikenal;
    for (final t in titik) {
      final jarak = Geolocator.distanceBetween(
          pos.latitude, pos.longitude, (t['lat'] as num).toDouble(), (t['lng'] as num).toDouble());
      if (jarak <= 150) { namaDikenal = t['nama']; break; }
    }
    final awal = namaDikenal ?? await namaJalan(pos.latitude, pos.longitude) ?? 'Titik standby';
    if (!mounted) return;

    final c = TextEditingController(text: awal);
    final nama = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Standby di sini'),
        content: TextField(controller: c, autofocus: true,
            decoration: const InputDecoration(labelText: 'Nama titik', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (nama == null || nama.isEmpty) return;
    setState(() {
      standbyNama = nama;
      standbyLat = pos.latitude;
      standbyLng = pos.longitude;
      segmenMulai = nowMs; // segmen titik baru mulai, total nunggu tetap jalan
      nungguMulai ??= nowMs;
      titik.removeWhere((t) => Geolocator.distanceBetween(pos.latitude, pos.longitude,
              (t['lat'] as num).toDouble(), (t['lng'] as num).toDouble()) <= 150);
      titik.add({'nama': nama, 'lat': pos.latitude, 'lng': pos.longitude});
    });
    simpan();
  }

  void pesan(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  // ---------- kerja / istirahat ----------
  void toggleKerja() {
    setState(() {
      if (!kerja) {
        kerja = true; istirahat = false;
        mulaiKerja = nowMs; istirahatTotal = 0; istirahatMulai = null;
        nungguMulai = nowMs; segmenMulai = nowMs;
      } else {
        kerja = false; istirahat = false;
        nungguMulai = null; segmenMulai = null;
      }
    });
    simpan();
  }
  void toggleIstirahat() {
    setState(() {
      if (!istirahat) {
        istirahat = true; istirahatMulai = nowMs;
      } else {
        final lama = istirahatMulai == null ? 0 : (nowMs - istirahatMulai!) ~/ 1000;
        istirahatTotal += lama;
        if (nungguMulai != null) nungguMulai = nungguMulai! + lama * 1000;
        if (segmenMulai != null) segmenMulai = segmenMulai! + lama * 1000;
        istirahat = false; istirahatMulai = null;
      }
    });
    simpan();
  }

  // ---------- trip ----------
  void masukTrip() {
    final argo = int.tryParse(argoC.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (argo <= 0) { pesan('Argo diisi dulu bro'); return; }
    setState(() {
      trips.add({
        'service': service,
        'nama': isBike(service) ? '' : (namaC.text.trim().isEmpty ? '-' : namaC.text.trim()),
        'argo': argo, 'status': 0, 'sejak': nowMs, 'nungguResto': 0,
        'standbyLat': standbyLat, 'standbyLng': standbyLng, 'standbyNama': standbyNama,
        'nungguTotal': detikNunggu, 'nungguSegmen': detikSegmen,
      });
      namaC.clear(); argoC.clear();
    });
    simpan();
  }

  Future<void> majuTrip(int i) async {
    final t = trips[i];
    final pos = await ambilGps();
    if (!mounted) return;
    setState(() {
      if (t['status'] == 0) {
        t['pickupLat'] = pos?.latitude; t['pickupLng'] = pos?.longitude;
        t['status'] = 1; t['sejak'] = nowMs;
      } else if (t['status'] == 1) {
        t['nungguResto'] = (nowMs - (t['sejak'] as int)) ~/ 1000;
        t['status'] = 2; t['sejak'] = nowMs;
      } else {
        double km = 0, kosong = 0;
        if (pos != null && t['pickupLat'] != null) {
          km = Geolocator.distanceBetween((t['pickupLat'] as num).toDouble(),
                  (t['pickupLng'] as num).toDouble(), pos.latitude, pos.longitude) / 1000;
        }
        if (t['pickupLat'] != null && t['standbyLat'] != null) {
          kosong = Geolocator.distanceBetween((t['standbyLat'] as num).toDouble(),
                  (t['standbyLng'] as num).toDouble(), (t['pickupLat'] as num).toDouble(),
                  (t['pickupLng'] as num).toDouble()) / 1000;
        }
        orders.add({
          'tgl': DateTime.now().toIso8601String(), 'service': t['service'],
          'nama': t['nama'], 'argo': t['argo'], 'km': km, 'kosong': kosong,
          'nungguResto': t['nungguResto'], 'status': 'selesai',
          'standbyNama': t['standbyNama'], 'nungguTotal': t['nungguTotal'],
        });
        trips.removeAt(i);
        if (trips.isEmpty && kerja) { nungguMulai = nowMs; segmenMulai = nowMs; }
      }
    });
    simpan();
  }

  void batalTrip(int i) {
    setState(() {
      final t = trips.removeAt(i);
      orders.add({
        'tgl': DateTime.now().toIso8601String(), 'service': t['service'],
        'nama': t['nama'], 'argo': 0, 'km': 0.0, 'kosong': 0.0,
        'nungguResto': t['nungguResto'] ?? 0, 'status': 'batal',
        'standbyNama': t['standbyNama'], 'nungguTotal': t['nungguTotal'],
      });
      if (trips.isEmpty && kerja) { nungguMulai = nowMs; segmenMulai = nowMs; }
    });
    simpan();
  }

  String labelTombol(dynamic t) {
    if (t['status'] == 0) return isBike(t['service']) ? 'Sampai titik jemput' : 'Sampai pickup';
    if (t['status'] == 1) return isBike(t['service']) ? 'Penumpang naik, antar' : 'Dapat makanan, antar';
    return 'Selesai antar';
  }
  String labelStatus(dynamic t) =>
      ['Menuju pickup', isBike(t['service']) ? 'Nunggu penumpang' : 'Nunggu di resto', 'Antar'][t['status'] as int];

  // ---------- potongan UI ----------
  Widget kartu(Widget child, {EdgeInsets? pad}) => Container(
        width: double.infinity,
        padding: pad ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: child,
      );

  Widget formOrderan(VoidCallback refresh) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Orderan baru', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final s in layanan)
          ChoiceChip(
            label: Text(s, style: const TextStyle(fontSize: 12.5)),
            selected: service == s,
            selectedColor: unguMuda,
            showCheckmark: true,
            visualDensity: VisualDensity.compact,
            onSelected: (_) { setState(() => service = s); refresh(); },
          ),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        if (!isBike(service)) ...[
          Expanded(flex: 3, child: TextField(
            controller: namaC,
            decoration: const InputDecoration(
              labelText: 'Nama toko / nama resto', isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
          )),
          const SizedBox(width: 8),
        ],
        Expanded(flex: 2, child: TextField(
          controller: argoC, keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Argo diterima', prefixText: 'Rp ', isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
        )),
      ]),
      const SizedBox(height: 10),
      SizedBox(width: double.infinity, height: 46, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: ungu,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23))),
        onPressed: () { masukTrip(); refresh(); },
        child: const Text('+ MASUKKAN KE TRIP',
            style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5)),
      )),
    ]);
  }

  Widget kartuTrip() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('Trip aktif', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const Spacer(),
        TextButton.icon(
          onPressed: () => showDialog(
            context: context,
            builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
              title: const Text('Order gabungan'),
              content: SingleChildScrollView(child: formOrderan(() {
                setD(() {});
                if (trips.isNotEmpty && argoC.text.isEmpty) Navigator.pop(ctx);
              })),
            )),
          ),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Gabungan'),
        ),
      ]),
      Expanded(child: ListView.separated(
        itemCount: trips.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final t = trips[i];
          final sejak = (nowMs - (t['sejak'] as int)) ~/ 1000;
          return Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: latar, borderRadius: BorderRadius.circular(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(
                  '${t['service']}${(t['nama'] as String).isEmpty ? '' : ' · ${t['nama']}'}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  overflow: TextOverflow.ellipsis)),
                Text(rp(t['argo'] as int), style: const TextStyle(fontWeight: FontWeight.w800)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18, color: Colors.red),
                  tooltip: 'Batal',
                  onPressed: () => batalTrip(i),
                ),
              ]),
              Row(children: [
                for (int s = 0; s < 3; s++) ...[
                  Icon(s == 0 ? Icons.two_wheeler : s == 1 ? Icons.schedule : Icons.inventory_2_outlined,
                      size: 16, color: s <= (t['status'] as int) ? ungu : Colors.grey),
                  const SizedBox(width: 3),
                  Text(['Pickup', 'Nunggu', 'Antar'][s],
                      style: TextStyle(fontSize: 11.5,
                          fontWeight: s == t['status'] ? FontWeight.w800 : FontWeight.normal,
                          color: s <= (t['status'] as int) ? ungu : Colors.grey)),
                  if (s < 2) const Expanded(child: Divider(indent: 6, endIndent: 6)),
                ],
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Text('${labelStatus(t)} · ${dur(sejak)}',
                    style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
                const Spacer(),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: ungu,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  onPressed: () => majuTrip(i),
                  child: Text(labelTombol(t), style: const TextStyle(fontSize: 12.5)),
                ),
              ]),
            ]),
          );
        },
      )),
    ]);
  }

  Future<void> editTarget() async {
    final c = TextEditingController(text: target.toString());
    final v = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Target harian'),
        content: TextField(controller: c, keyboardType: TextInputType.number, autofocus: true,
            decoration: const InputDecoration(prefixText: 'Rp ', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(
                  context, int.tryParse(c.text.replaceAll(RegExp(r'[^0-9]'), ''))),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (v != null && v > 0) { setState(() => target = v); simpan(); }
  }

  @override
  Widget build(BuildContext context) {
    final persen = target == 0 ? 0.0 : (duitHariIni / target).clamp(0.0, 1.0);
    final kurang = target - duitHariIni;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(children: [
            // header
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('Radar', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900)),
              const Text('Ojol', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: ungu)),
              const SizedBox(width: 8),
              const Padding(padding: EdgeInsets.only(bottom: 4),
                  child: Text('Rekap Orderan', style: TextStyle(color: Colors.black45, fontSize: 13))),
            ]),
            const SizedBox(height: 8),
            // ringkasan
            kartu(Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hari ini', style: TextStyle(color: Colors.black45, fontSize: 12)),
                Text(rp(duitHariIni), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
              ])),
              Column(children: [
                Text('${orderHariIni.length}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const Text('orderan', style: TextStyle(color: Colors.black45, fontSize: 11.5)),
              ]),
              const SizedBox(width: 18),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(rp(rpPerJam), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ungu)),
                const Text('per jam', style: TextStyle(color: Colors.black45, fontSize: 11.5)),
              ]),
            ])),
            const SizedBox(height: 8),
            // target
            GestureDetector(
              onTap: editTarget,
              child: kartu(Column(children: [
                Row(children: [
                  const Text('Target harian', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                  const SizedBox(width: 6),
                  Text(rp(target), style: const TextStyle(color: Colors.black45, fontSize: 12)),
                  const Spacer(),
                  Text(kurang > 0 ? 'Kurang ${rp(kurang)}' : 'Target tembus 🎉',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                          color: kurang > 0 ? Colors.deepOrange : Colors.green)),
                  const SizedBox(width: 6),
                  Text('${(persen * 100).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.w900, color: ungu)),
                ]),
                const SizedBox(height: 6),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: persen),
                  duration: const Duration(milliseconds: 450),
                  builder: (_, v, __) => ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(value: v, minHeight: 8,
                        backgroundColor: unguMuda, color: ungu),
                  ),
                ),
              ])),
            ),
            const SizedBox(height: 8),
            // standby
            kartu(Column(children: [
              Row(children: [
                AnimatedScale(
                  scale: (DateTime.now().second.isEven && kerja && !istirahat && trips.isEmpty) ? 1.25 : 1.0,
                  duration: const Duration(milliseconds: 450),
                  child: Container(width: 11, height: 11,
                      decoration: BoxDecoration(shape: BoxShape.circle,
                          color: !kerja ? Colors.grey : istirahat ? Colors.blueGrey
                              : trips.isNotEmpty ? Colors.green : Colors.orange)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    !kerja ? 'Belum mulai kerja'
                        : istirahat ? 'Lagi istirahat'
                        : trips.isNotEmpty ? 'Lagi jalan orderan'
                        : 'Standby: $standbyNama',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    overflow: TextOverflow.ellipsis),
                  Text(
                    kerja && !istirahat && trips.isEmpty
                        ? 'Di titik ini ${dur(detikSegmen)} · total nunggu ${dur(detikNunggu)}'
                        : 'Kerja ${dur(detikKerja)} hari ini',
                    style: const TextStyle(color: Colors.black45, fontSize: 11.5)),
                ])),
                Text(dur(detikNunggu),
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: OutlinedButton.icon(
                  onPressed: gpsSibuk ? null : catatStandby,
                  icon: gpsSibuk
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location, size: 16),
                  label: const Text('Standby di sini', style: TextStyle(fontSize: 12.5)),
                )),
                const SizedBox(width: 6),
                Expanded(child: OutlinedButton.icon(
                  onPressed: kerja ? toggleIstirahat : null,
                  icon: Icon(istirahat ? Icons.play_arrow : Icons.coffee, size: 16),
                  label: Text(istirahat ? 'Lanjut' : 'Istirahat', style: const TextStyle(fontSize: 12.5)),
                )),
                const SizedBox(width: 6),
                Expanded(child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: kerja ? const Color(0xFFFCE8E9) : ungu,
                      foregroundColor: kerja ? Colors.red : Colors.white),
                  onPressed: toggleKerja,
                  icon: Icon(kerja ? Icons.power_settings_new : Icons.play_arrow, size: 16),
                  label: Text(kerja ? 'Selesai' : 'Mulai kerja', style: const TextStyle(fontSize: 12.5)),
                )),
              ]),
            ])),
            const SizedBox(height: 8),
            // orderan / trip, gantian tempat
            Expanded(child: kartu(
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                child: trips.isEmpty
                    ? SingleChildScrollView(key: const ValueKey('form'), child: formOrderan(() {}))
                    : KeyedSubtree(key: const ValueKey('trip'), child: kartuTrip()),
              ),
            )),
            const SizedBox(height: 8),
            // kilometer
            GestureDetector(
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => HalamanKm(orders: orders))),
              child: Row(children: [
                Expanded(child: kartu(Row(children: [
                  const Icon(Icons.route, color: ungu, size: 20),
                  const SizedBox(width: 8),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kmHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km orderan hari ini', style: TextStyle(color: Colors.black45, fontSize: 11)),
                  ]),
                ]))),
                const SizedBox(width: 8),
                Expanded(child: kartu(Row(children: [
                  const Icon(Icons.add_road, color: Colors.deepOrange, size: 20),
                  const SizedBox(width: 8),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kosongHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km kosong', style: TextStyle(color: Colors.black45, fontSize: 11)),
                  ]),
                ]))),
              ]),
            ),
            const SizedBox(height: 8),
            // riwayat sebaris
            GestureDetector(
              onTap: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => HalamanRiwayat(orders: orders, onUbah: simpan))),
              child: kartu(Row(children: [
                const Icon(Icons.history, size: 19),
                const SizedBox(width: 8),
                const Text('Riwayat hari ini', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                const Spacer(),
                Text('${orders.where(hariIni).length} catatan',
                    style: const TextStyle(color: Colors.black45, fontSize: 12)),
                const Icon(Icons.chevron_right, color: Colors.black38),
              ]), pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 11)),
            ),
          ]),
        ),
      ),
    );
  }
}

class HalamanRiwayat extends StatefulWidget {
  final List<dynamic> orders;
  final VoidCallback onUbah;
  const HalamanRiwayat({super.key, required this.orders, required this.onUbah});
  @override
  State<HalamanRiwayat> createState() => _HalamanRiwayatState();
}
class _HalamanRiwayatState extends State<HalamanRiwayat> {
  @override
  Widget build(BuildContext context) {
    final hariIni = DateTime.now().toIso8601String().substring(0, 10);
    final daftar = widget.orders.where((o) => (o['tgl'] as String).startsWith(hariIni)).toList().reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Riwayat hari ini'), backgroundColor: latar),
      body: daftar.isEmpty
          ? const Center(child: Text('Belum ada orderan kecatat bro'))
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: daftar.length,
              itemBuilder: (_, i) {
                final o = daftar[i];
                final jam = (o['tgl'] as String).substring(11, 16);
                final batal = o['status'] == 'batal';
                return Dismissible(
                  key: ValueKey(o['tgl'] + i.toString()),
                  direction: DismissDirection.endToStart,
                  background: Container(
                      alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 18),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(16)),
                      child: const Icon(Icons.delete, color: Colors.white)),
                  onDismissed: (_) { setState(() => widget.orders.remove(o)); widget.onUbah(); },
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${o['service']}${(o['nama'] as String).isEmpty ? '' : ' · ${o['nama']}'}',
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text('$jam · ${kmFmt((o['km'] as num).toDouble())} · nunggu resto ${dur(o['nungguResto'] ?? 0)}'
                            '${o['standbyNama'] != null ? ' · dari ${o['standbyNama']}' : ''}',
                            style: const TextStyle(color: Colors.black45, fontSize: 12)),
                      ])),
                      Text(batal ? 'BATAL' : rp(o['argo'] as int),
                          style: TextStyle(fontWeight: FontWeight.w900,
                              color: batal ? Colors.red : Colors.black)),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}

class HalamanKm extends StatelessWidget {
  final List<dynamic> orders;
  const HalamanKm({super.key, required this.orders});
  @override
  Widget build(BuildContext context) {
    final skrg = DateTime.now();
    Map<String, num> hitung(DateTime dari) {
      var duit = 0, jumlah = 0;
      var km = 0.0, kosong = 0.0;
      for (final o in orders) {
        if (o['status'] != 'selesai') continue;
        if (DateTime.parse(o['tgl']).isBefore(dari)) continue;
        duit += o['argo'] as int; jumlah++;
        km += (o['km'] as num).toDouble();
        kosong += (o['kosong'] as num).toDouble();
      }
      return {'duit': duit, 'jumlah': jumlah, 'km': km, 'kosong': kosong};
    }
    final baris = [
      ('Hari ini', hitung(DateTime(skrg.year, skrg.month, skrg.day))),
      ('Minggu ini', hitung(DateTime(skrg.year, skrg.month, skrg.day).subtract(Duration(days: skrg.weekday - 1)))),
      ('Bulan ini', hitung(DateTime(skrg.year, skrg.month, 1))),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Rekap kilometer'), backgroundColor: latar),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        for (final (judul, h) in baris)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(judul, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
              const SizedBox(height: 6),
              Text('${rp(h['duit']!.toInt())} · ${h['jumlah']} orderan',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('Km orderan ${kmFmt(h['km']!.toDouble())} · km kosong ${kmFmt(h['kosong']!.toDouble())}',
                  style: const TextStyle(color: Colors.black54)),
            ]),
          ),
      ]),
    );
  }
}
