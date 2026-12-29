import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const RadarApp());

const ungu = Color(0xFF6C2BD9);
const unguTua = Color(0xFF4C1D95);
const unguMuda = Color(0xFFEDE7FB);
const latar = Color(0xFFF4F4F7);
const hijau = Color(0xFF00AA13);

const grupLayanan = {
  'Bike': [('Hemat', 'GrabBike Hemat'), ('Standar', 'GrabBike Standar')],
  'Paket': [('Food', 'GrabFood'), ('Mart', 'GrabMart'), ('Express', 'GrabExpress')],
};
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
        ),
        // responsif: ukuran tulisan ngikutin lebar layar, ada batasnya
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final skalaLayar = (mq.size.width / 390).clamp(0.86, 1.08);
          final skalaFontUser = mq.textScaler.scale(1).clamp(0.9, 1.1);
          return MediaQuery(
            data: mq.copyWith(
                textScaler: TextScaler.linear(skalaLayar * skalaFontUser)),
            child: child!,
          );
        },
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
  String namaDriver = '';
  final namaC = TextEditingController();
  final argoC = TextEditingController();

  List<dynamic> orders = [];
  List<dynamic> trips = [];
  List<dynamic> titik = [];

  int target = 200000;
  bool kerja = false;
  bool istirahat = false;
  int? mulaiKerja;
  int istirahatTotal = 0;
  int? istirahatMulai;
  int? nungguMulai;
  int? segmenMulai;
  String standbyNama = 'Belum catat titik';
  double? standbyLat, standbyLng;
  bool gpsSibuk = false;

  Timer? timer;
  int get nowMs => DateTime.now().millisecondsSinceEpoch;
  String get grup => isBike(service) ? 'Bike' : 'Paket';
  String get inisial {
    final n = namaDriver.trim();
    if (n.isEmpty) return '?';
    final kata = n.split(RegExp(r'\s+'));
    return (kata.first[0] + (kata.length > 1 ? kata[1][0] : '')).toUpperCase();
  }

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
      namaDriver = d['namaDriver'] ?? '';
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
      'namaDriver': namaDriver,
      'kerja': kerja, 'istirahat': istirahat, 'mulaiKerja': mulaiKerja,
      'istirahatTotal': istirahatTotal, 'istirahatMulai': istirahatMulai,
      'nungguMulai': nungguMulai, 'segmenMulai': segmenMulai,
      'standbyNama': standbyNama, 'standbyLat': standbyLat, 'standbyLng': standbyLng,
    }));
  }

  bool hariIni(dynamic o) =>
      (o['tgl'] as String).startsWith(DateTime.now().toIso8601String().substring(0, 10));
  List<dynamic> get orderHariIni =>
      orders.where((o) => hariIni(o) && o['status'] == 'selesai').toList();
  int get duitHariIni => orderHariIni.fold(0, (a, o) => a + (o['argo'] as int));
  double get kmHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['km'] as num?)?.toDouble() ?? 0));
  double get kosongHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['kosong'] as num?)?.toDouble() ?? 0));
  int get argoTripJalan => trips.fold(0, (a, t) => a + (t['argo'] as int));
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
      req.headers.set('User-Agent', 'RadarOjol/3.2');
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
      segmenMulai = nowMs;
      nungguMulai ??= nowMs;
      titik.removeWhere((t) => Geolocator.distanceBetween(pos.latitude, pos.longitude,
              (t['lat'] as num).toDouble(), (t['lng'] as num).toDouble()) <= 150);
      titik.add({'nama': nama, 'lat': pos.latitude, 'lng': pos.longitude});
    });
    simpan();
  }

  void pesan(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> editNama() async {
    final c = TextEditingController(text: namaDriver);
    final v = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Profil driver'),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
                labelText: 'Nama driver', hintText: 'Nama yang dipakai di aplikasi driver',
                border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (v != null) { setState(() => namaDriver = v); simpan(); }
  }

  void mulaiKerjaOtomatis() {
    if (kerja) return;
    kerja = true; istirahat = false;
    mulaiKerja = nowMs; istirahatTotal = 0; istirahatMulai = null;
    nungguMulai = nowMs; segmenMulai = nowMs;
  }
  void toggleKerja() {
    setState(() {
      if (!kerja) {
        mulaiKerjaOtomatis();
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

  void masukTrip() {
    final argo = int.tryParse(argoC.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (argo <= 0) { pesan('Argo diisi dulu bro'); return; }
    setState(() {
      mulaiKerjaOtomatis(); // perbaikan 6: kerja nyala sendiri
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
    if (t['status'] == 0) return 'Sampai jemput';
    if (t['status'] == 1) return isBike(t['service']) ? 'Naik, antar' : 'Dapat, antar';
    return 'Selesai antar';
  }
  String labelStatus(dynamic t) =>
      ['Menuju jemput', isBike(t['service']) ? 'Nunggu penumpang' : 'Nunggu di resto', 'Antar'][t['status'] as int];

  Widget kartu(Widget child, {EdgeInsets? pad}) => Container(
        width: double.infinity,
        padding: pad ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
              blurRadius: 14, offset: const Offset(0, 4))],
        ),
        child: child,
      );

  Widget ikonKotak(IconData ikon, Color warna, Color latarIkon) => Container(
        width: 34, height: 34,
        decoration: BoxDecoration(color: latarIkon, borderRadius: BorderRadius.circular(11)),
        child: Icon(ikon, color: warna, size: 19),
      );

  Widget tombolGrup(String nama, IconData ikon, VoidCallback refresh) {
    final aktif = grup == nama;
    return Expanded(child: GestureDetector(
      onTap: () {
        setState(() {
          if (nama == 'Bike' && !isBike(service)) service = 'GrabBike Hemat';
          if (nama == 'Paket' && isBike(service)) service = 'GrabFood';
        });
        refresh();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        height: 44,
        decoration: BoxDecoration(
          gradient: aktif ? const LinearGradient(colors: [ungu, unguTua]) : null,
          color: aktif ? null : const Color(0xFFF0F0F4),
          borderRadius: BorderRadius.circular(14),
          boxShadow: aktif
              ? [BoxShadow(color: ungu.withOpacity(0.35), blurRadius: 10, offset: const Offset(0, 4))]
              : [],
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(ikon, size: 19, color: aktif ? Colors.white : Colors.black54),
          const SizedBox(width: 7),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown,
              child: Text(nama, maxLines: 1,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                      color: aktif ? Colors.white : Colors.black54)))),
        ]),
      ),
    ));
  }

  Widget pilihanLayanan(VoidCallback refresh) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(anim),
          child: child),
      ),
      child: Row(
        key: ValueKey(grup),
        children: [
          for (final (label, penuh) in grupLayanan[grup]!) ...[
            Expanded(child: GestureDetector(
              onTap: () { setState(() => service = penuh); refresh(); },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 40,
                decoration: BoxDecoration(
                  color: service == penuh ? unguMuda : Colors.white,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                      color: service == penuh ? ungu : const Color(0xFFE2E2EA),
                      width: service == penuh ? 1.6 : 1),
                ),
                child: FittedBox(fit: BoxFit.scaleDown,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Container(width: 19, height: 19,
                        decoration: const BoxDecoration(color: hijau, shape: BoxShape.circle),
                        child: const Center(child: Text('G',
                            style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900)))),
                    const SizedBox(width: 5),
                    Text(label, maxLines: 1, softWrap: false,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700,
                            color: service == penuh ? unguTua : Colors.black87)),
                    if (service == penuh) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.check_circle, size: 15, color: ungu),
                    ],
                  ]),
                ),
              ),
            )),
            if (label != grupLayanan[grup]!.last.$1) const SizedBox(width: 7),
          ],
        ],
      ),
    );
  }

  InputDecoration dekorInput(String label, {IconData? ikon, String? awalan}) => InputDecoration(
        labelText: label, prefixText: awalan, isDense: true,
        prefixIcon: ikon == null ? null : Icon(ikon, size: 19),
        filled: true, fillColor: const Color(0xFFF7F7FA),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: Color(0xFFE2E2EA))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: Color(0xFFE2E2EA))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: ungu, width: 1.6)),
      );

  Widget formOrderan(VoidCallback refresh) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        ikonKotak(Icons.bolt, ungu, unguMuda),
        const SizedBox(width: 8),
        const Flexible(child: Text('Orderan baru', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        const Spacer(),
        Flexible(child: Text(service, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black45, fontSize: 12))),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        tombolGrup('Bike', Icons.two_wheeler, refresh),
        const SizedBox(width: 8),
        tombolGrup('Paket', Icons.inventory_2_outlined, refresh),
      ]),
      const SizedBox(height: 8),
      pilihanLayanan(refresh),
      const SizedBox(height: 10),
      Row(children: [
        if (!isBike(service)) ...[
          Expanded(flex: 3, child: TextField(
            controller: namaC,
            decoration: dekorInput('Nama toko/resto', ikon: Icons.storefront_outlined),
          )),
          const SizedBox(width: 8),
        ],
        Expanded(flex: 2, child: TextField(
          controller: argoC, keyboardType: TextInputType.number,
          decoration: dekorInput('Argo', awalan: 'Rp '),
        )),
      ]),
      const SizedBox(height: 10),
      SizedBox(width: double.infinity, height: 48, child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [ungu, unguTua]),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [BoxShadow(color: ungu.withOpacity(0.35), blurRadius: 12, offset: const Offset(0, 5))],
        ),
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
          onPressed: () { masukTrip(); refresh(); },
          child: const FittedBox(fit: BoxFit.scaleDown,
              child: Text('+ MASUKKAN KE TRIP', maxLines: 1,
                  style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5, fontSize: 14))),
        ),
      )),
    ]);
  }

  Widget kartuTrip() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        ikonKotak(Icons.alt_route, ungu, unguMuda),
        const SizedBox(width: 8),
        const Flexible(child: Text('Trip aktif', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        const Spacer(),
        TextButton.icon(
          onPressed: () => showDialog(
            context: context,
            builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
              title: const Text('Order gabungan'),
              content: SingleChildScrollView(child: formOrderan(() {
                setD(() {});
                if (argoC.text.isEmpty) Navigator.pop(ctx);
              })),
            )),
          ),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Gabungan'),
        ),
      ]),
      const SizedBox(height: 6),
      Expanded(child: ListView.separated(
        itemCount: trips.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final t = trips[i];
          final sejak = (nowMs - (t['sejak'] as int)) ~/ 1000;
          return Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: const Color(0xFFF7F7FA),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFECECF2))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 22, height: 22,
                    decoration: const BoxDecoration(color: hijau, shape: BoxShape.circle),
                    child: const Center(child: Text('G',
                        style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)))),
                const SizedBox(width: 7),
                Expanded(child: Text(
                  '${t['service']}${(t['nama'] as String).isEmpty ? '' : ' · ${t['nama']}'}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  overflow: TextOverflow.ellipsis)),
                Text(rp(t['argo'] as int), style: const TextStyle(fontWeight: FontWeight.w900)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18, color: Colors.red),
                  tooltip: 'Batal',
                  onPressed: () => batalTrip(i),
                ),
              ]),
              Row(children: [
                for (int s = 0; s < 3; s++) ...[
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: 30, height: 30,
                    decoration: BoxDecoration(shape: BoxShape.circle,
                        color: s <= (t['status'] as int) ? ungu : Colors.white,
                        border: Border.all(color: s <= (t['status'] as int) ? ungu : const Color(0xFFD8D8E2))),
                    child: Icon(
                        s == 0 ? Icons.two_wheeler : s == 1 ? Icons.schedule : Icons.inventory_2_outlined,
                        size: 16, color: s <= (t['status'] as int) ? Colors.white : Colors.grey),
                  ),
                  const SizedBox(width: 4),
                  Flexible(child: Text(['Jemput', 'Nunggu', 'Antar'][s],
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5,
                          fontWeight: s == t['status'] ? FontWeight.w800 : FontWeight.normal,
                          color: s <= (t['status'] as int) ? ungu : Colors.grey))),
                  if (s < 2) const Expanded(child: Divider(indent: 6, endIndent: 6, thickness: 1.4)),
                ],
              ]),
              const SizedBox(height: 8),
              Row(children: [
                const Icon(Icons.timer_outlined, size: 15, color: Colors.black45),
                const SizedBox(width: 4),
                Expanded(child: Text('${labelStatus(t)} · ${dur(sejak)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Colors.black54))),
              ]),
              const SizedBox(height: 7),
              SizedBox(width: double.infinity, height: 42, child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [ungu, unguTua]),
                  borderRadius: BorderRadius.circular(21),
                  boxShadow: [BoxShadow(color: ungu.withOpacity(0.3),
                      blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(21))),
                  onPressed: () => majuTrip(i),
                  child: FittedBox(fit: BoxFit.scaleDown,
                      child: Text(labelTombol(t), maxLines: 1,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                ),
              )),
            ]),
          );
        },
      )),
      const SizedBox(height: 8),
      // perbaikan 5: ruang bawah diisi info, nggak kopong
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: unguMuda, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.account_balance_wallet_outlined, size: 17, color: ungu),
          const SizedBox(width: 7),
          Expanded(child: Text(
            '${trips.length} orderan jalan · total ${rp(argoTripJalan)}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: unguTua))),
        ]),
      ),
      const SizedBox(height: 6),
      const Text('Dapat orderan kedua? Tap + Gabungan di kanan atas.',
          style: TextStyle(color: Colors.black45, fontSize: 11.5)),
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

  Widget tombolKecil({
    required VoidCallback? onTap, required IconData ikon, required String label,
    Color? latarBtn, Color? warnaTeks, bool gradasi = false,
  }) {
    return Expanded(child: GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            gradient: gradasi ? const LinearGradient(colors: [ungu, unguTua]) : null,
            color: gradasi ? null : (latarBtn ?? const Color(0xFFF0F0F4)),
            borderRadius: BorderRadius.circular(20),
            boxShadow: gradasi
                ? [BoxShadow(color: ungu.withOpacity(0.35), blurRadius: 10, offset: const Offset(0, 4))]
                : [],
          ),
          child: FittedBox(fit: BoxFit.scaleDown,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(ikon, size: 16, color: warnaTeks ?? unguTua),
              const SizedBox(width: 5),
              Text(label, maxLines: 1, softWrap: false,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
                      color: warnaTeks ?? unguTua)),
            ]),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final persen = target == 0 ? 0.0 : (duitHariIni / target).clamp(0.0, 1.0);
    final kurang = target - duitHariIni;
    return Scaffold(
      resizeToAvoidBottomInset: false, // perbaikan 4: keyboard nimpa, layar nggak menyusut
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(children: [
            Row(children: [
              Container(
                width: 42, height: 42,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [ungu, unguTua],
                      begin: Alignment.topLeft, end: Alignment.bottomRight),
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: ungu.withOpacity(0.4), blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: const Icon(Icons.radar, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                  child: Row(children: [
                    Text('Radar', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, height: 1)),
                    Text('Ojol', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: ungu, height: 1)),
                  ]),
                ),
                Text(namaDriver.trim().isEmpty ? 'Rekap Orderan' : 'Halo, $namaDriver',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.black45, fontSize: 12)),
              ])),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: editNama,
                child: Container(
                  width: 42, height: 42,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF8B5CF6), unguTua],
                        begin: Alignment.topLeft, end: Alignment.bottomRight),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12),
                        blurRadius: 8, offset: const Offset(0, 3))],
                  ),
                  child: Center(child: Text(inisial,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15))),
                ),
              ),
            ]),
            const SizedBox(height: 9),
            kartu(Row(children: [
              ikonKotak(Icons.account_balance_wallet_outlined, ungu, unguMuda),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hari ini', style: TextStyle(color: Colors.black45, fontSize: 12)),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                    child: Text(rp(duitHariIni), maxLines: 1,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
              ])),
              Column(children: [
                Row(children: [
                  const Icon(Icons.receipt_long_outlined, size: 15, color: Colors.black45),
                  const SizedBox(width: 3),
                  Text('${orderHariIni.length}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ]),
                const Text('orderan', style: TextStyle(color: Colors.black45, fontSize: 11)),
              ]),
              const SizedBox(width: 14),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Row(children: [
                  const Icon(Icons.schedule, size: 15, color: ungu),
                  const SizedBox(width: 3),
                  Text(rp(rpPerJam), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ungu)),
                ]),
                const Text('per jam', style: TextStyle(color: Colors.black45, fontSize: 11)),
              ]),
            ])),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: editTarget,
              child: kartu(Row(children: [
                ikonKotak(Icons.gps_fixed, ungu, unguMuda),
                const SizedBox(width: 9),
                Expanded(child: Column(children: [
                  Row(children: [
                    const Flexible(child: Text('Target harian', maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
                    const SizedBox(width: 8),
                    Flexible(child: Text(kurang > 0 ? 'Kurang ${rp(kurang)}' : 'Target tembus 🎉',
                        maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                            color: kurang > 0 ? Colors.deepOrange : Colors.green))),
                  ]),
                  const SizedBox(height: 2),
                  Align(alignment: Alignment.centerLeft,
                    child: Text('${rp(duitHariIni)} dari ${rp(target)}',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.black45, fontSize: 11.5))),
                  const SizedBox(height: 6),
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: persen),
                    duration: const Duration(milliseconds: 500),
                    builder: (_, v, __) => ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(value: v, minHeight: 8,
                          backgroundColor: unguMuda, color: ungu),
                    ),
                  ),
                ])),
                const SizedBox(width: 9),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: unguMuda, borderRadius: BorderRadius.circular(10)),
                  child: Text('${(persen * 100).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.w900, color: ungu, fontSize: 13)),
                ),
              ])),
            ),
            const SizedBox(height: 8),
            kartu(Column(children: [
              Row(children: [
                AnimatedScale(
                  scale: (DateTime.now().second.isEven && kerja && !istirahat && trips.isEmpty) ? 1.3 : 1.0,
                  duration: const Duration(milliseconds: 450),
                  child: Container(width: 12, height: 12,
                      decoration: BoxDecoration(shape: BoxShape.circle,
                          color: !kerja ? Colors.grey : istirahat ? Colors.blueGrey
                              : trips.isNotEmpty ? Colors.green : Colors.orange,
                          boxShadow: [BoxShadow(
                              color: (trips.isNotEmpty ? Colors.green : Colors.orange).withOpacity(0.5),
                              blurRadius: 8, spreadRadius: 2)])),
                ),
                const SizedBox(width: 9),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    !kerja ? 'Belum mulai kerja'
                        : istirahat ? 'Lagi istirahat'
                        : trips.isNotEmpty ? 'Lagi jalan orderan'
                        : 'Standby: $standbyNama',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    kerja && !istirahat && trips.isEmpty
                        ? 'Di titik ini ${dur(detikSegmen)} · total nunggu ${dur(detikNunggu)}'
                        : 'Kerja ${dur(detikKerja)} hari ini',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.black45, fontSize: 11.5)),
                ])),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(dur(detikNunggu),
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, height: 1)),
                  const Text('nunggu orderan', style: TextStyle(color: Colors.black45, fontSize: 10.5)),
                ]),
              ]),
              const SizedBox(height: 9),
              Row(children: [
                tombolKecil(
                  onTap: gpsSibuk ? null : catatStandby,
                  ikon: Icons.my_location, label: gpsSibuk ? 'GPS...' : 'Standby'),
                const SizedBox(width: 7),
                tombolKecil(
                  onTap: kerja ? toggleIstirahat : null,
                  ikon: istirahat ? Icons.play_arrow : Icons.coffee_outlined,
                  label: istirahat ? 'Lanjut' : 'Istirahat'),
                const SizedBox(width: 7),
                tombolKecil(
                  onTap: toggleKerja,
                  ikon: kerja ? Icons.power_settings_new : Icons.play_arrow,
                  label: kerja ? 'Selesai' : 'Mulai',
                  gradasi: !kerja,
                  latarBtn: const Color(0xFFFCE8E9),
                  warnaTeks: kerja ? Colors.red : Colors.white),
              ]),
            ])),
            const SizedBox(height: 8),
            Expanded(child: kartu(
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
                child: trips.isEmpty
                    ? SingleChildScrollView(key: const ValueKey('form'), child: formOrderan(() {}))
                    : KeyedSubtree(key: const ValueKey('trip'), child: kartuTrip()),
              ),
            )),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => HalamanKm(orders: orders))),
              child: Row(children: [
                Expanded(child: kartu(Row(children: [
                  ikonKotak(Icons.alt_route, ungu, unguMuda),
                  const SizedBox(width: 8),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kmHariIni), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km orderan hari ini', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.black45, fontSize: 11)),
                  ])),
                ]))),
                const SizedBox(width: 8),
                Expanded(child: kartu(Row(children: [
                  ikonKotak(Icons.timeline, Colors.deepOrange, const Color(0xFFFFEDE3)),
                  const SizedBox(width: 8),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kosongHariIni), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km kosong', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.black45, fontSize: 11)),
                  ])),
                ]))),
              ]),
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => HalamanRiwayat(orders: orders, onUbah: simpan))),
              child: kartu(Row(children: [
                ikonKotak(Icons.history, unguTua, unguMuda),
                const SizedBox(width: 9),
                const Expanded(child: Text('Riwayat hari ini', maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
                Text('${orders.where(hariIni).length} catatan',
                    style: const TextStyle(color: Colors.black45, fontSize: 12)),
                const Icon(Icons.chevron_right, color: Colors.black38),
              ]), pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 9)),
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
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                            blurRadius: 10, offset: const Offset(0, 3))]),
                    child: Row(children: [
                      Container(width: 34, height: 34,
                          decoration: BoxDecoration(color: hijau, borderRadius: BorderRadius.circular(10)),
                          child: const Center(child: Text('G',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)))),
                      const SizedBox(width: 10),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${o['service']}${(o['nama'] as String).isEmpty ? '' : ' · ${o['nama']}'}',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text('$jam · ${kmFmt((o['km'] as num).toDouble())} · nunggu resto ${dur(o['nungguResto'] ?? 0)}'
                            '${o['standbyNama'] != null ? ' · dari ${o['standbyNama']}' : ''}',
                            maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.black45, fontSize: 12)),
                      ])),
                      const SizedBox(width: 8),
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
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
                    blurRadius: 14, offset: const Offset(0, 4))]),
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
