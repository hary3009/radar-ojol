import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class HasilCapture {
  final String layanan;
  final int argo;
  final double km;
  final int jumlah;
  final String tempat;
  final DateTime jam;
  final String kode;
  // Pasangan pickup-drop sesuai kartu Rincian Grab: [{'pickup':..,'drop':..}]
  final List<Map<String, String>> pasangan;
  final int totalTarif;
  final int biayaPlatform;
  final int dibayarPenumpang;
  final String bayar;
  final int tip;
  HasilCapture(this.layanan, this.argo, this.km, this.jumlah, this.tempat,
      this.jam, this.kode,
      {this.pasangan = const [],
      this.totalTarif = 0,
      this.biayaPlatform = 0,
      this.dibayarPenumpang = 0,
      this.bayar = '',
      this.tip = 0});
  String get sidikJari => kode.isNotEmpty
      ? kode
      : '${jam.year}-${jam.month}-${jam.day} ${jam.hour}:${jam.minute} $layanan $argo';
}

class CatatCapturePage extends StatefulWidget {
  const CatatCapturePage({super.key});
  @override
  State<CatatCapturePage> createState() => _CatatCapturePageState();
}

class _CatatCapturePageState extends State<CatatCapturePage> {
  final argoCtrl = TextEditingController();
  final kmCtrl = TextEditingController();
  final tempatCtrl = TextEditingController();
  String layanan = 'Bike Hemat';
  int jumlah = 1;
  DateTime jam = DateTime.now();
  String kode = '';
  bool membaca = false;
  String pesan = 'Pilih capture Rincian pendapatan dari Grab, atau isi manual di bawah.';
  List<Map<String, String>> pasangan = [];
  int totalTarif = 0;
  int biayaPlatform = 0;
  int dibayarPenumpang = 0;
  String bayar = '';
  int tip = 0;

  static const daftarLayanan = [
    'Bike Hemat',
    'Bike Standard',
    'Food',
    'Mart',
    'Express',
  ];

  Future<void> pilihCapture() async {
    final picker = ImagePicker();
    final gambar = await picker.pickImage(source: ImageSource.gallery);
    if (gambar == null) return;
    setState(() {
      membaca = true;
      pesan = 'Lagi dibaca bro...';
    });
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final hasil = await recognizer
          .processImage(InputImage.fromFilePath(gambar.path));
      // Baca piksel gambar buat lihat warna titik hijau/merah di kiri teks
      Uint8List? piksel;
      int lebar = 0;
      try {
        final bytes = await File(gambar.path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        lebar = frame.image.width;
        final data =
            await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        piksel = data?.buffer.asUint8List();
      } catch (_) {}
      bacaTeks(hasil, piksel, lebar);
    } catch (e) {
      setState(() => pesan = 'Gagal baca gambarnya. Isi manual aja bro.');
    } finally {
      await recognizer.close();
      if (mounted) setState(() => membaca = false);
    }
  }

  // Bersihin sisa OCR: titik lokasi kebaca huruf O, angka 0 nyasar di kata
  String bersihkanLokasi(String teks) {
    var t = teks.trim();
    t = t.replaceAll(RegExp(r'^[O0]\s+'), ''); // "O Rm sinar" -> "Rm sinar"
    t = t.replaceAll(RegExp(r'^[O0](?=[A-Z]\s)'), ''); // "OE Komplek" -> "E Komplek"
    t = t.replaceAllMapped(
        RegExp(r'(?<=[A-Za-z])0(?=[A-Za-z])'), (_) => 'o'); // Lipp0 -> Lippo
    return t;
  }

  // Warna titik di kiri sebuah baris teks: 'hijau' pickup, 'merah' drop, '' bukan lokasi
  String warnaTitik(TextLine line, Uint8List? piksel, int lebar) {
    if (piksel == null || lebar == 0) return '';
    final box = line.boundingBox;
    var hijau = 0, merah = 0;
    final xAkhir = box.left.toInt().clamp(0, lebar);
    for (var y = box.top.toInt(); y < box.bottom.toInt(); y += 2) {
      for (var x = 0; x < xAkhir; x += 2) {
        final i = (y * lebar + x) * 4;
        if (i + 2 >= piksel.length) continue;
        final r = piksel[i], g = piksel[i + 1], b = piksel[i + 2];
        if (g > 110 && g > r + 40 && g > b + 30) hijau++;
        if (r > 140 && r > g + 50 && r > b + 30) merah++;
      }
    }
    if (hijau > 4 && hijau >= merah) return 'hijau';
    if (merah > 4) return 'merah';
    return '';
  }

  // Kumpulin lokasi bertitik dari daftar baris: [{jenis, teks}]
  List<Map<String, String>> kumpulLokasi(
      List<TextLine> baris, Uint8List? piksel, int lebar) {
    final hasil = <Map<String, String>>[];
    for (final line in baris) {
      final teks = line.text.trim();
      final rendah = teks.toLowerCase();
      if (teks.isEmpty || rendah.contains('sembunyikan semua lokasi')) continue;
      final warna = warnaTitik(line, piksel, lebar);
      if (warna.isNotEmpty) {
        hasil.add({'jenis': warna, 'teks': bersihkanLokasi(teks)});
      } else if (hasil.isNotEmpty &&
          !rendah.contains('nontunai') &&
          !rendah.contains('promo') &&
          !rendah.contains('uang tunai') &&
          !RegExp(r'^\d{1,2}:\d{2}\s*(am|pm)?$', caseSensitive: false)
              .hasMatch(teks)) {
        // Baris lanjutan alamat yang kepotong ke bawah
        hasil.last['teks'] = '${hasil.last['teks']} $teks';
      }
    }
    return hasil;
  }

  void bacaTeks(RecognizedText hasil, Uint8List? piksel, int lebar) {
    final teks = hasil.text;
    final t = teks.replaceAll('\n', ' ');
    final rendah = t.toLowerCase();
    final semuaBaris = [for (final b in hasil.blocks) ...b.lines]
      ..sort((a, b) => a.boundingBox.top.compareTo(b.boundingBox.top));

    // Layanan
    if (rendah.contains('bike hemat')) {
      layanan = 'Bike Hemat';
    } else if (rendah.contains('bike standard') ||
        rendah.contains('bike standar')) {
      layanan = 'Bike Standard';
    } else if (rendah.contains('grabfood') || rendah.contains('grab food')) {
      layanan = 'Food';
    } else if (rendah.contains('grabmart') || rendah.contains('grab mart')) {
      layanan = 'Mart';
    } else if (rendah.contains('grabexpress') ||
        rendah.contains('grab express') ||
        rendah.contains('instant')) {
      layanan = 'Express';
    }

    // Cari angka per baris terurut, BUKAN teks rata: urutan blok OCR acak,
    // angka kode booking (A-A975...) pernah keambil jadi argo Rp975.
    int angkaSetelah(String label) {
      for (var i = 0; i < semuaBaris.length; i++) {
        final baris = semuaBaris[i].text.trim();
        final r = baris.toLowerCase();
        if (!r.contains(label)) continue;
        // Angka di baris yang sama setelah label, lalu 3 baris berikutnya
        final calon = <String>[
          baris.substring(r.indexOf(label) + label.length),
          for (var j = i + 1; j < semuaBaris.length && j <= i + 3; j++)
            semuaBaris[j].text.trim(),
        ];
        for (final c in calon) {
          if (c.toLowerCase().contains('kode')) continue; // baris kode dicuekin
          final m = RegExp(r'Rp\s?(\d{1,3}(?:\.\d{3})+|\d{4,})')
                  .firstMatch(c) ??
              RegExp(r'(\d{1,3}(?:\.\d{3})+)').firstMatch(c);
          if (m == null) continue;
          final v = int.parse(m.group(1)!.replaceAll('.', ''));
          if (v >= 5000) return v; // argo di bawah 5rb = salah baca
        }
      }
      return 0;
    }

    // Argo bersih, BUKAN dibayar penumpang
    var argo = angkaSetelah('total pendapatan bersih');
    if (argo == 0) argo = angkaSetelah('pendapatan dasar');
    if (argo > 0) argoCtrl.text = '$argo';
    totalTarif = angkaSetelah('total tarif');
    biayaPlatform = angkaSetelah('biaya platform');
    dibayarPenumpang = angkaSetelah('dibayar penumpang');
    tip = angkaSetelah('tip');
    if (tip > 0 && argo > tip) { argo -= tip; argoCtrl.text = '$argo'; }

    bayar = rendah.contains('uang tunai')
        ? 'Tunai'
        : rendah.contains('nontunai')
            ? 'Nontunai'
            : rendah.contains('qris')
                ? 'Nontunai'
                : '';

    final mKm = RegExp(r'(\d+[.,]\d+)\s*km').firstMatch(rendah);
    if (mKm != null) kmCtrl.text = mKm.group(1)!.replaceAll(',', '.');

    final mKode = RegExp(r'A-[A-Z0-9]{10,}').firstMatch(t);
    kode = mKode?.group(0) ?? '';

    final mTgl = RegExp(
            r'(\d{1,2})\s+(Jan|Feb|Mar|Apr|Mei|Jun|Jul|Agu|Sep|Okt|Nov|Des)\s+(\d{4}),?\s+(\d{1,2}):(\d{2})\s*(AM|PM)?')
        .firstMatch(t);
    if (mTgl != null) {
      const bulan = {
        'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'Mei': 5, 'Jun': 6,
        'Jul': 7, 'Agu': 8, 'Sep': 9, 'Okt': 10, 'Nov': 11, 'Des': 12,
      };
      var jam24 = int.parse(mTgl.group(4)!);
      final ampm = mTgl.group(6);
      if (ampm == 'PM' && jam24 < 12) jam24 += 12;
      if (ampm == 'AM' && jam24 == 12) jam24 = 0;
      jam = DateTime(int.parse(mTgl.group(3)!), bulan[mTgl.group(2)]!,
          int.parse(mTgl.group(1)!), jam24, int.parse(mTgl.group(5)!));
    }

    // --- Pickup & drop ---
    // Double: pasangan asli ada di kartu Rincian bawah (hijau lalu merah bergantian).
    // Daftar lokasi di atas itu urutan rute, pasangannya bisa ketuker.
    pasangan = [];
    final idxRincian = semuaBaris.lastIndexWhere(
        (l) => l.text.trim().toLowerCase() == 'rincian');
    if (idxRincian >= 0) {
      final lokasi = kumpulLokasi(
          semuaBaris.sublist(idxRincian + 1), piksel, lebar);
      for (var i = 0; i + 1 < lokasi.length; i += 2) {
        if (lokasi[i]['jenis'] == 'hijau' && lokasi[i + 1]['jenis'] == 'merah') {
          pasangan.add(
              {'pickup': lokasi[i]['teks']!, 'drop': lokasi[i + 1]['teks']!});
        }
      }
    }
    if (pasangan.isEmpty) {
      // Single: lokasi di atas, sebelum peta / total pendapatan
      final batas = semuaBaris.indexWhere((l) {
        final r = l.text.toLowerCase();
        return r.contains('rute yang') || r.contains('total pendapatan');
      });
      final atas = batas > 0 ? semuaBaris.sublist(0, batas) : semuaBaris;
      final lokasi = kumpulLokasi(atas, piksel, lebar);
      final pickups = lokasi.where((l) => l['jenis'] == 'hijau').toList();
      final drops = lokasi.where((l) => l['jenis'] == 'merah').toList();
      for (var i = 0; i < pickups.length && i < drops.length; i++) {
        pasangan.add({'pickup': pickups[i]['teks']!, 'drop': drops[i]['teks']!});
      }
    }
    if (pasangan.isNotEmpty) {
      jumlah = pasangan.length;
      tempatCtrl.text = pasangan.first['pickup']!;
    } else {
      final mGab = RegExp(r'(\d+)\s*orderan').firstMatch(rendah);
      jumlah = mGab != null ? int.parse(mGab.group(1)!) : 1;
    }

    setState(() {
      pesan = argoCtrl.text.isEmpty
          ? 'Argonya belum kebaca, cek capture-nya atau isi manual.'
          : 'Kebaca bro${pasangan.isEmpty ? ', tapi pickup/drop belum' : ': ${pasangan.length} pasangan pickup-drop'}. Cek dulu, baru simpan.';
    });
  }

  void simpan() {
    final argo = int.tryParse(argoCtrl.text.replaceAll('.', '')) ?? 0;
    if (argo < 5000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Argo segitu nggak masuk akal bro, cek lagi')));
      return;
    }
    Navigator.pop(
        context,
        HasilCapture(layanan, argo, double.tryParse(kmCtrl.text) ?? 0, jumlah,
            tempatCtrl.text.trim(), jam, kode,
            pasangan: pasangan,
            totalTarif: totalTarif,
            biayaPlatform: biayaPlatform,
            dibayarPenumpang: dibayarPenumpang,
            bayar: bayar, tip: tip));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catat dari riwayat')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: membaca ? null : pilihCapture,
            icon: const Icon(Icons.image),
            label: Text(membaca ? 'Membaca...' : 'PILIH CAPTURE GRAB'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF4DA3FF), foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999)),
            ),
          ),
          const SizedBox(height: 10),
          Text(pesan, style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: daftarLayanan
                .map((l) => ChoiceChip(
                      label: Text(l),
                      selected: layanan == l,
                      onSelected: (_) => setState(() => layanan = l),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: argoCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'Argo bersih (Rp)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: kmCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Km', border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 12),
            const Text('Jumlah orderan'),
            IconButton(
                onPressed: () =>
                    setState(() => jumlah = jumlah > 1 ? jumlah - 1 : 1),
                icon: const Icon(Icons.remove_circle_outline)),
            Text('$jumlah',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            IconButton(
                onPressed: () => setState(() => jumlah++),
                icon: const Icon(Icons.add_circle_outline)),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: tempatCtrl,
            decoration: const InputDecoration(
                labelText: 'Titik ambil (boleh kosong)',
                border: OutlineInputBorder()),
          ),
          if (pasangan.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (var i = 0; i < pasangan.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                    'Pickup ${i + 1}: ${pasangan[i]['pickup']}\nDrop ${i + 1}: ${pasangan[i]['drop']}',
                    style: const TextStyle(fontSize: 13)),
              ),
          ],
          if (totalTarif > 0)
            Text(
                'Total tarif Rp$totalTarif · Biaya platform Rp$biayaPlatform · Dibayar penumpang Rp$dibayarPenumpang',
                style: const TextStyle(color: Colors.grey, fontSize: 12)),
          const SizedBox(height: 12),
          Text(
              'Jam orderan: ${jam.day}/${jam.month}/${jam.year} ${jam.hour.toString().padLeft(2, '0')}:${jam.minute.toString().padLeft(2, '0')}'
              '${kode.isEmpty ? '' : '\nKode: $kode'}'),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: simpan,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 18),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999)),
            ),
            child: const Text('SIMPAN KE REKAP',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
