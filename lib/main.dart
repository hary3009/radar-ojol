import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'catat_capture.dart';

void main() => runApp(const RadarApp());

// Tema abu lembut biru. Ganti tema cukup ubah warna di sini.
const ungu = Color(0xFF4DA3FF); // aksen utama
const unguTua = Color(0xFF2F7FD6);
const unguMuda = Color(0xFF223140); // latar ikon
const latar = Color(0xFF161A1F);
const warnaKartu = Color(0xFF20262E);
const hijau = Color(0xFF00AA13);

const grupLayanan = {
  'Bike': [('Hemat', 'GrabBike Hemat'), ('Standar', 'GrabBike Standar')],
  'Paket': [('Food', 'GrabFood'), ('Mart', 'GrabMart'), ('Express', 'GrabExpress')],
};
bool isBike(String s) => s.startsWith('GrabBike');
IconData ikonLayanan(String s) {
  if (s.contains('Food')) return Icons.restaurant;
  if (s.contains('Mart')) return Icons.shopping_basket;
  if (s.contains('Express')) return Icons.inventory_2;
  return Icons.two_wheeler;
}
Color warnaLayanan(String s) {
  if (s.contains('Food')) return Colors.deepOrange;
  if (s.contains('Mart')) return Colors.teal;
  if (s.contains('Express')) return Colors.indigo;
  return hijau;
}
String labelBayar(dynamic v) {
  // Normalisasi dulu: "non tunai" / "non-tunai" jadi "nontunai",
  // biar nggak kecap Tunai cuma gara-gara ada spasi.
  final s = (v ?? '').toString().toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
  if (s.isEmpty) return '';
  if (s.contains('nontunai') || s.contains('qris') || s.contains('qr') ||
      s.contains('ovo') || s.contains('grabpay')) return 'Nontunai';
  if (s.contains('tunai') || s.contains('cash')) return 'Tunai';
  return 'Bayar?';
}
String rapihAlamat(dynamic v) {
  // Buang potongan alamat yang ngulang, misal nama perumahan dobel.
  final bagian = (v ?? '').toString().split(',');
  final terlihat = <String>{};
  final hasil = <String>[];
  for (final b in bagian) {
    final t = b.trim();
    if (t.isEmpty) continue;
    final kunci = t.toLowerCase();
    if (terlihat.any((x) => x.contains(kunci) || kunci.contains(x))) continue;
    terlihat.add(kunci);
    hasil.add(t);
  }
  return hasil.join(', ');
}
String namaPendek(dynamic v) {
  var s = (v ?? '').toString().split(',').first.trim();
  if (s.toLowerCase().startsWith('dekat ')) s = s.substring(6).trim();
  return s.isEmpty ? '-' : s;
}
int tipOrder(dynamic o) => ((o['tip'] as num?)?.toInt() ?? 0);
String labelNunggu(String s) {
  if (isBike(s)) return 'nunggu penumpang';
  if (s.contains('Food')) return 'nunggu resto';
  if (s.contains('Mart')) return 'nunggu toko';
  if (s.contains('Express')) return 'nunggu barang';
  return 'nunggu di titik ambil';
}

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
String tglStr(DateTime d) => d.toIso8601String().substring(0, 10);

class RadarApp extends StatelessWidget {
  const RadarApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          scaffoldBackgroundColor: latar,
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(seedColor: ungu, brightness: Brightness.dark),
        ),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final skalaLayar = (mq.size.width / 390).clamp(0.86, 1.08);
          final skalaFontUser = mq.textScaler.scale(1).clamp(0.9, 1.1);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(skalaLayar * skalaFontUser)),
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

class _HomeState extends State<Home> with WidgetsBindingObserver {
  String service = 'GrabBike Hemat';
  String namaDriver = '';
  String fotoProfil = '';
  int ambilJml = 1;
  int antarJml = 1;
  double? kmKebaca;
  String bayarKebaca = '';
  String kodeKebaca = '';
  String pickupKebaca = '';
  String dropoffKebaca = '';
  final namaC = TextEditingController();
  final nama2C = TextEditingController();
  final argoC = TextEditingController();

  List<dynamic> orders = [];
  List<dynamic> trips = [];
  List<dynamic> titik = [];
  List<dynamic> pengeluaran = [];
  List<dynamic> geser = [];
  Map<String, dynamic> maintenance = {};
  String terakhirBackup = '';
  // Titik awal motor, 2 Jan 2027 pagi sebelum berangkat.
  static const double baseOdo = 69789;
  static const double baseTripOli = 749.5;
  static const String baseTgl = '2027-01-02';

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
  int tab = 0;
  bool readerAktif = true; // dicek lewat kanal, default anggap nyala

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
    WidgetsBinding.instance.addObserver(this);
    muat().then((_) => cekOrderKebaca());
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      cekTengahMalam();
      if (mounted && kerja) setState(() {});
    });
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) cekOrderKebaca();
  }

  Future<void> cekOrderKebaca() async {
    try {
      const kanal = MethodChannel('radar_ojol/reader');
      try {
        final aktif = await kanal.invokeMethod<bool>('readerAktif');
        if (mounted && aktif != null && aktif != readerAktif) {
          setState(() => readerAktif = aktif);
        }
      } catch (_) {} // MainActivity belum ada method-nya, anggap nyala
      final mentah = await kanal.invokeMethod<String>('getLastOrder');
      if (mentah == null || mentah.isEmpty) return;
      // Reader baru ngirim antrian JSON array. Yang auto=true langsung
      // masuk rekap, yang auto=false lanjut ke form kayak dulu.
      final terurai = jsonDecode(mentah);
      final daftar = terurai is List ? terurai : [terurai];
      var adaAuto = 0;
      Map<String, dynamic>? d;
      for (final item in daftar) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        if (m['auto'] == true) {
          final argoAuto = (m['income'] as num?)?.toInt() ?? 0;
          final sidik = (m['sidik'] ?? '').toString();
          final sudah = orders.any((o) => o['sidik'] == sidik && sidik.isNotEmpty);
          if (argoAuto >= 5000 && !sudah && mounted) {
            final svcMentah = (m['service'] ?? '').toString().toLowerCase();
            setState(() {
              orders.add({
                'tgl': DateTime.fromMillisecondsSinceEpoch(
                        (m['time'] as num?)?.toInt() ?? nowMs)
                    .toIso8601String(),
                'service': svcMentah.contains('hemat')
                    ? 'GrabBike Hemat' : 'GrabBike Standar',
                'nama': () {
                  final p = (m['pickup'] ?? '').toString().trim();
                  if (p.isEmpty) return '-';
                  var pendek = p.split(',').first.trim();
                  if (pendek.toLowerCase().startsWith('dekat '))
                    pendek = pendek.substring(6).trim();
                  return pendek.isEmpty ? '-' : pendek;
                }(),
                'nama2': '', 'argo': argoAuto,
                'jumlah': 1, 'ambil': 1, 'antar': 1,
                'km': (m['km'] as num?)?.toDouble() ?? 0.0, 'kosong': 0.0,
                'kmGrab': (m['km'] as num?)?.toDouble(),
                'bayar': (m['payment'] ?? '').toString(), 'tip': (m['tip'] as num?)?.toInt() ?? 0,
                'nungguResto': 0, 'status': 'selesai',
                'standbyNama': null, 'nungguTotal': 0,
                'kode': '', 'sidik': sidik, 'sumber': 'auto',
                'selesaiMs': (m['end_time'] as num?)?.toInt(),
                'pickupNama': (m['pickup'] ?? '').toString(),
                'dropNama': (m['dropoff'] ?? '').toString(),
              });
            });
            adaAuto++;
          }
        } else {
          d = m;
        }
      }
      if (adaAuto > 0) {
        await simpan();
        pesan('Tercatat otomatis bro, $adaAuto orderan masuk rekap');
      }
      if (d == null) {
        await kanal.invokeMethod('clearLastOrder');
        return;
      }
      String ambilTeks(List<String> kunci) {
        for (final k in kunci) {
          final v = d![k];
          if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
        }
        return '';
      }
      int ambilAngka(List<String> kunci) {
        for (final k in kunci) {
          final v = d![k];
          if (v is num) return v.toInt();
          if (v != null) {
            final n = int.tryParse(v.toString().replaceAll(RegExp(r'[^0-9]'), ''));
            if (n != null) return n;
          }
        }
        return 0;
      }
      final layananMentah = ambilTeks(['service', 'layanan', 'jenis']).toLowerCase();
      String? layanan;
      if (layananMentah.contains('hemat')) {
        layanan = 'GrabBike Hemat';
      } else if (layananMentah.contains('standard') || layananMentah.contains('standar') || layananMentah.contains('bike')) {
        layanan = 'GrabBike Standar';
      } else if (layananMentah.contains('food')) {
        layanan = 'GrabFood';
      } else if (layananMentah.contains('mart')) {
        layanan = 'GrabMart';
      } else if (layananMentah.contains('express') || layananMentah.contains('instant')) {
        layanan = 'GrabExpress';
      }
      final argo = ambilAngka(['argo', 'pendapatan', 'income', 'harga', 'fare']);
      final nama = ambilTeks(['nama', 'resto', 'toko', 'pickup', 'ambilNama']);
      final nama2 = ambilTeks(['nama2', 'resto2', 'toko2']);
      final ambil = ambilAngka(['ambil', 'pickupJml']);
      final antar = ambilAngka(['antar', 'dropoffJml', 'tujuanJml']);
      final kmMentah = d['km'] ?? d['jarak'];
      final km = kmMentah is num
          ? kmMentah.toDouble()
          : double.tryParse((kmMentah ?? '').toString().replaceAll(',', '.'));
      if (!mounted) return;
      // Argo trip yang lagi jalan dikunci: bacaan baru nggak nimpa form
      if (trips.isNotEmpty) return;
      setState(() {
        if (layanan != null) service = layanan;
        if (argo > 0) argoC.text = argo.toString();
        if (nama.isNotEmpty) namaC.text = nama;
        if (nama2.isNotEmpty) nama2C.text = nama2;
        if (ambil >= 1 && ambil <= 3) ambilJml = ambil;
        if (antar >= 1 && antar <= 3) antarJml = antar;
        kmKebaca = (km != null && km > 0) ? km : null;
        kodeKebaca = ambilTeks(['kode']);
        pickupKebaca = ambilTeks(['pickup', 'dropoffPickup']);
        dropoffKebaca = ambilTeks(['dropoff']);
        bayarKebaca = ambilTeks(['bayar', 'pembayaran', 'payment']);
      });
      await kanal.invokeMethod('clearLastOrder');
      pesan('Orderan kebaca bro, form udah keisi. Cek dulu, terus masukin ke trip');
    } catch (_) {}
  }

  void cekTengahMalam() {
    if (kerja && mulaiKerja != null) {
      final mulai = DateTime.fromMillisecondsSinceEpoch(mulaiKerja!);
      if (tglStr(mulai) != tglStr(DateTime.now())) {
        kerja = false; istirahat = false;
        mulaiKerja = null; istirahatTotal = 0; istirahatMulai = null;
        nungguMulai = null; segmenMulai = null;
        simpan();
      }
    }
  }

  Future<void> muat() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('radar_v3');
    if (raw == null) return;
    final d = jsonDecode(raw) as Map<String, dynamic>;
    setState(() {
      orders = d['orders'] ?? [];
      trips = d['trips'] ?? [];
      titik = d['titik'] ?? [];
      pengeluaran = d['pengeluaran'] ?? [];
      geser = d['geser'] ?? [];
      maintenance = Map<String, dynamic>.from(d['maintenance'] ?? {});
      terakhirBackup = d['terakhirBackup'] ?? '';
      target = d['target'] ?? 200000;
      namaDriver = d['namaDriver'] ?? '';
      fotoProfil = d['fotoProfil'] ?? '';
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
    cekTengahMalam();
  }

  Future<void> simpan() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('radar_v3', jsonEncode({
      'orders': orders, 'trips': trips, 'titik': titik, 'pengeluaran': pengeluaran, 'geser': geser,
      'maintenance': maintenance, 'terakhirBackup': terakhirBackup, 'target': target,
      'namaDriver': namaDriver, 'fotoProfil': fotoProfil,
      'kerja': kerja, 'istirahat': istirahat, 'mulaiKerja': mulaiKerja,
      'istirahatTotal': istirahatTotal, 'istirahatMulai': istirahatMulai,
      'nungguMulai': nungguMulai, 'segmenMulai': segmenMulai,
      'standbyNama': standbyNama, 'standbyLat': standbyLat, 'standbyLng': standbyLng,
    }));
  }

  bool hariIni(dynamic o) => (o['tgl'] as String).startsWith(tglStr(DateTime.now()));
  List<dynamic> get orderHariIni =>
      orders.where((o) => hariIni(o) && o['status'] == 'selesai').toList();
  int get tipHariIni => orderHariIni.fold(0, (a, o) => a + tipOrder(o));
  int get duitHariIni => orderHariIni.fold(0, (a, o) => a + (o['argo'] as int) + tipOrder(o));
  List<dynamic> get keluarHariIni =>
      pengeluaran.where((e) => hariIni(e)).toList();
  int get totalKeluarHariIni =>
      keluarHariIni.fold(0, (a, e) => a + ((e['nominal'] as num?)?.toInt() ?? 0));
  int get bersihHariIni => duitHariIni - totalKeluarHariIni;
  int get jumlahOrderHariIni =>
      orderHariIni.fold(0, (a, o) => a + ((o['jumlah'] as int?) ?? 1));
  double get kmHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['km'] as num?)?.toDouble() ?? 0));
  double get kosongHariIni =>
      orderHariIni.fold(0.0, (a, o) => a + ((o['kosong'] as num?)?.toDouble() ?? 0));
  int get argoTripJalan => trips.fold(0, (a, t) => a + (t['argo'] as int));
  double get kmGeserHariIni => geser.where((g) => hariIni(g))
      .fold(0.0, (a, g) => a + ((g['km'] as num?)?.toDouble() ?? 0));
  double get kmNonArgoHariIni => kosongHariIni + kmGeserHariIni;
  double get kmTotalHariIni => kmHariIni + kmNonArgoHariIni;
  double get kmSejakBase {
    var total = 0.0;
    for (final o in orders) {
      if (o['status'] != 'selesai') continue;
      if ((o['tgl'] as String).compareTo(baseTgl) < 0) continue;
      total += ((o['km'] as num?)?.toDouble() ?? 0) +
          ((o['kosong'] as num?)?.toDouble() ?? 0);
    }
    for (final g in geser) {
      if ((g['tgl'] as String).compareTo(baseTgl) < 0) continue;
      total += (g['km'] as num?)?.toDouble() ?? 0;
    }
    return total;
  }
  double get tripOli => baseTripOli + kmSejakBase;
  double get odometer => baseOdo + kmSejakBase;
  String kmFmt(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
  int get detikKerja {
    if (!kerja || mulaiKerja == null) return 0;
    var d = (nowMs - mulaiKerja!) ~/ 1000 - istirahatTotal;
    if (istirahat && istirahatMulai != null) d -= (nowMs - istirahatMulai!) ~/ 1000;
    return d < 0 ? 0 : d;
  }
  int get rpPerJam {
    if (detikKerja >= 3600) return duitHariIni * 3600 ~/ detikKerja;
    if (orderHariIni.length < 2) return 0;
    final jam = orderHariIni.map((o) => DateTime.parse(o['tgl'])).toList()..sort();
    final span = jam.last.difference(jam.first).inSeconds;
    return span >= 3600 ? duitHariIni * 3600 ~/ span : 0;
  }
  int get detikNunggu {
    if (!kerja || istirahat || trips.isNotEmpty) return 0;
    // Nunggu dihitung dari yang paling akhir: awal standby, atau
    // orderan terakhir hari ini. Jadi habis drop, timer mulai lagi
    // dari nol walau orderannya kecatat lewat jalur capture.
    var mulai = nungguMulai ?? nowMs;
    for (final o in orderHariIni) {
      if (o['status'] != 'selesai') continue;
      final t = (o['selesaiMs'] as num?)?.toInt() ??
          DateTime.tryParse(o['tgl'] ?? '')?.millisecondsSinceEpoch;
      if (t != null && t > mulai) mulai = t;
    }
    final d = (nowMs - mulai) ~/ 1000;
    return d < 0 ? 0 : d;
  }
  int get detikSegmen {
    if (!kerja || istirahat || trips.isNotEmpty || segmenMulai == null) return 0;
    return (nowMs - segmenMulai!) ~/ 1000;
  }


  static const grupKeluar = {
    'Konsumsi': ['Makan', 'Snack', 'Minum', 'Kopi', 'Rokok', 'Obat'],
    'Kendaraan': ['BBM', 'Isi angin', 'Tambal ban', 'Cuci motor', 'Sparepart', 'Servis', 'Oli'],
    'Operasional': ['Parkir', 'Kuota', 'Pulsa', 'Perlengkapan'],
    'Lainnya': ['Lainnya'],
  };
  IconData ikonKeluar(String k) => switch (k) {
        'BBM' || 'Bensin' => Icons.local_gas_station_outlined,
        'Makan' || 'Snack' => Icons.restaurant_outlined,
        'Minum' || 'Kopi' => Icons.coffee_outlined,
        'Rokok' => Icons.smoking_rooms_outlined,
        'Obat' => Icons.medication_outlined,
        'Parkir' => Icons.local_parking_outlined,
        'Kuota' => Icons.wifi_outlined,
        'Pulsa' => Icons.phone_android_outlined,
        'Perlengkapan' => Icons.backpack_outlined,
        'Isi angin' => Icons.air_outlined,
        'Cuci motor' => Icons.local_car_wash_outlined,
        'Tambal ban' || 'Sparepart' || 'Servis' || 'Oli' => Icons.build_outlined,
        _ => Icons.more_horiz,
      };

  void catatPengeluaran([String kategoriAwal = 'BBM']) {
    var kategori = kategoriAwal;
    var sumber = 'Tunai';
    var waktu = DateTime.now();
    var grupBuka = grupKeluar.entries
        .firstWhere((g) => g.value.contains(kategoriAwal),
            orElse: () => grupKeluar.entries.first)
        .key;
    var catatanBuka = false;
    final nominalC = TextEditingController();
    final catatanC = TextEditingController();
    int nominal() =>
        int.tryParse(nominalC.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    // Sering dipakai: dari history, kalau belum ada pakai bawaan.
    final hitungKat = <String, int>{};
    for (final e in pengeluaran) {
      var k = (e['kategori'] ?? '').toString();
      if (k == 'Bensin') k = 'BBM';
      if (k.isNotEmpty && k != 'Lainnya') hitungKat[k] = (hitungKat[k] ?? 0) + 1;
    }
    final sering = hitungKat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final daftarSering = sering.isEmpty
        ? ['BBM', 'Makan', 'Kopi', 'Parkir']
        : sering.take(4).map((e) => e.key).toList();
    void pilihKategori(String k, StateSetter setD) => setD(() {
          kategori = k;
          grupBuka = grupKeluar.entries
              .firstWhere((g) => g.value.contains(k),
                  orElse: () => grupKeluar.entries.first)
              .key;
        });
    bool simpanKeluar() {
      final n = nominal();
      if (n <= 0) return false;
      setState(() => pengeluaran.add({
            'tgl': waktu.toIso8601String(),
            'kategori': kategori, 'nominal': n, 'sumber': sumber,
            'catatan': catatanC.text.trim(),
          }));
      simpan();
      return true;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF232A33),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.94),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 10),
            Container(width: 42, height: 5,
                decoration: BoxDecoration(color: Colors.white24,
                    borderRadius: BorderRadius.circular(3))),
            Padding(padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(children: [
                const Expanded(child: Text('Catat pengeluaran',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
                IconButton(onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close, color: Colors.white54)),
              ])),
            Flexible(child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nominalC, autofocus: true,
              keyboardType: TextInputType.number,
              onChanged: (_) => setD(() {}),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
              decoration: dekorInput('Nominal', ikon: Icons.payments_outlined, awalan: 'Rp ').copyWith(labelText: null, hintText: 'Nominal')),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 7, runSpacing: 7, children: [
            for (final n in [5000, 10000, 15000, 20000, 35000, 50000])
              ActionChip(label: Text('${n ~/ 1000}rb'),
                labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                onPressed: () => setD(() => nominalC.text = '$n')),
          ])),
          const SizedBox(height: 12),
          const Align(alignment: Alignment.centerLeft,
              child: Text('Sering dipakai',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5, color: Colors.white60))),
          const SizedBox(height: 5),
          Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 7, runSpacing: 7, children: [
            for (final k in daftarSering)
              ChoiceChip(avatar: Icon(ikonKeluar(k), size: 16, color: Colors.white),
                label: Text(k), selected: kategori == k, selectedColor: ungu,
                labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                onSelected: (_) => pilihKategori(k, setD)),
          ])),
          const SizedBox(height: 12),
          for (final g in grupKeluar.entries) ...[
            InkWell(
              onTap: () => setD(() => grupBuka = grupBuka == g.key ? '' : g.key),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(children: [
                  Expanded(child: Text(
                      g.value.contains(kategori) ? '${g.key} · $kategori' : g.key,
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5))),
                  Icon(grupBuka == g.key ? Icons.expand_less : Icons.expand_more,
                      color: Colors.white54, size: 20),
                ])),
            ),
            if (grupBuka == g.key) ...[
              Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 7, runSpacing: 7, children: [
                for (final k in g.value)
                  ChoiceChip(avatar: Icon(ikonKeluar(k), size: 16, color: Colors.white),
                    label: Text(k), selected: kategori == k, selectedColor: ungu,
                    labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    onSelected: (_) => pilihKategori(k, setD)),
              ])),
              const SizedBox(height: 6),
            ],
            const Divider(height: 1, color: Colors.white12),
          ],
          const SizedBox(height: 12),
          Row(children: [
            for (final s in ['Tunai', 'Nontunai']) ...[
              ChoiceChip(label: Text(s), selected: sumber == s, selectedColor: ungu,
                labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                onSelected: (_) => setD(() => sumber = s)),
              const SizedBox(width: 7),
            ],
            const Spacer(),
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 16, color: Colors.white),
              label: Text('${waktu.day}/${waktu.month} · ${waktu.hour.toString().padLeft(2, '0')}.${waktu.minute.toString().padLeft(2, '0')}'),
              labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              onPressed: () async {
                final tgl = await showDatePicker(context: ctx, initialDate: waktu,
                    firstDate: DateTime(2024), lastDate: DateTime.now());
                if (tgl == null || !ctx.mounted) return;
                final jam = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(waktu));
                if (jam == null) return;
                setD(() => waktu = DateTime(tgl.year, tgl.month, tgl.day, jam.hour, jam.minute));
              },
            ),
          ]),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerLeft,
              child: Text('Sisa setelah ini ${rp(bersihHariIni - nominal())}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12.5, fontWeight: FontWeight.w700))),
          const SizedBox(height: 6),
          if (!catatanBuka)
            Align(alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setD(() => catatanBuka = true),
                  icon: const Icon(Icons.edit_note_outlined, size: 18),
                  label: const Text('Catatan (boleh kosong)'),
                ))
          else
            TextField(controller: catatanC,
                decoration: dekorInput('Catatan (boleh kosong)', ikon: Icons.edit_note_outlined)),
              ]))),
            Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
              child: Row(children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          TextButton(
            onPressed: () {
              if (!simpanKeluar()) return;
              setD(() { nominalC.clear(); catatanC.clear(); waktu = DateTime.now(); });
              pesan('Tercatat bro, catat lagi aja');
            },
            child: const Text('Simpan + lagi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: ungu),
            onPressed: () {
              if (!simpanKeluar()) return;
              Navigator.pop(ctx);
              pesan('Pengeluaran tercatat bro, sisa hari ini ${rp(bersihHariIni)}');
            },
            child: const Text('Simpan'),
          ),
              ])),
          ]),
        ),
      )),
    );
  }

  String isiBackup() => jsonEncode({
        'aplikasi': 'RadarOjol', 'versi': 1,
        'dibuat': DateTime.now().toIso8601String(),
        'orders': orders, 'trips': trips, 'titik': titik,
        'pengeluaran': pengeluaran, 'geser': geser, 'maintenance': maintenance,
        'target': target, 'namaDriver': namaDriver, 'fotoProfil': fotoProfil,
      });

  Future<void> backupData() async {
    final isi = isiBackup();
    final n = DateTime.now();
    final nama = 'radarojol-backup-${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}.json';
    try {
      await const MethodChannel('radar_ojol/reader')
          .invokeMethod('bagikanBackup', {'isi': isi, 'nama': nama});
      setState(() => terakhirBackup = n.toIso8601String());
      simpan();
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: isi));
      pesan('Backup kesalin bro, tempel ke Drive atau WhatsApp buat disimpan');
    }
  }

  Future<void> terapkanRestore(String isi) async {
    try {
      final d = jsonDecode(isi) as Map<String, dynamic>;
      if (d['aplikasi'] != 'RadarOjol' || d['orders'] is! List) {
        pesan('File itu bukan backup RadarOjol bro');
        return;
      }
      final jmlOrder = (d['orders'] as List).length;
      final jmlKeluar = d['pengeluaran'] is List ? (d['pengeluaran'] as List).length : 0;
      final dibuat = (d['dibuat'] ?? '').toString();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore backup ini?'),
          content: Text('Isinya $jmlOrder orderan dan $jmlKeluar pengeluaran'
              '${dibuat.length >= 16 ? ', dibuat ${dibuat.substring(0, 10)} ${dibuat.substring(11, 16)}' : ''}.\n\nData sekarang diganti isi file ini bro.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      setState(() {
        orders = d['orders'] ?? [];
        trips = d['trips'] ?? [];
        titik = d['titik'] ?? [];
        pengeluaran = d['pengeluaran'] ?? [];
        geser = d['geser'] ?? [];
        maintenance = Map<String, dynamic>.from(d['maintenance'] ?? {});
        target = d['target'] ?? target;
        namaDriver = d['namaDriver'] ?? namaDriver;
        fotoProfil = d['fotoProfil'] ?? fotoProfil;
      });
      await simpan();
      pesan('Restore beres bro, ${orders.length} catatan balik lagi');
    } catch (_) {
      pesan('Backup-nya nggak kebaca bro, cek file-nya');
    }
  }

  Future<void> restoreData() async {
    String? isi;
    try {
      isi = await const MethodChannel('radar_ojol/reader')
          .invokeMethod<String>('pilihBackup');
    } catch (_) {}
    if (isi != null && isi.isNotEmpty) return terapkanRestore(isi);
    if (!mounted) return;
    final c = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore dari teks backup'),
        content: TextField(controller: c, maxLines: 6,
            decoration: const InputDecoration(
                hintText: 'Tempel isi backup di sini', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: ungu),
            onPressed: () { Navigator.pop(ctx); terapkanRestore(c.text); },
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  void menuBackup() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.cloud_upload_outlined, color: ungu),
          title: const Text('Backup data'),
          subtitle: const Text('Kirim ke Drive, WhatsApp, atau email'),
          onTap: () { Navigator.pop(ctx); backupData(); },
        ),
        ListTile(
          leading: const Icon(Icons.cloud_download_outlined, color: ungu),
          title: const Text('Restore data'),
          subtitle: const Text('Ambil dari file backup, data sekarang ketimpa'),
          onTap: () { Navigator.pop(ctx); restoreData(); },
        ),
      ])),
    );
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
      req.headers.set('User-Agent', 'RadarOjol/3.3');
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

  String? titikDikenal(double lat, double lng) {
    for (final t in titik) {
      final jarak = Geolocator.distanceBetween(
          lat, lng, (t['lat'] as num).toDouble(), (t['lng'] as num).toDouble());
      if (jarak <= 150) return t['nama'];
    }
    return null;
  }

  Future<void> standbyOtomatis(Position pos) async {
    // Selesai antar: standby nempel di titik drop terakhir, tanpa
    // nyalain GPS / internet lagi. Nama jalan cuma pas tap Standby manual.
    final dikenal = titikDikenal(pos.latitude, pos.longitude);
    final nama = dikenal ?? 'Titik drop terakhir';
    if (!mounted) return;
    setState(() {
      standbyNama = nama;
      standbyLat = pos.latitude;
      standbyLng = pos.longitude;
      segmenMulai = nowMs;
      nungguMulai = nowMs;

    });
    simpan();
  }

  Future<void> catatStandby() async {
    setState(() => gpsSibuk = true);
    final pos = await ambilGps();
    if (!mounted) return;
    setState(() => gpsSibuk = false);
    if (pos == null) { pesan('GPS nggak kebaca bro, cek izin lokasi'); return; }
    final awal = titikDikenal(pos.latitude, pos.longitude) ??
        await namaJalan(pos.latitude, pos.longitude) ?? 'Titik standby';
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
      if (standbyLat != null) {
        final jarak = Geolocator.distanceBetween(standbyLat!, standbyLng!,
            pos.latitude, pos.longitude) / 1000 * 1.3;
        if (jarak > 0.15) {
          geser.add({'tgl': DateTime.now().toIso8601String(), 'km': jarak,
              'dari': standbyNama, 'ke': nama});
        }
      }
      standbyNama = nama;
      standbyLat = pos.latitude;
      standbyLng = pos.longitude;
      segmenMulai = nowMs;
      nungguMulai = nowMs;
      titik.removeWhere((t) => Geolocator.distanceBetween(pos.latitude, pos.longitude,
              (t['lat'] as num).toDouble(), (t['lng'] as num).toDouble()) <= 150);
      titik.add({'nama': nama, 'lat': pos.latitude, 'lng': pos.longitude});
    });
    simpan();
  }

  void pesan(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s, style: const TextStyle(color: Colors.white)), backgroundColor: const Color(0xFF2A323C), behavior: SnackBarBehavior.floating));

  Future<void> pilihFoto() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (f == null) return;
    setState(() => fotoProfil = f.path); simpan();
  }
  Widget avatarProfil(double r) => GestureDetector(onTap: pilihFoto,
      child: CircleAvatar(radius: r, backgroundColor: unguMuda,
          backgroundImage: fotoProfil.isNotEmpty && File(fotoProfil).existsSync()
              ? FileImage(File(fotoProfil)) : null,
          child: fotoProfil.isEmpty
              ? Text(inisial, style: const TextStyle(color: ungu, fontWeight: FontWeight.w900))
              : null));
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

  // Batch 4.2: simpan hasil baca capture riwayat Grab langsung ke rekap
  Future<void> catatDariCapture() async {
    final hasil = await Navigator.push<HasilCapture>(
      context,
      MaterialPageRoute(builder: (_) => const CatatCapturePage()),
    );
    if (hasil == null || !mounted) return;
    const petaLayanan = {
      'Bike Hemat': 'GrabBike Hemat',
      'Bike Standard': 'GrabBike Standar',
      'Food': 'GrabFood',
      'Mart': 'GrabMart',
      'Express': 'GrabExpress',
    };
    final layanan = petaLayanan[hasil.layanan] ?? hasil.layanan;
    final lamaIdx = orders.indexWhere((o) =>
        (hasil.kode.isNotEmpty && o['kode'] == hasil.kode) ||
        o['sidik'] == hasil.sidikJari);
    if (lamaIdx >= 0) {
      setState(() {
        final o = orders[lamaIdx];
        if (hasil.pasangan.isNotEmpty) {
          o['pasangan'] = hasil.pasangan;
          o['ambil'] = hasil.pasangan.length;
          o['antar'] = hasil.pasangan.length;
          o['pickupNama'] = hasil.pasangan.first['pickup'];
          o['dropNama'] = hasil.pasangan.first['drop'];
          o['nama'] = hasil.pasangan.first['pickup'];
          if (hasil.pasangan.length > 1) {
            o['nama2'] = hasil.pasangan[1]['pickup'];
          }
        }
        if (hasil.totalTarif > 0) o['totalTarif'] = hasil.totalTarif;
        if (hasil.biayaPlatform > 0) o['biayaPlatform'] = hasil.biayaPlatform;
        if (hasil.dibayarPenumpang > 0) {
          o['dibayarPenumpang'] = hasil.dibayarPenumpang;
        }
        if (hasil.bayar.isNotEmpty) o['bayar'] = hasil.bayar;
      });
      simpan();
      pesan('Data lama dilengkapi bro, pickup/drop-nya sekarang keisi');
      return;
    }
    final mirip = orders.any((o) =>
        o['status'] == 'selesai' &&
        o['service'] == layanan &&
        o['argo'] == hasil.argo &&
        (o['tgl'] as String).startsWith(tglStr(hasil.jam)));
    if (mirip) {
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Kayaknya udah ada'),
          content: Text('Hari itu udah ada $layanan ${rp(hasil.argo)}. '
              'Ini orderan yang sama, atau memang dapat dua kali?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Sama, batalin')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Beda, simpan')),
          ],
        ),
      );
      if (lanjut != true || !mounted) return;
    }
    setState(() {
      orders.add({
        'tgl': hasil.jam.toIso8601String(), 'service': layanan,
        'nama': hasil.tempat.isEmpty ? '-' : hasil.tempat,
        'nama2': hasil.pasangan.length > 1 ? hasil.pasangan[1]['pickup'] : '',
        'argo': hasil.argo, 'jumlah': hasil.jumlah,
        'ambil': hasil.jumlah, 'antar': hasil.jumlah,
        'km': hasil.km, 'kosong': 0.0, 'kmGrab': hasil.km, 'bayar': '',
        'nungguResto': 0, 'status': 'selesai',
        'standbyNama': null, 'nungguTotal': 0,
        'kode': hasil.kode, 'sidik': hasil.sidikJari, 'sumber': 'capture',
        'pasangan': hasil.pasangan,
        'pickupNama': hasil.pasangan.isEmpty ? '' : hasil.pasangan.first['pickup'],
        'dropNama': hasil.pasangan.isEmpty ? '' : hasil.pasangan.first['drop'],
        'totalTarif': hasil.totalTarif, 'biayaPlatform': hasil.biayaPlatform,
        'dibayarPenumpang': hasil.dibayarPenumpang, 'bayar': hasil.bayar, 'tip': hasil.tip,
      });
    });
    simpan();
    pesan('Kecatat bro: $layanan ${rp(hasil.argo)} masuk rekap');
  }

  void masukTrip() {
    final argo = int.tryParse(argoC.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (argo <= 0) { pesan('Argo diisi dulu bro'); return; }
    final nama1 = isBike(service) ? '' : namaC.text.trim();
    final nama2 = isBike(service) ? '' : nama2C.text.trim();
    setState(() {
      mulaiKerjaOtomatis();
      trips.add({
        'service': service,
        'nama': nama1.isEmpty ? '-' : nama1,
        'nama2': nama2,
        'argo': argo,
        'kmGrab': kmKebaca,
        'bayar': bayarKebaca, 'kode': kodeKebaca,
        'pickupNama': pickupKebaca, 'dropNama': dropoffKebaca, 'titikOrder': <dynamic>[],
        'ambil': isBike(service) ? 1 : ambilJml,
        'antar': isBike(service) ? 1 : antarJml,
        'tahap': 0,
        'sejak': nowMs,
        'nungguResto': 0,
        'kmJalan': 0.0,
        'kosong': 0.0,
        'lastLat': null, 'lastLng': null,
        'standbyLat': standbyLat, 'standbyLng': standbyLng, 'standbyNama': standbyNama,
        'nungguTotal': detikNunggu, 'nungguSegmen': detikSegmen,
      });
      namaC.clear(); nama2C.clear(); argoC.clear();
      ambilJml = 1; antarJml = 1;
      kmKebaca = null; bayarKebaca = ''; kodeKebaca = ''; pickupKebaca = ''; dropoffKebaca = '';
    });
    simpan();
  }

  int totalTahap(dynamic t) => (t['ambil'] as int) * 2 + (t['antar'] as int);
  bool tahapAmbil(dynamic t) => (t['tahap'] as int) < (t['ambil'] as int) * 2;
  int nomorAmbil(dynamic t) => (t['tahap'] as int) ~/ 2 + 1;
  int nomorAntar(dynamic t) => (t['tahap'] as int) - (t['ambil'] as int) * 2 + 1;

  String labelTombol(dynamic t) {
    if (tahapAmbil(t)) {
      final n = nomorAmbil(t);
      final label = (t['ambil'] as int) > 1 ? ' $n' : '';
      return (t['tahap'] as int).isEven ? 'Sampai ambil$label' : 'Dapat, jalan$label';
    }
    final n = nomorAntar(t);
    if ((t['antar'] as int) == 1) return 'Selesai antar';
    return n == (t['antar'] as int) ? 'Selesai antar $n' : 'Antar $n selesai';
  }
  String labelStatus(dynamic t) {
    if (tahapAmbil(t)) {
      final n = nomorAmbil(t);
      final label = (t['ambil'] as int) > 1 ? ' $n' : '';
      return (t['tahap'] as int).isEven
          ? 'Menuju ambil$label'
          : '${labelNunggu(t['service'])[0].toUpperCase()}${labelNunggu(t['service']).substring(1)}$label';
    }
    final n = nomorAntar(t);
    return (t['antar'] as int) > 1 ? 'Antar $n dari ${t['antar']}' : 'Antar';
  }
  List<String> daftarLokasi(dynamic t) => [
        for (int i = 1; i <= (t['ambil'] as int); i++) 'Ambil $i',
        for (int i = 1; i <= (t['antar'] as int); i++) 'Antar $i',
      ];
  int lokasiSekarang(dynamic t) {
    if (tahapAmbil(t)) return nomorAmbil(t) - 1;
    return (t['ambil'] as int) + nomorAntar(t) - 1;
  }

  Future<void> majuTrip(int i) async {
    final t = trips[i];
    t['ambil'] ??= 1; t['antar'] ??= 1; t['tahap'] ??= 0;
    final tahapTerakhir = (t['tahap'] as int) + 1 >= totalTahap(t);
    if (tahapTerakhir) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Simpan ke Riwayat?'),
          content: Text('${t['service']} · ${rp(t['argo'] as int)}\nArgo ini yang masuk rekap bro, cek dulu.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Belum')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Simpan')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final pos = await ambilGps();
    if (!mounted) return;
    var selesaiSemua = false;
    setState(() {
      if (tahapAmbil(t) && (t['tahap'] as int).isEven) {
        if (pos != null) {
          if (nomorAmbil(t) == 1 && t['standbyLat'] != null) {
            t['kosong'] = Geolocator.distanceBetween(
                    (t['standbyLat'] as num).toDouble(), (t['standbyLng'] as num).toDouble(),
                    pos.latitude, pos.longitude) / 1000 * 1.3;
          }
          if (t['lastLat'] != null) {
            t['kmJalan'] = (t['kmJalan'] as num).toDouble() +
                Geolocator.distanceBetween((t['lastLat'] as num).toDouble(),
                        (t['lastLng'] as num).toDouble(), pos.latitude, pos.longitude) / 1000;
          }
          t['lastLat'] = pos.latitude; t['lastLng'] = pos.longitude;
        }
      } else if (tahapAmbil(t)) {
        t['nungguResto'] = (t['nungguResto'] as int) + (nowMs - (t['sejak'] as int)) ~/ 1000;
      } else {
        if (pos != null && t['lastLat'] != null) {
          t['kmJalan'] = (t['kmJalan'] as num).toDouble() +
              Geolocator.distanceBetween((t['lastLat'] as num).toDouble(),
                      (t['lastLng'] as num).toDouble(), pos.latitude, pos.longitude) / 1000;
          t['lastLat'] = pos.latitude; t['lastLng'] = pos.longitude;
        }
      }
      (t['titikOrder'] ??= <dynamic>[]).add({
        'jenis': tahapAmbil(t) ? ((t['tahap'] as int).isEven ? 'Pickup' : 'Jalan') : 'Drop',
        'nomor': tahapAmbil(t) ? nomorAmbil(t) : nomorAntar(t),
        'lat': pos?.latitude, 'lng': pos?.longitude, 'jam': nowMs,
      });
      t['tahap'] = (t['tahap'] as int) + 1;
      t['sejak'] = nowMs;
      if ((t['tahap'] as int) >= totalTahap(t)) {
        selesaiSemua = true;
        final jumlah = (t['ambil'] as int) > (t['antar'] as int)
            ? t['ambil'] as int : t['antar'] as int;
        orders.add({
          'tgl': DateTime.now().toIso8601String(), 'service': t['service'],
          'nama': t['nama'], 'nama2': t['nama2'] ?? '', 'argo': t['argo'],
          'jumlah': jumlah, 'ambil': t['ambil'], 'antar': t['antar'],
          'km': (t['kmJalan'] as num).toDouble() > 0
              ? (t['kmJalan'] as num).toDouble()
              : ((t['kmGrab'] as num?)?.toDouble() ?? 0.0),
          'kosong': (t['kosong'] as num).toDouble(),
          'kode': t['kode'] ?? '', 'pickupNama': t['pickupNama'] ?? '',
          'dropNama': t['dropNama'] ?? '', 'titikOrder': t['titikOrder'] ?? [],
          'kmGrab': t['kmGrab'], 'bayar': t['bayar'] ?? '',
          'nungguResto': t['nungguResto'], 'status': 'selesai',
          'standbyNama': t['standbyNama'], 'nungguTotal': t['nungguTotal'],
        });
        trips.removeAt(i);
      }
    });
    simpan();
    if (selesaiSemua && trips.isEmpty && kerja && pos != null) {
      await standbyOtomatis(pos);
    } else if (selesaiSemua && trips.isEmpty && kerja) {
      setState(() { nungguMulai = nowMs; segmenMulai = nowMs; });
      simpan();
    }
  }

  void batalTrip(int i) {
    setState(() {
      final t = trips.removeAt(i);
      orders.add({
        'tgl': DateTime.now().toIso8601String(), 'service': t['service'],
        'nama': t['nama'], 'nama2': t['nama2'] ?? '', 'argo': 0,
        'jumlah': 1, 'ambil': t['ambil'] ?? 1, 'antar': t['antar'] ?? 1,
        'km': 0.0, 'kosong': 0.0,
        'nungguResto': t['nungguResto'] ?? 0, 'status': 'batal',
        'standbyNama': t['standbyNama'], 'nungguTotal': t['nungguTotal'],
      });
      if (trips.isEmpty && kerja) { nungguMulai = nowMs; segmenMulai = nowMs; }
    });
    simpan();
  }
    Widget kartu(Widget child, {EdgeInsets? pad}) => Container(
        width: double.infinity,
        padding: pad ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: warnaKartu,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.25),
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
          color: aktif ? null : const Color(0xFF262E37),
          borderRadius: BorderRadius.circular(14),
          boxShadow: aktif
              ? [BoxShadow(color: ungu.withOpacity(0.35), blurRadius: 10, offset: const Offset(0, 4))]
              : [],
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(ikon, size: 19, color: aktif ? Colors.white : Colors.white60),
          const SizedBox(width: 7),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown,
              child: Text(nama, maxLines: 1,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                      color: aktif ? Colors.white : Colors.white60)))),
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
                  color: service == penuh ? unguMuda : const Color(0xFF262E37),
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
                            color: service == penuh ? unguTua : Colors.white)),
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
        filled: true, fillColor: const Color(0xFF262E37),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: Color(0xFFE2E2EA))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: Color(0xFFE2E2EA))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: ungu, width: 1.6)),
      );

  Widget pilihanJumlah(String label, int nilai, ValueChanged<int> ubah, VoidCallback refresh) {
    return Expanded(child: Row(children: [
      Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      const SizedBox(width: 6),
      for (int n = 1; n <= 3; n++) ...[
        GestureDetector(
          onTap: () { setState(() => ubah(n)); refresh(); },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 30, height: 30,
            decoration: BoxDecoration(
              color: nilai == n ? ungu : const Color(0xFF262E37),
              shape: BoxShape.circle,
            ),
            child: Center(child: Text('$n',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13,
                    color: nilai == n ? Colors.white : Colors.white60))),
          ),
        ),
        if (n < 3) const SizedBox(width: 4),
      ],
    ]));
  }

  Widget formOrderan(VoidCallback refresh) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        ikonKotak(Icons.bolt, ungu, unguMuda),
        const SizedBox(width: 8),
        const Flexible(child: Text('Orderan baru', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        const Spacer(),
        Flexible(child: Text(service, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 12))),
      ]),
      if (kmKebaca != null || bayarKebaca.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          [
            if (kmKebaca != null) 'Kebaca ${kmFmt(kmKebaca!)}',
            if (bayarKebaca.isNotEmpty) bayarKebaca,
          ].join(' · '),
          style: const TextStyle(color: ungu, fontSize: 12, fontWeight: FontWeight.w700)),
      ],
      const SizedBox(height: 10),
      Row(children: [
        tombolGrup('Bike', Icons.two_wheeler, refresh),
        const SizedBox(width: 8),
        tombolGrup('Paket', Icons.inventory_2_outlined, refresh),
      ]),
      const SizedBox(height: 8),
      pilihanLayanan(refresh),
      if (!isBike(service)) ...[
        const SizedBox(height: 10),
        Row(children: [
          pilihanJumlah('Ambil', ambilJml, (n) => ambilJml = n, refresh),
          pilihanJumlah('Antar', antarJml, (n) => antarJml = n, refresh),
        ]),
      ],
      const SizedBox(height: 10),
      Row(children: [
        if (!isBike(service)) ...[
          Expanded(flex: 3, child: TextField(
            controller: namaC,
            decoration: dekorInput(ambilJml > 1 ? 'Nama toko/resto 1' : 'Nama toko/resto',
                ikon: Icons.storefront_outlined),
          )),
          const SizedBox(width: 8),
        ],
        Expanded(flex: 2, child: TextField(
          controller: argoC, keyboardType: TextInputType.number,
          decoration: dekorInput('Argo total', awalan: 'Rp '),
        )),
      ]),
      if (!isBike(service) && ambilJml > 1) ...[
        const SizedBox(height: 8),
        TextField(
          controller: nama2C,
          decoration: dekorInput('Nama toko/resto 2 (boleh kosong)',
              ikon: Icons.storefront_outlined),
        ),
      ],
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
          t['ambil'] ??= 1; t['antar'] ??= 1;
          t['tahap'] ??= (t['status'] as int?) ?? 0;
          t['kmJalan'] ??= 0.0; t['kosong'] ??= 0.0;
          final sejak = (nowMs - (t['sejak'] as int)) ~/ 1000;
          final lokasi = daftarLokasi(t);
          final sekarang = lokasiSekarang(t);
          final namaGabung = [
            if ((t['nama'] as String).isNotEmpty) t['nama'] as String,
            if (((t['nama2'] as String?) ?? '').isNotEmpty) t['nama2'] as String,
          ].join(' + ');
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
                  '${t['service']}${namaGabung.isEmpty ? '' : ' · $namaGabung'}',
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
              Wrap(spacing: 5, runSpacing: 5, children: [
                for (int s = 0; s < lokasi.length; s++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: s < sekarang ? hijau : s == sekarang ? ungu : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: s <= sekarang ? Colors.transparent : const Color(0xFFD8D8E2)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(s < sekarang ? Icons.check : Icons.place_outlined,
                          size: 12, color: s <= sekarang ? Colors.white : Colors.grey),
                      const SizedBox(width: 3),
                      Text(lokasi[s], style: TextStyle(fontSize: 11.5,
                          fontWeight: s == sekarang ? FontWeight.w800 : FontWeight.normal,
                          color: s <= sekarang ? Colors.white : Colors.grey)),
                    ]),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                const Icon(Icons.timer_outlined, size: 15, color: Colors.white54),
                const SizedBox(width: 4),
                Expanded(child: Text('${labelStatus(t)} · ${dur(sejak)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white60))),
                Text('${lokasi.length} lokasi',
                    style: const TextStyle(fontSize: 11.5, color: Colors.white54)),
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
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: unguMuda, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.account_balance_wallet_outlined, size: 17, color: ungu),
          const SizedBox(width: 7),
          Expanded(child: Text(
            '${trips.length} trip jalan · total ${rp(argoTripJalan)}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: unguTua))),
        ]),
      ),
      const SizedBox(height: 6),
      const Text('Dapat orderan kedua? Tap + Gabungan di kanan atas.',
          style: TextStyle(color: Colors.white54, fontSize: 11.5)),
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
        opacity: onTap == null ? 0.75 : 1,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            gradient: gradasi ? const LinearGradient(colors: [ungu, unguTua]) : null,
            color: gradasi ? null : (latarBtn ?? const Color(0xFF262E37)),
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


  void menuTambah() {
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      backgroundColor: warnaKartu,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: ikonKotak(Icons.payments_outlined, Colors.deepOrange, const Color(0xFF33291F)),
            title: const Text('Catat pengeluaran', style: TextStyle(fontWeight: FontWeight.w800)),
            onTap: () { Navigator.pop(ctx); catatPengeluaran(); },
          ),
          ListTile(
            leading: ikonKotak(Icons.two_wheeler, ungu, unguMuda),
            title: const Text('Orderan manual', style: TextStyle(fontWeight: FontWeight.w800)),
            onTap: () {
              Navigator.pop(ctx);
              showModalBottomSheet(
                context: context, isScrollControlled: true,
                backgroundColor: warnaKartu,
                shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                builder: (_) => SafeArea(child: Padding(
                  padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
                  child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: StatefulBuilder(
                          builder: (_, setS) => formOrderan(() => setS(() {})))),
                )),
              );
            },
          ),
          ListTile(
            leading: ikonKotak(Icons.photo_library_outlined, Colors.teal, const Color(0xFF1E2E2A)),
            title: const Text('Upload capture riwayat', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text('Baca rincian Grab dari gambar', style: TextStyle(color: Colors.white54, fontSize: 12)),
            onTap: () { Navigator.pop(ctx); catatDariCapture(); },
          ),
        ]),
      )),
    );
  }

  Widget kartuRadar() => kartu(Row(children: [
        SizedBox(width: 92, height: 92, child: CustomPaint(painter: _RadarPainter())),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Radar Map', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(color: unguMuda, borderRadius: BorderRadius.circular(20)),
            child: const Text('Coming soon',
                style: TextStyle(color: ungu, fontSize: 11, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          const Text('Titik jemput dan area gacor tampil di sini',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
        ])),
      ]));

  Widget halamanBeranda() {
    final persen = target == 0 ? 0.0 : (duitHariIni / target).clamp(0.0, 1.0);
    final urutTerakhir = [...orderHariIni]
        ..sort((a, b) => (b['tgl'] as String).compareTo(a['tgl'] as String));
    final terakhir = urutTerakhir.isEmpty ? null : urutTerakhir.first;
    return SafeArea(child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      children: [
        Row(children: [
          Container(width: 40, height: 40,
              decoration: BoxDecoration(color: unguMuda, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.radar, color: ungu, size: 23)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Radar Ojol', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, height: 1)),
            Text('${namaDriver.trim().isEmpty ? 'Halo, bro' : 'Halo, $namaDriver'} · ${readerAktif ? 'Reader aktif' : 'Reader mati'}',
                style: TextStyle(color: readerAktif ? Colors.white54 : Colors.redAccent, fontSize: 11.5)),
          ])),
          avatarProfil(20),
        ]),
        const SizedBox(height: 16),
        kartu(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('Omset hari ini',
                style: TextStyle(color: Colors.white60, fontSize: 13))),
            Text('$jumlahOrderHariIni orderan',
                style: const TextStyle(color: ungu, fontWeight: FontWeight.w800, fontSize: 12)),
          ]),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
              child: Text(rp(duitHariIni),
                  style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w900, height: 1.05))),
          if (tipHariIni > 0) Text('Termasuk tip ${rp(tipHariIni)}',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const Divider(height: 24, color: Colors.white12),
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Sisa', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(rp(bersihHariIni), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: bersihHariIni < 0 ? Colors.redAccent : null)),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Pengeluaran', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(rp(totalKeluarHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Per jam', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(rp(rpPerJam), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            ])),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Text('Target omset ${rp(target)}',
                style: const TextStyle(color: Colors.white60, fontSize: 12))),
            Text('${(persen * 100).round()}%',
                style: const TextStyle(color: ungu, fontWeight: FontWeight.w900)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: persen, minHeight: 8,
                  backgroundColor: Colors.white10, color: ungu)),
        ])),
        const SizedBox(height: 12),
        kartu(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Kilometer hari ini',
              style: TextStyle(color: Colors.white60, fontSize: 13)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Km argo', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(kmFmt(kmHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Km non-argo', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(kmFmt(kmNonArgoHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Total', style: TextStyle(color: Colors.white54, fontSize: 12)),
              Text(kmFmt(kmTotalHariIni), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            ])),
          ]),
          const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(6),
            child: Row(children: [
              Expanded(flex: kmTotalHariIni <= 0 ? 1 : (kmHariIni / kmTotalHariIni * 100).round().clamp(1, 99),
                child: Container(height: 8, color: ungu)),
              Expanded(flex: kmTotalHariIni <= 0 ? 1 : 100 - (kmHariIni / kmTotalHariIni * 100).round().clamp(1, 99),
                child: Container(height: 8, color: Colors.white24)),
            ])),
          const SizedBox(height: 6),
          Text('Non-argo itu jemput plus geser titik nunggu · Trip oli ${kmFmt(tripOli)} km · Odometer ${odometer.round()}',
              style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
        ])),
        const SizedBox(height: 12),
        if (trips.isNotEmpty) ...[kartu(kartuTrip()), const SizedBox(height: 12)],
        kartu(Column(children: [
          Row(children: [
            Container(width: 11, height: 11, decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: !kerja ? Colors.grey : istirahat ? Colors.blueGrey
                    : trips.isNotEmpty ? Colors.green : Colors.orange)),
            const SizedBox(width: 9),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(!kerja ? 'Belum mulai kerja' : istirahat ? 'Lagi istirahat'
                      : trips.isNotEmpty ? 'Lagi jalan orderan' : 'Standby: $standbyNama',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              Text(kerja && !istirahat && trips.isEmpty
                      ? 'Nunggu ${dur(detikNunggu)} · kerja ${dur(detikKerja)}'
                      : 'Kerja ${dur(detikKerja)} hari ini',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ])),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            tombolKecil(onTap: gpsSibuk ? null : catatStandby,
                ikon: Icons.my_location, label: gpsSibuk ? 'GPS...' : 'Standby'),
            const SizedBox(width: 8),
            tombolKecil(onTap: kerja ? toggleIstirahat : null,
                ikon: istirahat ? Icons.play_arrow : Icons.coffee_outlined,
                label: istirahat ? 'Lanjut' : 'Istirahat'),
            const SizedBox(width: 8),
            tombolKecil(onTap: toggleKerja,
                ikon: kerja ? Icons.power_settings_new : Icons.play_arrow,
                label: kerja ? 'Selesai' : 'Mulai', gradasi: !kerja,
                latarBtn: const Color(0xFF332227),
                warnaTeks: kerja ? Colors.redAccent : Colors.white),
          ]),
        ])),
        const SizedBox(height: 12),
        const SizedBox(height: 18),
        Row(children: [
          const Expanded(child: Text('Riwayat orderan',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
          TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(
              builder: (_) => HalamanRiwayat(orders: orders, onUbah: simpan))),
              child: const Text('Lihat semua ›')),
        ]),
        if (urutTerakhir.isEmpty)
          const Text('Belum ada orderan hari ini bro', style: TextStyle(color: Colors.white54)),
        for (final o in urutTerakhir.take(3))
          Padding(padding: const EdgeInsets.only(bottom: 8), child: kartu(Row(children: [
            ikonKotak(ikonLayanan(o['service'] ?? ''), ungu, unguMuda),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${namaPendek(o['pickupNama'] ?? o['nama'])} → ${namaPendek(o['dropNama'])}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('${o['service']} · ${(o['tgl'] as String).substring(11, 16)}${labelBayar(o['bayar']).isEmpty ? '' : ' · ${labelBayar(o['bayar'])}'}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ])),
            Text('+${rp((o['argo'] as num).toInt() + tipOrder(o))}',
                style: const TextStyle(color: ungu, fontWeight: FontWeight.w900)),
          ]))),
      ],
    ));
  }

  Widget halamanMap() {
    final urut = orders.where((o) => o['status'] == 'selesai').toList()
      ..sort((a, b) => (b['tgl'] as String).compareTo(a['tgl'] as String));
    final last = urut.isEmpty ? null : urut.first;
    final hitungArea = <String, int>{};
    for (final o in urut) {
      final a = namaPendek(o['pickupNama'] ?? o['nama']);
      if (a != '-') hitungArea[a] = (hitungArea[a] ?? 0) + 1;
    }
    final area = hitungArea.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 18), children: [
      const Text('Peta Area', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
      const SizedBox(height: 14),
      kartuRadar(),
      const SizedBox(height: 12),
      kartu(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _menuAtur(Icons.my_location, 'Titik standby terakhir', '$standbyNama · tap buat update posisi sekarang', catatStandby),
        if (last != null) ...[
          _menuAtur(Icons.trip_origin, 'Last pickup',
              '${namaPendek(last['pickupNama'] ?? last['nama'])} · ${(last['tgl'] as String).substring(11, 16)}', () {}),
          _menuAtur(Icons.place_outlined, 'Last drop', namaPendek(last['dropNama']), () {}),
        ],
        _menuAtur(Icons.local_gas_station_outlined, 'SPBU dan tambal ban',
            'Titik terdekat menyusul di peta', () {}),
      ])),
      const SizedBox(height: 18),
      const Text('History lokasi jemput', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
      const SizedBox(height: 8),
      if (area.isEmpty) const Text('Belum ada history lokasi bro', style: TextStyle(color: Colors.white54)),
      for (final e in area.take(8))
        Padding(padding: const EdgeInsets.only(bottom: 8), child: kartu(Row(children: [
          const Icon(Icons.place_outlined, color: ungu, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700))),
          Text('${e.value}x', style: const TextStyle(fontWeight: FontWeight.w900, color: ungu)),
        ]))),
    ]));
  }

  Widget halamanKeuangan() => SafeArea(child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        children: [
          const Text('Keuangan', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          kartu(Column(children: [
            _barisUang('Omset hari ini', duitHariIni, ungu),
            _barisUang('Pengeluaran hari ini', totalKeluarHariIni, Colors.deepOrange),
            const Divider(height: 22, color: Colors.white12),
            _barisUang('Sisa hari ini', bersihHariIni, bersihHariIni < 0 ? Colors.redAccent : Colors.white, besar: true),
          ])),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => catatPengeluaran(),
            icon: const Icon(Icons.add),
            label: const Text('Catat pengeluaran'),
            style: FilledButton.styleFrom(backgroundColor: ungu,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
          ),
          const SizedBox(height: 18),
          const Text('Pengeluaran hari ini',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (keluarHariIni.isEmpty)
            const Text('Belum ada pengeluaran tercatat',
                style: TextStyle(color: Colors.white54)),
          for (final e in keluarHariIni.reversed)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: kartu(Row(children: [
              ikonKotak(ikonKeluar(e['kategori'] ?? ''), Colors.deepOrange, const Color(0xFF33291F)),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((e['catatan'] ?? '').toString().isEmpty
                    ? e['kategori'] : '${e['kategori']} · ${e['catatan']}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${(e['tgl'] as String).substring(11, 16)} · ${e['sumber'] ?? 'Tunai'}',
                    style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
              ])),
              Text(rp((e['nominal'] as num).toInt()),
                  style: const TextStyle(fontWeight: FontWeight.w900)),
              IconButton(icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 20),
                  onPressed: () { setState(() => pengeluaran.remove(e)); simpan(); }),
            ]), pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 6))),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => HalamanRekap(orders: orders))),
            icon: const Icon(Icons.bar_chart),
            label: const Text('Rekap mingguan dan bulanan'),
          ),
        ],
      ));

  Widget _barisUang(String label, int nilai, Color warna, {bool besar = false}) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
        Expanded(child: Text(label,
            style: TextStyle(color: Colors.white60, fontSize: besar ? 15 : 13.5,
                fontWeight: besar ? FontWeight.w800 : FontWeight.w400))),
        Text(rp(nilai), style: TextStyle(color: warna,
            fontSize: besar ? 21 : 16, fontWeight: FontWeight.w900)),
      ]));

  Widget halamanAtur() => SafeArea(child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        children: [
          const Text('Atur', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          kartu(Column(children: [
            _menuAtur(Icons.person_outline, 'Nama driver',
                namaDriver.isEmpty ? 'Belum diisi' : namaDriver, editNama),
            _menuAtur(Icons.gps_fixed, 'Target omset harian', rp(target), editTarget),
            _menuAtur(Icons.photo_camera_outlined, 'Foto profil', 'Pilih dari galeri', pilihFoto),
          ])),
          const SizedBox(height: 12),
          kartu(Column(children: [
            _menuAtur(Icons.build_outlined, 'Maintenance',
                'Trip oli ${kmFmt(tripOli)} km · sisa ${kmFmt(1800 - tripOli)} km lagi',
                () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => halamanMaintenance()))),
            _menuAtur(Icons.cloud_upload_outlined, 'Backup data',
                terakhirBackup.isEmpty
                    ? 'Terakhir backup: belum pernah'
                    : 'Terakhir backup: ${terakhirBackup.substring(0, 10)} ${terakhirBackup.substring(11, 16)}',
                backupData),
            _menuAtur(Icons.cloud_download_outlined, 'Restore data',
                'Pilih file backup', restoreData),
          ])),
          const SizedBox(height: 12),
          kartu(Row(children: [
            Icon(readerAktif ? Icons.check_circle : Icons.warning_amber_rounded,
                color: readerAktif ? Colors.green : Colors.redAccent),
            const SizedBox(width: 10),
            Expanded(child: Text(readerAktif
                ? 'Reader aktif, orderan kebaca otomatis'
                : 'Reader mati, orderan nggak kebaca otomatis')),
            if (!readerAktif)
              TextButton(
                onPressed: () async {
                  try {
                    await const MethodChannel('radar_ojol/reader')
                        .invokeMethod('bukaSettingAccessibility');
                  } catch (_) {}
                },
                child: const Text('Nyalain'),
              ),
          ])),
          const SizedBox(height: 26),
          const Center(child: Column(children: [
            Text('Radar Ojol', style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white70)),
            SizedBox(height: 2),
            Text('Dari Driver - Untuk Driver',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
            SizedBox(height: 2),
            Text('© 2026–2027 HarDev',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
            SizedBox(height: 2),
            Text('Versi 3.6.2',
                style: TextStyle(color: Colors.white24, fontSize: 11)),
          ])),
        ],
      ));

  static const itemMaintenance = [
    ('Oli mesin', 1800), ('Oli gardan', 8000), ('Busi', 8000),
    ('Filter udara', 12000), ('Kampas rem', 10000), ('Ban', 15000),
  ];

  Widget halamanMaintenance() {
    final sisaOli = 1800 - tripOli;
    return Scaffold(
      appBar: AppBar(title: const Text('Maintenance')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 18), children: [
        kartu(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Trip oli ${kmFmt(tripOli)} dari 1.800 km',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 10),
          ClipRRect(borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                  value: (tripOli / 1800).clamp(0.0, 1.0), minHeight: 8,
                  backgroundColor: Colors.white10, color: ungu)),
          const SizedBox(height: 8),
          Text('Sisa ${kmFmt(sisaOli)} km lagi · Odometer ${odometer.round()}',
              style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
        ])),
        const SizedBox(height: 12),
        kartu(Column(children: [
          for (final item in itemMaintenance)
            _menuAtur(Icons.build_outlined, item.$1,
                'Sisa ${kmFmt(item.$2 - (odometer - ((maintenance[item.$1] as num?)?.toDouble() ?? baseOdo)))} km lagi',
                () => menuItemMaintenance(item.$1)),
          _menuAtur(Icons.battery_charging_full_outlined, 'Aki',
              maintenance.containsKey('Aki') ? 'Sudah dicatat' : 'Belum dicatat, cek dulu ya',
              () => menuItemMaintenance('Aki')),
        ])),
        const SizedBox(height: 12),
        const Text('Nggak wajib diisi semua bro. Yang belum tahu biarin aja, catat pas beneran diganti.',
            style: TextStyle(color: Colors.white54, fontSize: 12.5)),
      ]),
    );
  }

  void menuItemMaintenance(String nama) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.check_circle_outline, color: ungu),
          title: Text('$nama baru diganti hari ini'),
          onTap: () {
            Navigator.pop(ctx);
            setState(() => maintenance[nama] = odometer);
            simpan();
            pesan('Tercatat bro, hitungan $nama mulai lagi dari odometer sekarang');
          },
        ),
        ListTile(
          leading: const Icon(Icons.help_outline, color: ungu),
          title: const Text('Belum tahu, biarin aja'),
          onTap: () => Navigator.pop(ctx),
        ),
      ])),
    );
  }

  Widget _menuAtur(IconData ikon, String judul, String sub, VoidCallback onTap) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: ikonKotak(ikon, ungu, unguMuda),
        title: Text(judul, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(sub, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final halaman = [
      halamanBeranda(),
      halamanMap(),
      halamanKeuangan(),
      halamanAtur(),
    ];
    Widget tombolTab(int i, IconData ikon, String label) => Expanded(
          child: GestureDetector(
            onTap: () => setState(() => tab = i),
            behavior: HitTestBehavior.opaque,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(ikon, size: 23, color: tab == i ? ungu : Colors.white38),
              const SizedBox(height: 3),
              Text(label, style: TextStyle(fontSize: 11,
                  fontWeight: tab == i ? FontWeight.w900 : FontWeight.w500,
                  color: tab == i ? ungu : Colors.white38)),
            ]),
          ),
        );
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: IndexedStack(index: tab, children: halaman),
      bottomNavigationBar: Container(
        color: const Color(0xFF1B2027),
        padding: const EdgeInsets.fromLTRB(8, 9, 8, 12),
        child: Row(children: [
          tombolTab(0, Icons.home_outlined, 'Beranda'),
          tombolTab(1, Icons.map_outlined, 'Map'),
          GestureDetector(
            onTap: menuTambah,
            child: Container(width: 52, height: 52,
                decoration: const BoxDecoration(color: ungu, shape: BoxShape.circle),
                child: const Icon(Icons.add, color: Colors.white, size: 28)),
          ),
          tombolTab(2, Icons.account_balance_wallet_outlined, 'Keuangan'),
          tombolTab(3, Icons.settings_outlined, 'Atur'),
        ]),
      ),
    );
  }

  Widget buildLama(BuildContext context) {
    final persen = target == 0 ? 0.0 : (duitHariIni / target).clamp(0.0, 1.0);
    final kurang = target - duitHariIni;
    return Scaffold(
      resizeToAvoidBottomInset: false,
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
                    style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ])),
              const SizedBox(width: 8),
              IconButton(
                onPressed: menuBackup,
                icon: const Icon(Icons.cloud_outlined, color: ungu),
                tooltip: 'Backup dan restore',
              ),
              IconButton(
                onPressed: catatDariCapture,
                icon: const Icon(Icons.photo_library_outlined, color: ungu),
                tooltip: 'Catat dari riwayat Grab',
              ),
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
            if (!readerAktif) ...[
              const SizedBox(height: 9),
              GestureDetector(
                onTap: () async {
                  try {
                    await const MethodChannel('radar_ojol/reader')
                        .invokeMethod('bukaSettingAccessibility');
                  } catch (_) {}
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF332227),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Row(children: [
                    Icon(Icons.warning_amber_rounded, color: Colors.red, size: 20),
                    SizedBox(width: 8),
                    Expanded(child: Text(
                      'Reader mati bro, orderan nggak kebaca otomatis. Tap buat nyalain.',
                      style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700, fontSize: 12.5),
                    )),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 9),
            kartu(Row(children: [
              ikonKotak(Icons.account_balance_wallet_outlined, ungu, unguMuda),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Bersih hari ini · kotor ${rp(duitHariIni)} · keluar ${rp(totalKeluarHariIni)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                    child: Text(rp(bersihHariIni), maxLines: 1,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
              ])),
              Column(children: [
                Row(children: [
                  const Icon(Icons.receipt_long_outlined, size: 15, color: Colors.white54),
                  const SizedBox(width: 3),
                  Text('$jumlahOrderHariIni', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ]),
                const Text('orderan', style: TextStyle(color: Colors.white54, fontSize: 11)),
              ]),
              const SizedBox(width: 14),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Row(children: [
                  const Icon(Icons.schedule, size: 15, color: ungu),
                  const SizedBox(width: 3),
                  Text(rp(rpPerJam), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ungu)),
                ]),
                const Text('bersih per jam', style: TextStyle(color: Colors.white54, fontSize: 11)),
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
                        style: const TextStyle(color: Colors.white54, fontSize: 11.5))),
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
            kartu(Row(children: [
              ikonKotak(Icons.payments_outlined, Colors.deepOrange, const Color(0xFF33291F)),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Pengeluaran hari ini', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                Text(keluarHariIni.isEmpty
                    ? 'Belum ada keluar tercatat'
                    : keluarHariIni.reversed.take(2).map((e) => '${e['kategori']} ${rp((e['nominal'] as num).toInt())}').join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
              ])),
              Text(rp(totalKeluarHariIni),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Colors.deepOrange)),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => catatPengeluaran(),
                style: FilledButton.styleFrom(backgroundColor: ungu,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                child: const Text('+ Catat', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ]), pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 9)),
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
                    style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
                ])),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(dur(detikNunggu),
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, height: 1)),
                  const Text('nunggu orderan', style: TextStyle(color: Colors.white54, fontSize: 10.5)),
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
                  latarBtn: const Color(0xFF332227),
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
                  MaterialPageRoute(builder: (_) => HalamanRekap(orders: orders))),
              child: Row(children: [
                Expanded(child: kartu(Row(children: [
                  ikonKotak(Icons.alt_route, ungu, unguMuda),
                  const SizedBox(width: 8),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kmHariIni), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km orderan hari ini', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white54, fontSize: 11)),
                  ])),
                ]))),
                const SizedBox(width: 8),
                Expanded(child: kartu(Row(children: [
                  ikonKotak(Icons.timeline, Colors.deepOrange, const Color(0xFF33291F)),
                  const SizedBox(width: 8),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(kmFmt(kosongHariIni), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                    const Text('Km kosong', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white54, fontSize: 11)),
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
                const Expanded(child: Text('Riwayat', maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
                Text('$jumlahOrderHariIni orderan \u00b7 ${orders.where(hariIni).length} catatan',
                    style: const TextStyle(color: Colors.white54, fontSize: 12)),
                const Icon(Icons.chevron_right, color: Colors.white38),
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
  DateTime tanggal = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  final Set<String> terbuka = {};

  Future<void> editArgo(dynamic o) async {
    final c = TextEditingController(text: '${o['argo']}');
    final v = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Edit argo'),
        content: TextField(controller: c, keyboardType: TextInputType.number, autofocus: true,
            decoration: const InputDecoration(prefixText: 'Rp ', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(context,
                  int.tryParse(c.text.replaceAll(RegExp(r'[^0-9]'), ''))),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (v != null && v >= 0) { setState(() => o['argo'] = v); widget.onUbah(); }
  }

  String labelTanggal(DateTime d) {
    const hari = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
    const bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    final skrg = DateTime.now();
    final hariIni = DateTime(skrg.year, skrg.month, skrg.day);
    final selisih = hariIni.difference(d).inDays;
    final dasar = '${hari[d.weekday - 1]}, ${d.day} ${bulan[d.month - 1]} ${d.year}';
    if (selisih == 0) return 'Hari ini · $dasar';
    if (selisih == 1) return 'Kemarin · $dasar';
    return dasar;
  }

  @override
  Widget build(BuildContext context) {
    final daftar = widget.orders
        .where((o) => o['status'] == 'selesai' &&
            (o['tgl'] as String).startsWith(tglStr(tanggal)))
        .toList()
      // Urut jam orderan, kartu susulan jatuh ke posisi jamnya
      ..sort((a, b) => (b['tgl'] as String).compareTo(a['tgl'] as String));
    final selesai = daftar.where((o) => o['status'] == 'selesai').toList();
    final total = selesai.fold<int>(0, (a, o) => a + (o['argo'] as int) + tipOrder(o));
    final jmlOrderan = selesai.fold<int>(0, (a, o) => a + (((o['jumlah'] as int?) ?? 1)));
    final skrg = DateTime.now();
    final hariIni = DateTime(skrg.year, skrg.month, skrg.day);
    final bisaMaju = tanggal.isBefore(hariIni);
    return Scaffold(
      appBar: AppBar(title: const Text('Riwayat orderan'), backgroundColor: latar),
      body: Column(children: [
        SizedBox(height: 58, child: ListView(scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: [
            for (var i = 6; i >= 0; i--)
              Builder(builder: (_) {
                final d = hariIni.subtract(Duration(days: i));
                final pilih = d == tanggal;
                const namaHari = ['Sen','Sel','Rab','Kam','Jum','Sab','Min'];
                return GestureDetector(
                  onTap: () => setState(() => tanggal = d),
                  child: Container(width: 46, margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(color: pilih ? ungu : warnaKartu,
                        borderRadius: BorderRadius.circular(14)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(namaHari[d.weekday - 1], style: TextStyle(fontSize: 11,
                          color: pilih ? Colors.white : Colors.white54)),
                      Text('${d.day}', style: const TextStyle(fontWeight: FontWeight.w900)),
                    ])));
              }),
          ])),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
          child: Row(children: [
            IconButton(
              icon: const Icon(Icons.chevron_left, size: 30),
              onPressed: () => setState(() => tanggal = tanggal.subtract(const Duration(days: 1))),
            ),
            Expanded(child: Column(children: [
              Text(labelTanggal(tanggal), textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              Text('${rp(total)} · $jmlOrderan orderan · ${daftar.length} catatan',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: ungu, fontWeight: FontWeight.w800, fontSize: 13)),
            ])),
            IconButton(
              icon: Icon(Icons.chevron_right, size: 30,
                  color: bisaMaju ? null : Colors.white24),
              onPressed: bisaMaju
                  ? () => setState(() => tanggal = tanggal.add(const Duration(days: 1)))
                  : null,
            ),
          ]),
        ),
        Expanded(child: daftar.isEmpty
          ? const Center(child: Text('Belum ada orderan kecatat bro'))
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: daftar.length,
              itemBuilder: (_, i) {
                final o = daftar[i];
                final jam = (o['tgl'] as String).substring(11, 16);
                final batal = o['status'] == 'batal';
                final namaMentah = ((o['nama'] as String?) ?? '').trim();
                var namaJudul = (namaMentah.isEmpty || namaMentah == '-')
                    ? ((o['pickupNama'] as String?) ?? '').split(',').first.trim()
                    : namaMentah;
                if (namaJudul.toLowerCase().startsWith('dekat '))
                  namaJudul = namaJudul.substring(6).trim();
                final namaGabung = [
                  if (namaJudul.isNotEmpty && namaJudul != '-') namaJudul,
                  if (((o['nama2'] as String?) ?? '').isNotEmpty) o['nama2'] as String,
                ].join(' + ');
                return Dismissible(
                  key: ValueKey(o['tgl'] + i.toString()),
                  direction: DismissDirection.endToStart,
                  background: Container(
                      alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 18),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(16)),
                      child: const Icon(Icons.delete, color: Colors.white)),
                  onDismissed: (_) { setState(() => widget.orders.remove(o)); widget.onUbah(); },
                  child: GestureDetector(
                    onTap: () => setState(() {
                      final k = o['tgl'] as String;
                      terbuka.contains(k) ? terbuka.remove(k) : terbuka.add(k);
                    }),
                    onLongPress: () => editArgo(o),
                    child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: warnaKartu, borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                            blurRadius: 10, offset: const Offset(0, 3))]),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(width: 36, height: 36,
                            decoration: BoxDecoration(
                                color: warnaLayanan(o['service'] as String),
                                borderRadius: BorderRadius.circular(11)),
                            child: Icon(ikonLayanan(o['service'] as String),
                                color: Colors.white, size: 20)),
                        const SizedBox(width: 10),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${o['service']}${namaGabung.isEmpty ? '' : ' \u00b7 $namaGabung'}',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('$jam \u00b7 ${kmFmt(((o['km'] as num?)?.toDouble() ?? 0) > 0 ? (o['km'] as num).toDouble() : ((o['kmGrab'] as num?)?.toDouble() ?? 0))}${labelBayar(o['bayar']).isEmpty ? '' : ' \u00b7 ${labelBayar(o['bayar'])}'}${tipOrder(o) > 0 ? ' \u00b7 tip ${rp(tipOrder(o))}' : ''}',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white54, fontSize: 12)),
                        ])),
                        const SizedBox(width: 8),
                        Text(rp((o['argo'] as int) + tipOrder(o)),
                            style: TextStyle(fontWeight: FontWeight.w900,
                                color: Colors.white)),
                        Icon(terbuka.contains(o['tgl']) ? Icons.expand_less : Icons.expand_more,
                            color: Colors.white38, size: 20),
                      ]),
                      if (terbuka.contains(o['tgl'])) ...[
                        const SizedBox(height: 9),
                        const Divider(height: 1),
                        const SizedBox(height: 8),
                        if (o['pasangan'] is List && (o['pasangan'] as List).isNotEmpty)
                          for (int n = 0; n < (o['pasangan'] as List).length; n++)
                            Text('Pickup ${n + 1}: ${namaPendek((o['pasangan'] as List)[n]['pickup'])} \u2192 Drop ${n + 1}: ${namaPendek((o['pasangan'] as List)[n]['drop'])}',
                                style: const TextStyle(fontSize: 12.5))
                        else ...[
                          for (int n = 1; n <= ((o['ambil'] as int?) ?? 1); n++)
                            Text('Pickup $n: ${n == 1 && ((o['pickupNama'] as String?) ?? '').isNotEmpty ? rapihAlamat(o['pickupNama']) : (n == 1 ? o['nama'] : (n == 2 ? ((o['nama2'] as String?) ?? '-') : '-'))}',
                                style: const TextStyle(fontSize: 12.5)),
                          for (int n = 1; n <= ((o['antar'] as int?) ?? 1); n++)
                            Text('Drop $n: ${n == 1 && ((o['dropNama'] as String?) ?? '').isNotEmpty ? o['dropNama'] : '-'}',
                                style: const TextStyle(fontSize: 12.5)),
                        ],
                        if (((o['totalTarif'] as int?) ?? 0) > 0)
                          Text('Tarif ${rp(o['totalTarif'] as int)} \u00b7 platform ${rp((o['biayaPlatform'] as int?) ?? 0)} \u00b7 penumpang bayar ${rp((o['dibayarPenumpang'] as int?) ?? 0)}',
                              style: const TextStyle(color: Colors.white54, fontSize: 12)),
                        Text('${labelNunggu(o['service'] as String)} ${dur(o['nungguResto'] ?? 0)}'
                            '${o['standbyNama'] != null ? ' \u00b7 dari ${o['standbyNama']}' : ''}'
                            '${((o['kode'] as String?) ?? '').isNotEmpty ? ' \u00b7 ${o['kode']}' : ''}',
                            style: const TextStyle(color: Colors.white54, fontSize: 12)),
                        const Text('Tekan lama kartu buat edit argo \u00b7 geser kiri buat hapus',
                            style: TextStyle(color: Colors.white38, fontSize: 11)),
                      ],
                    ]),
                    ),
                  ),
                );
              },
            )),
      ]),
    );
  }
}

class HalamanRekap extends StatelessWidget {
  final List<dynamic> orders;
  const HalamanRekap({super.key, required this.orders});

  Map<String, num> hitung(DateTime dari, [DateTime? sampai]) {
    var duit = 0, jumlah = 0, trip = 0;
    var km = 0.0, kosong = 0.0;
    for (final o in orders) {
      if (o['status'] != 'selesai') continue;
      final t = DateTime.parse(o['tgl']);
      if (t.isBefore(dari)) continue;
      if (sampai != null && !t.isBefore(sampai)) continue;
      duit += (o['argo'] as int) + tipOrder(o);
      jumlah += (o['jumlah'] as int?) ?? 1;
      trip++;
      km += (o['km'] as num).toDouble();
      kosong += (o['kosong'] as num).toDouble();
    }
    return {'duit': duit, 'jumlah': jumlah, 'trip': trip, 'km': km, 'kosong': kosong};
  }

  Widget kartuRekap(String judul, Map<String, num> h) {
    final rata = h['jumlah']! > 0 ? h['duit']!.toInt() ~/ h['jumlah']!.toInt() : 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: warnaKartu, borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
              blurRadius: 14, offset: const Offset(0, 4))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(judul,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
          Text(rp(h['duit']!.toInt()),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: ungu)),
        ]),
        const SizedBox(height: 6),
        Text('${h['jumlah']} orderan · ${h['trip']} trip · rata-rata ${rp(rata)}/orderan',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('Km orderan ${kmFmt(h['km']!.toDouble())} · km kosong ${kmFmt(h['kosong']!.toDouble())}',
            style: const TextStyle(color: Colors.white60)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final skrg = DateTime.now();
    final hariIni = DateTime(skrg.year, skrg.month, skrg.day);
    final kemarin = hariIni.subtract(const Duration(days: 1));
    final awalMinggu = hariIni.subtract(Duration(days: skrg.weekday - 1));
    final awalBulan = DateTime(skrg.year, skrg.month, 1);

    final perLayanan = <String, Map<String, num>>{};
    for (final o in orders) {
      if (o['status'] != 'selesai') continue;
      if (DateTime.parse(o['tgl']).isBefore(awalBulan)) continue;
      final s = o['service'] as String;
      perLayanan[s] ??= {'duit': 0, 'jumlah': 0};
      perLayanan[s]!['duit'] = perLayanan[s]!['duit']! + (o['argo'] as int) + tipOrder(o);
      perLayanan[s]!['jumlah'] = perLayanan[s]!['jumlah']! + ((o['jumlah'] as int?) ?? 1);
    }
    final layananUrut = perLayanan.entries.toList()
      ..sort((a, b) => b.value['duit']!.compareTo(a.value['duit']!));

    return Scaffold(
      appBar: AppBar(title: const Text('Rekap'), backgroundColor: latar),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        kartuRekap('Hari ini', hitung(hariIni)),
        kartuRekap('Kemarin', hitung(kemarin, hariIni)),
        kartuRekap('Minggu ini', hitung(awalMinggu)),
        kartuRekap('Bulan ini', hitung(awalBulan)),
        const SizedBox(height: 6),
        const Text('Minggu ini per hari', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        Builder(builder: (_) {
          final perHari = [for (var i = 0; i < 7; i++)
            hitung(awalMinggu.add(Duration(days: i)),
                awalMinggu.add(Duration(days: i + 1)))['duit']!.toInt()];
          final maks = perHari.fold(1, (a, b) => b > a ? b : a);
          const namaHari = ['Sen','Sel','Rab','Kam','Jum','Sab','Min'];
          return Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: warnaKartu, borderRadius: BorderRadius.circular(16)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var i = 0; i < 7; i++)
                Expanded(child: Column(children: [
                  Text(perHari[i] == 0 ? '' : '${(perHari[i] / 1000).round()}rb',
                      style: const TextStyle(fontSize: 10, color: Colors.white54)),
                  const SizedBox(height: 4),
                  Container(height: 8 + 72 * perHari[i] / maks, margin: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(color: ungu, borderRadius: BorderRadius.circular(5))),
                  const SizedBox(height: 5),
                  Text(namaHari[i], style: const TextStyle(fontSize: 11, color: Colors.white60)),
                ])),
            ]));
        }),
        const SizedBox(height: 14),
        const Text('Per layanan, bulan ini',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        if (layananUrut.isEmpty)
          const Text('Belum ada orderan bulan ini bro',
              style: TextStyle(color: Colors.white54)),
        for (final e in layananUrut)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(color: warnaKartu, borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                    blurRadius: 10, offset: const Offset(0, 3))]),
            child: Row(children: [
              Container(width: 32, height: 32,
                  decoration: BoxDecoration(color: hijau, borderRadius: BorderRadius.circular(9)),
                  child: const Center(child: Text('G',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)))),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.key, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('${e.value['jumlah']} orderan · rata-rata '
                    '${rp(e.value['jumlah']! > 0 ? e.value['duit']!.toInt() ~/ e.value['jumlah']!.toInt() : 0)}',
                    style: const TextStyle(color: Colors.white54, fontSize: 12)),
              ])),
              Text(rp(e.value['duit']!.toInt()),
                  style: const TextStyle(fontWeight: FontWeight.w900)),
            ]),
          ),
      ]),
    );
  }
}


class _RadarPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final tengah = Offset(size.width / 2, size.height / 2);
    final garis = Paint()
      ..color = ungu.withOpacity(0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final r in [0.18, 0.34, 0.5]) {
      canvas.drawCircle(tengah, size.width * r, garis);
    }
    canvas.drawLine(Offset(tengah.dx, 0), Offset(tengah.dx, size.height), garis);
    canvas.drawLine(Offset(0, tengah.dy), Offset(size.width, tengah.dy), garis);
    final sapuan = Paint()..color = ungu.withOpacity(0.22);
    canvas.drawArc(Rect.fromCircle(center: tengah, radius: size.width * 0.5),
        -0.9, 0.9, true, sapuan);
    final titik = Paint()..color = ungu;
    canvas.drawCircle(tengah, 4, titik);
    canvas.drawCircle(Offset(size.width * 0.72, size.height * 0.3), 3.5, titik);
    canvas.drawCircle(Offset(size.width * 0.3, size.height * 0.68), 3, titik);
    canvas.drawCircle(Offset(size.width * 0.62, size.height * 0.78), 2.5, titik);
  }
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
