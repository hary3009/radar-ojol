import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const RadarOjolApp());

class RadarOjolApp extends StatelessWidget {
  const RadarOjolApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'RadarOjol',
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF2F2F7),
        colorSchemeSeed: const Color(0xFF7C3AED),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final layananList = ['GrabBike Hemat','GrabBike Standar','GrabFood','GrabMart','GrabExpress'];
  String layanan = 'GrabFood';
  final argoCtrl = TextEditingController();
  final tempatCtrl = TextEditingController();

  List<Map<String, dynamic>> history = [];
  List<Map<String, dynamic>> trip = [];
  List<String> places = [];

  DateTime waitingSince = DateTime.now();
  DateTime? tripStart;
  double? lastLat, lastLng;
  double? pointLat, pointLng;
  double pendingKm = 0;
  double tripEmptyKm = 0;
  bool busy = false;
  Timer? timer;

  bool get isBike => layanan.startsWith('GrabBike');
  bool get lagiJalan => trip.isNotEmpty;

  @override
  void initState() {
    super.initState();
    loadData();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> loadData() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      history = (jsonDecode(p.getString('history') ?? '[]') as List)
          .map((e) => Map<String, dynamic>.from(e)).toList();
      places = (jsonDecode(p.getString('places') ?? '[]') as List)
          .map((e) => e.toString()).toList();
      final w = p.getString('waitingSince');
      if (w != null) waitingSince = DateTime.parse(w);
      lastLat = p.getDouble('lastLat');
      lastLng = p.getDouble('lastLng');
    });
  }

  Future<void> saveData() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('history', jsonEncode(history));
    await p.setString('places', jsonEncode(places));
    await p.setString('waitingSince', waitingSince.toIso8601String());
    if (lastLat != null) await p.setDouble('lastLat', lastLat!);
    if (lastLng != null) await p.setDouble('lastLng', lastLng!);
  }

  Future<Position?> ambilGps() async {
    try {
      var izin = await Geolocator.checkPermission();
      if (izin == LocationPermission.denied) {
        izin = await Geolocator.requestPermission();
      }
      if (izin == LocationPermission.denied ||
          izin == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 10)));
    } catch (_) {
      return null;
    }
  }

  String rupiah(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
      b.write(s[i]);
    }
    return 'Rp$b';
  }

  String kmText(double km) => '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
  String jamText(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

  String durasi(DateTime dari) {
    final d = DateTime.now().difference(dari);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool hariIni(DateTime t) {
    final n = DateTime.now();
    return t.year == n.year && t.month == n.month && t.day == n.day;
  }

  List<Map<String, dynamic>> get historyHariIni => history
      .where((o) => hariIni(DateTime.parse(o['jam'])))
      .toList();

  int get totalHariIni =>
      historyHariIni.fold(0, (a, o) => a + (o['argo'] as int));

  void pesan(String t) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(t)));

  void tambahKeTrip() {
    final argo = int.tryParse(argoCtrl.text.replaceAll('.', '')) ?? 0;
    if (argo <= 0) { pesan('Isi argonya dulu bro'); return; }
    if (trip.length >= 3) { pesan('Maksimal 3 orderan gabungan bro'); return; }
    final nama = isBike ? '' : tempatCtrl.text.trim();
    setState(() {
      if (trip.isEmpty) {
        tripStart = DateTime.now();
        pendingKm = 0;
        tripEmptyKm = 0;
        pointLat = null; pointLng = null;
      }
      trip.add({
        'layanan': layanan,
        'argo': argo,
        'tempat': nama,
        'pickup': null,
      });
      if (nama.isNotEmpty && !places.contains(nama)) places.insert(0, nama);
      argoCtrl.clear();
      tempatCtrl.clear();
    });
    saveData();
  }

  void catatTitik(Position? pos) {
    if (pos == null) return;
    if (pointLat != null) {
      pendingKm += Geolocator.distanceBetween(
              pointLat!, pointLng!, pos.latitude, pos.longitude) / 1000;
    }
    pointLat = pos.latitude;
    pointLng = pos.longitude;
  }

  Future<void> tapPickup(int i) async {
    setState(() => busy = true);
    final pos = await ambilGps();
    setState(() {
      busy = false;
      final pertama = trip.every((o) => o['pickup'] == null);
      if (pertama && pos != null && lastLat != null) {
        tripEmptyKm = Geolocator.distanceBetween(
                lastLat!, lastLng!, pos.latitude, pos.longitude) / 1000;
      }
      catatTitik(pos);
      trip[i]['pickup'] = DateTime.now().toIso8601String();
    });
    if (pos == null) pesan('GPS nggak kebaca bro, jamnya tetap kecatat');
  }

  Future<void> tapSelesai(int i) async {
    setState(() => busy = true);
    final pos = await ambilGps();
    setState(() {
      busy = false;
      catatTitik(pos);
      final o = trip[i];
      history.insert(0, {
        'layanan': o['layanan'],
        'argo': o['argo'],
        'tempat': o['tempat'],
        'jam': DateTime.now().toIso8601String(),
        'km': pendingKm,
        'kmKosong': tripEmptyKm,
      });
      pendingKm = 0;
      tripEmptyKm = 0;
      trip.removeAt(i);
      if (trip.isEmpty) {
        waitingSince = DateTime.now();
        tripStart = null;
        pointLat = null; pointLng = null;
        if (pos != null) { lastLat = pos.latitude; lastLng = pos.longitude; }
      }
    });
    saveData();
    pesan('Orderan kesimpan bro');
  }

  Map<String, num> rekap(int hari) {
    final batas = DateTime.now().subtract(Duration(days: hari));
    final data = history.where((o) =>
        DateTime.parse(o['jam']).isAfter(batas)).toList();
    return {
      'total': data.fold(0, (a, o) => a + (o['argo'] as int)),
      'order': data.length,
      'km': data.fold(0.0, (a, o) => a + (o['km'] as num).toDouble()),
      'kosong': data.fold(0.0, (a, o) => a + (o['kmKosong'] as num).toDouble()),
    };
  }

  Widget kartu({required Widget child}) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(20)),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final menitNunggu = DateTime.now().difference(waitingSince).inMinutes;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const Text('RadarOjol',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            const Text('Rekap Orderan',
                style: TextStyle(color: Colors.grey, fontSize: 15)),
            const SizedBox(height: 14),
            kartu(child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Hari ini', style: TextStyle(color: Colors.grey)),
                  Text(rupiah(totalHariIni),
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                ]),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${historyHariIni.length} orderan',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                    historyHariIni.isEmpty
                        ? '-'
                        : 'rata-rata ${rupiah(totalHariIni ~/ historyHariIni.length)}/order',
                    style: const TextStyle(color: Colors.grey, fontSize: 12)),
                ]),
              ],
            )),
            const SizedBox(height: 10),
            kartu(child: Row(children: [
              Container(width: 12, height: 12,
                  decoration: BoxDecoration(
                      color: lagiJalan ? Colors.green : Colors.orange,
                      shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(child: Text(
                lagiJalan
                    ? 'Lagi jalan · ${trip.length} orderan'
                    : 'Nunggu orderan',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
              Text(durasi(lagiJalan ? (tripStart ?? waitingSince) : waitingSince),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            ])),
            if (!lagiJalan && menitNunggu >= 14) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: const Color(0xFFFFF3CD),
                    borderRadius: BorderRadius.circular(14)),
                child: Text('Udah $menitNunggu menit bro, pertimbangin geser titik'),
              ),
            ],
            const SizedBox(height: 16),
            const Text('Orderan baru',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8,
              children: layananList.map((l) => ChoiceChip(
                label: Text(l),
                selected: l == layanan,
                onSelected: (_) => setState(() => layanan = l),
              )).toList()),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              child: isBike
                  ? const SizedBox(height: 12)
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: tempatCtrl,
                            decoration: InputDecoration(
                              labelText: 'Nama toko / nama resto',
                              hintText: 'Contoh: Geprek Madura deket danau',
                              filled: true, fillColor: Colors.white,
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide.none),
                            ),
                          ),
                          if (places.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(spacing: 6, runSpacing: 6,
                              children: places.take(6).map((p) => ActionChip(
                                label: Text(p, style: const TextStyle(fontSize: 12)),
                                onPressed: () =>
                                    setState(() => tempatCtrl.text = p),
                              )).toList()),
                          ],
                        ],
                      ),
                    ),
            ),
            TextField(
              controller: argoCtrl,
              keyboardType: TextInputType.number,
              onChanged: (v) {
                final angka = v.replaceAll('.', '');
                if (angka.isEmpty) return;
                final f = rupiah(int.parse(angka)).substring(2);
                argoCtrl.value = TextEditingValue(
                    text: f,
                    selection: TextSelection.collapsed(offset: f.length));
              },
              decoration: InputDecoration(
                labelText: 'Argo diterima',
                hintText: 'Contoh: 10.200',
                filled: true, fillColor: Colors.white,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: tambahKeTrip,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF7C3AED),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999)),
              ),
              child: Text(
                trip.isEmpty ? '+ MASUKKAN KE TRIP' : '+ TAMBAH ORDERAN GABUNGAN',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (trip.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text('Trip ini',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...trip.asMap().entries.map((e) {
                final i = e.key;
                final o = e.value;
                final sudahPickup = o['pickup'] != null;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: kartu(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(o['layanan'],
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          Text(rupiah(o['argo']),
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      if ((o['tempat'] as String).isNotEmpty)
                        Text(o['tempat'],
                            style: const TextStyle(color: Colors.grey)),
                      if (sudahPickup)
                        Text('Pickup ${jamText(DateTime.parse(o['pickup']))} ✓',
                            style: const TextStyle(color: Colors.green)),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: busy
                              ? null
                              : () => sudahPickup ? tapSelesai(i) : tapPickup(i),
                          style: FilledButton.styleFrom(
                            backgroundColor: sudahPickup
                                ? const Color(0xFFDC2626)
                                : const Color(0xFF16A34A),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999)),
                          ),
                          child: Text(busy ? '...' : (sudahPickup ? 'SELESAI' : 'PICKUP'),
                              style: const TextStyle(
                                  fontSize: 17, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  )),
                );
              }),
            ],
            const SizedBox(height: 18),
            const Text('Rekap kilometer',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            kartu(child: Column(children: [
              for (final r in [
                ('Hari ini', rekap(1)),
                ('Minggu ini', rekap(7)),
                ('Bulan ini', rekap(30)),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(r.$1, style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('${rupiah(r.$2['total']!.toInt())} · ${kmText(r.$2['km']!.toDouble())} · kosong ${kmText(r.$2['kosong']!.toDouble())}',
                          style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
            ])),
            const SizedBox(height: 18),
            const Text('Riwayat hari ini',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (historyHariIni.isEmpty)
              const Text('Belum ada orderan kecatat bro',
                  style: TextStyle(color: Colors.grey)),
            ...historyHariIni.map((o) {
              final jam = DateTime.parse(o['jam']);
              final km = (o['km'] as num).toDouble();
              return Dismissible(
                key: ValueKey(o['jam']),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 16),
                  decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(18)),
                  child: const Icon(Icons.delete, color: Colors.white),
                ),
                onDismissed: (_) {
                  setState(() => history.remove(o));
                  saveData();
                },
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: kartu(child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(o['layanan'],
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                          '${jamText(jam)}${(o['tempat'] as String).isEmpty ? '' : ' · ${o['tempat']}'} · ${kmText(km)}${km > 0 ? ' · ${rupiah((o['argo'] / km).round())}/km' : ''}',
                          style: const TextStyle(color: Colors.grey, fontSize: 12)),
                      ]),
                      Text(rupiah(o['argo']),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  )),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
