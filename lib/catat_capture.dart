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
  HasilCapture(this.layanan, this.argo, this.km, this.jumlah, this.tempat,
      this.jam, this.kode);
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
  String layanan = 'Food';
  int jumlah = 1;
  DateTime jam = DateTime.now();
  String kode = '';
  bool membaca = false;
  String pesan = 'Pilih capture Rincian pendapatan dari Grab, atau isi manual di bawah.';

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
    final recognizer =
        TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final hasil = await recognizer
          .processImage(InputImage.fromFilePath(gambar.path));
      bacaTeks(hasil.text);
    } catch (e) {
      setState(() => pesan = 'Gagal baca gambarnya. Isi manual aja bro.');
    } finally {
      await recognizer.close();
      if (mounted) setState(() => membaca = false);
    }
  }

  void bacaTeks(String teks) {
    final t = teks.replaceAll('\n', ' ');
    final rendah = t.toLowerCase();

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

    // Argo: angka pertama setelah "Total pendapatan bersih"
    final idx = rendah.indexOf('total pendapatan bersih');
    if (idx >= 0) {
      final sesudah = t.substring(idx);
      final m = RegExp(r'(\d{1,3}(?:\.\d{3})+)').firstMatch(sesudah);
      if (m != null) argoCtrl.text = m.group(1)!.replaceAll('.', '');
    }

    // Km
    final mKm = RegExp(r'(\d+[.,]\d+)\s*km').firstMatch(rendah);
    if (mKm != null) kmCtrl.text = mKm.group(1)!.replaceAll(',', '.');

    // Kode orderan
    final mKode = RegExp(r'A-[A-Z0-9]{10,}').firstMatch(t);
    kode = mKode?.group(0) ?? '';

    // Gabungan
    final mGab = RegExp(r'(\d+)\s*orderan').firstMatch(rendah);
    jumlah = mGab != null ? int.parse(mGab.group(1)!) : 1;

    // Tanggal dan jam: 30 Des 2026, 8:38 PM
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

    setState(() {
      pesan = argoCtrl.text.isEmpty
          ? 'Argonya belum kebaca, cek capture-nya atau isi manual.'
          : 'Kebaca bro. Cek dulu, benerin kalau ada yang meleset, baru simpan.';
    });
  }

  void simpan() {
    final argo = int.tryParse(argoCtrl.text.replaceAll('.', '')) ?? 0;
    if (argo <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Argonya isi dulu bro')));
      return;
    }
    Navigator.pop(
        context,
        HasilCapture(layanan, argo, double.tryParse(kmCtrl.text) ?? 0, jumlah,
            tempatCtrl.text.trim(), jam, kode));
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
              backgroundColor: const Color(0xFF7C3AED),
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
          const SizedBox(height: 12),
          Text(
              'Jam orderan: ${jam.day}/${jam.month}/${jam.year} ${jam.hour.toString().padLeft(2, '0')}:${jam.minute.toString().padLeft(2, '0')}'
              '${kode.isEmpty ? '' : '\nKode: $kode'}'),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: simpan,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A),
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
